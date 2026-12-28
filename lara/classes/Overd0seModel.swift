import Foundation
import Combine
import Dispatch
import Darwin

final class Overd0seModel: ObservableObject {
    let mgr = laramgr.shared
    let store = Overd0seStore.shared

    @Published var language = "ru"
    @Published var prepared = false
    @Published var preparing = false
    @Published var prepareStatus = ""
    @Published var prepareError: String?
    @Published var keepaliveOn = false
    @Published var catalog: [TweakManifest] = []
    @Published var catalogStatus = ""
    @Published var repoBusy = false
    @Published var sources: [String] = []
    @Published var installed: [String: InstalledRecord] = [:]
    @Published var anitimeSettings = AniTimeSettings()
    @Published var anitimeStatus = ""
    @Published var busyTweakID: String?
    @Published var alertTitle: String?
    @Published var alertMessage: String?

    private var preparedProfile = false
    private var preparedOnce = false
    private var anitimeEngine: AniTimePortEngine?
    private var anitimeTimer: DispatchSourceTimer?
    private let portQueue = DispatchQueue(label: "overd0se.anitime.queue", qos: .userInitiated)
    private var keepaliveEnabledByPort = false
    private var lastReportedLocked: Bool?
    private var lastErrorText = ""

    func L(_ ru: String, _ en: String) -> String {
        language == "en" ? en : ru
    }

    init() {
        let state = store.loadState()
        language = (state.language == "en") ? "en" : "ru"
        sources = state.sources.isEmpty ? [Overd0seDefaults.defaultRepoURL] : state.sources
        var loadedInstalled = state.installed
        var changed = false
        // Migrate legacy RebornTime id (com.overd0se.reborntime) to the canonical
        // id (com.overd0se.anitime) so installed tweaks keep their settings and
        // downloaded package.
        if loadedInstalled[Overd0seDefaults.anitimeID] == nil,
           let legacy = loadedInstalled[Overd0seDefaults.legacyAnitimeID] {
            var rec = legacy
            rec.id = Overd0seDefaults.anitimeID
            loadedInstalled[Overd0seDefaults.anitimeID] = rec
            loadedInstalled.removeValue(forKey: Overd0seDefaults.legacyAnitimeID)
            let oldDir = store.packageDirectory(for: Overd0seDefaults.legacyAnitimeID)
            let newDir = store.packageDirectory(for: Overd0seDefaults.anitimeID)
            if FileManager.default.fileExists(atPath: oldDir.path) && !FileManager.default.fileExists(atPath: newDir.path) {
                try? FileManager.default.moveItem(at: oldDir, to: newDir)
            }
            changed = true
        }
        for (id, var rec) in loadedInstalled {
            if rec.enabled {
                rec.enabled = false
                loadedInstalled[id] = rec
                changed = true
            }
        }
        installed = loadedInstalled
        anitimeSettings = state.anitime
        var cached = store.loadCatalogCache()
        for i in cached.indices where cached[i].id == Overd0seDefaults.legacyAnitimeID {
            cached[i].id = Overd0seDefaults.anitimeID
            changed = true
        }
        catalog = cached
        if changed {
            persist()
            if !cached.isEmpty {
                store.saveCatalogCache(cached, source: sources.first ?? Overd0seDefaults.defaultRepoURL)
            }
        }
        refreshAniTimeStatus()
    }

    private func persist() {
        let state = Overd0seState(sources: sources, installed: installed, anitime: anitimeSettings, language: language)
        store.saveState(state)
    }

    func setLanguage(_ lang: String) {
        let value = (lang == "en") ? "en" : "ru"
        guard value != language else { return }
        language = value
        persist()
        refreshAniTimeStatus()
    }

    func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
    }

    func prepareIfNeeded() {
        guard Overd0seDevice.isSupported else { return }
        guard !preparedOnce else { return }
        preparedOnce = true
        _ = RemoteProfileUpdater.shared.ensureProfileForStartup()
        offsets_init()
        init_offsets()
        mgr.hasOffsets = true
        preparedProfile = lara_profile_ready()
        print("[overd0se] profile ready=\(preparedProfile ? 1 : 0) device=\(Overd0seDevice.machine)/\(Overd0seDevice.build)")
    }

    // MARK: - Prepare / Unprepare

    func prepare() {
        guard Overd0seDevice.isSupported else {
            presentAlert(title: L("Неподдерживаемое устройство", "Unsupported device"),
                         message: L("Требуется iPhone 15,x на сборке iOS 24B119. Сейчас: \(Overd0seDevice.machine) / \(Overd0seDevice.build)",
                                    "Requires iPhone 15,x on iOS build 24B119. Current: \(Overd0seDevice.machine) / \(Overd0seDevice.build)"))
            return
        }
        guard !preparing, !prepared else { return }
        guard preparedProfile else {
            presentAlert(title: L("Профиль недоступен", "Profile unavailable"),
                         message: L("Не удалось загрузить signed profile для этого устройства/сборки.",
                                    "Could not load the signed profile for this device/build."))
            return
        }
        preparing = true
        prepareError = nil
        prepareStatus = "KRW"
        mgr.logmsg("=== overd0se: Prepare (KRW + RemoteCall) ===")
        if mgr.dsready {
            startRemoteCallStep()
            return
        }
        mgr.run { [weak self] success in
            guard let self else { return }
            if success && self.mgr.dsready {
                self.startRemoteCallStep()
            } else {
                self.preparing = false
                self.prepareStatus = ""
                let err = self.mgr.dsstatus.isEmpty ? "Unknown KRW error" : self.mgr.dsstatus
                self.prepareError = err
                self.presentAlert(title: "Prepare failed", message: err)
            }
        }
    }

    private func startRemoteCallStep() {
        prepareStatus = "RemoteCall"
        if mgr.rcready {
            finishPrepare()
            return
        }
        mgr.rcinit(process: "SpringBoard", migbypass: false) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.finishPrepare()
            } else {
                let err = (self.mgr.rcLastError ?? RemoteCall.lastInitError()) ?? ""
                let msg = err.isEmpty ? "Unknown RemoteCall error" : err
                self.preparing = false
                self.prepareStatus = ""
                self.prepareError = msg
                self.mgr.teardownForLifecycle(reason: "overd0se-prepare-failed", reinitAfter: false)
                self.presentAlert(title: "Prepare failed", message: msg)
            }
        }
    }

    private func finishPrepare() {
        prepared = true
        preparing = false
        prepareStatus = ""
        prepareError = nil
        mgr.logmsg("[overd0se] Prepare complete")
        refreshAniTimeStatus()
    }

    func unprepare() {
        guard !preparing else { return }
        preparing = true
        prepareStatus = ""
        stopAniTime(keepKeepalive: false) { [weak self] in
            guard let self else { return }
            self.disableKeepaliveIfOwned()
            self.mgr.teardownForLifecycle(reason: "overd0se-unprepare", reinitAfter: false)
            self.prepared = false
            self.preparing = false
            self.prepareStatus = ""
            self.prepareError = nil
            self.lastReportedLocked = nil
            self.disableAllInstalled()
            self.refreshAniTimeStatus()
            self.mgr.logmsg("[overd0se] Unprepare complete; KRW/RemoteCall cleaned up")
        }
    }

    // MARK: - Repository / catalog

    func refreshRepos() {
        guard !repoBusy else { return }
        let urls = sources.isEmpty ? [Overd0seDefaults.defaultRepoURL] : sources
        repoBusy = true
        catalogStatus = ""
        var merged: [String: TweakManifest] = [:]
        var errors: [String] = []
        let lock = NSLock()
        let group = DispatchGroup()
        for url in urls {
            group.enter()
            store.fetchRepo(urlString: url) { result in
                switch result {
                case .success(let (repo, _)):
                    lock.lock()
                    for t in repo.tweaks { merged[t.id] = t }
                    lock.unlock()
                case .failure(let error):
                    lock.lock()
                    errors.append(error.localizedDescription)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { [weak self] in
            guard let self else { return }
            self.repoBusy = false
            let list = merged.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            if !list.isEmpty {
                self.catalog = list
                self.store.saveCatalogCache(list, source: urls.first ?? Overd0seDefaults.defaultRepoURL)
                self.catalogStatus = ""
            } else {
                self.catalogStatus = errors.first ?? ""
            }
        }
    }

    func addSource(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            presentAlert(title: L("Неверный URL", "Invalid URL"),
                         message: L("Укажи http(s)-ссылку на repo.json", "Enter an http(s) URL to repo.json"))
            return
        }
        guard !sources.contains(value) else {
            presentAlert(title: L("Источник уже добавлен", "Source already added"), message: value)
            return
        }
        sources.append(value)
        persist()
        refreshRepos()
    }

    func removeSource(_ url: String) {
        guard sources.count > 1 else {
            presentAlert(title: L("Нельзя удалить", "Cannot remove"),
                         message: L("Должен остаться хотя бы один источник.", "At least one source must remain."))
            return
        }
        sources.removeAll { $0 == url }
        persist()
        refreshRepos()
    }

    // MARK: - Install / toggle / remove

    func install(_ tweak: TweakManifest) {
        guard Overd0seDevice.isSupported else { return }
        guard prepared else {
            presentAlert(title: L("Сначала Prepare", "Run Prepare first"),
                         message: L("Скачивание и установка твиков доступны только после Prepare (KRW + RemoteCall).",
                                    "Downloading and installing tweaks is only available after Prepare (KRW + RemoteCall)."))
            return
        }
        guard busyTweakID == nil else { return }
        busyTweakID = tweak.id
        catalogStatus = ""
        store.downloadAndInstall(tweak: tweak) { [weak self] result in
            guard let self else { return }
            self.busyTweakID = nil
            switch result {
            case .success:
                let rec = InstalledRecord(id: tweak.id, name: tweak.name, version: tweak.version, enabled: false, installedAt: Date())
                self.installed[tweak.id] = rec
                self.persist()
                self.refreshAniTimeStatus()
                self.mgr.logmsg("[overd0se] installed \(tweak.id) v\(tweak.version) (disabled)")
            case .failure(let error):
                self.presentAlert(title: self.L("Не удалось установить", "Install failed"), message: error.localizedDescription)
            }
        }
    }

    func toggleTweak(_ id: String) {
        guard prepared else {
            presentAlert(title: L("Сначала Prepare", "Run Prepare first"),
                         message: L("Включение и выключение твиков доступно только после Prepare (KRW + RemoteCall).",
                                    "Enabling and disabling tweaks is only available after Prepare (KRW + RemoteCall)."))
            return
        }
        guard var rec = installed[id] else { return }
        rec.enabled.toggle()
        installed[id] = rec
        persist()
        if id == Overd0seDefaults.anitimeID {
            if rec.enabled {
                startAniTime()
            } else {
                stopAniTime(keepKeepalive: false) { [weak self] in
                    self?.refreshAniTimeStatus()
                }
            }
        }
    }

    func removeTweak(_ id: String) {
        if id == Overd0seDefaults.anitimeID {
            stopAniTime(keepKeepalive: false) { [weak self] in
                self?.finishRemoveTweak(id)
            }
        } else {
            finishRemoveTweak(id)
        }
    }

    private func finishRemoveTweak(_ id: String) {
        installed.removeValue(forKey: id)
        persist()
        try? FileManager.default.removeItem(at: store.packageDirectory(for: id))
        refreshAniTimeStatus()
    }

    // MARK: - RebornTime (AniTime) module

    private static func makeFormatString(timeFormat: Int, showSeconds: Bool) -> String {
        let is24: Bool
        switch timeFormat {
        case 1: is24 = false
        case 2: is24 = true
        default:
            let f = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: Locale.current)
            is24 = !(f?.contains("a") ?? false)
        }
        if is24 { return showSeconds ? "HH:mm:ss" : "HH:mm" }
        return showSeconds ? "h:mm:ss" : "h:mm"
    }

    private static func timeString(format: String) -> String {
        let df = DateFormatter()
        df.locale = Locale.current
        df.dateFormat = format
        return df.string(from: Date())
    }

    private func refreshAniTimeStatus() {
        let id = Overd0seDefaults.anitimeID
        if installed[id] == nil {
            anitimeStatus = L("RebornTime не установлен", "RebornTime is not installed")
        } else if !prepared {
            anitimeStatus = L("RebornTime установлен и выключен; нажми Prepare, затем включи галочкой",
                              "RebornTime is installed and disabled; run Prepare, then enable it")
        } else if installed[id]?.enabled != true {
            anitimeStatus = L("RebornTime выключен; включи галочкой", "RebornTime is disabled; enable it with the checkmark")
        } else if anitimeEngine == nil {
            anitimeStatus = L("Запуск RebornTime...", "Starting RebornTime...")
        } else if lastReportedLocked == true {
            anitimeStatus = L("RebornTime активен (экран заблокирован)", "RebornTime active (screen locked)")
        } else {
            anitimeStatus = L("RebornTime активен", "RebornTime active")
        }
    }

    private func disableAllInstalled() {
        var changed = false
        for (id, var rec) in installed {
            if rec.enabled {
                rec.enabled = false
                installed[id] = rec
                changed = true
            }
        }
        if changed { persist() }
    }

    private func disableKeepaliveIfOwned() {
        if keepaliveEnabledByPort && kaenabled {
            toggleka()
            keepaliveOn = kaenabled
        }
        keepaliveEnabledByPort = false
        keepaliveOn = kaenabled
    }

    func startAniTime() {
        let id = Overd0seDefaults.anitimeID
        guard Overd0seDevice.isSupported, prepared, let proc = mgr.sbProc, anitimeEngine == nil else { return }
        guard let rec = installed[id], rec.enabled else {
            refreshAniTimeStatus()
            return
        }
        let dir = store.packageDirectory(for: id)
        let hasAnimated = FileManager.default.fileExists(atPath: dir.appendingPathComponent("animated/colon.gif").path)
        let hasStatic = FileManager.default.fileExists(atPath: dir.appendingPathComponent("static/colon.gif").path)
        guard hasAnimated || hasStatic else {
            presentAlert(title: "RebornTime",
                         message: L("Пакет не установлен или повреждён. Переустанови RebornTime из каталога.",
                                    "The package is missing or corrupted. Reinstall RebornTime from the catalog."))
            refreshAniTimeStatus()
            return
        }
        if !kaenabled {
            toggleka()
            keepaliveEnabledByPort = true
        }
        keepaliveOn = kaenabled
        let eng = AniTimePortEngine(remoteCall: proc)
        eng.style = anitimeSettings.style
        eng.clockSize = anitimeSettings.clockSize
        eng.spacing = anitimeSettings.spacing
        eng.hideDate = anitimeSettings.hideDate
        eng.assetsDirectory = dir.path
        anitimeEngine = eng
        lastReportedLocked = nil
        lastErrorText = ""
        refreshAniTimeStatus()
        let format = Self.makeFormatString(timeFormat: anitimeSettings.timeFormat, showSeconds: anitimeSettings.showSeconds)
        portQueue.async { [weak self, weak eng] in
            guard let self, let eng else { return }
            if let err = eng.start() {
                let msg = err.isEmpty ? "unknown error" : err
                DispatchQueue.main.async {
                    self.anitimeEngine = nil
                    self.disableKeepaliveIfOwned()
                    self.refreshAniTimeStatus()
                    self.presentAlert(title: self.L("RebornTime не запущен", "RebornTime failed to start"), message: msg)
                }
                return
            }
            self.mgr.logmsg("[overd0se] RebornTime started (style=\(self.anitimeSettings.style))")
            DispatchQueue.main.async {
                if self.anitimeEngine != nil {
                    self.refreshAniTimeStatus()
                    self.startAniTimer(engine: eng, formatString: format)
                }
            }
        }
    }

    private func startAniTimer(engine: AniTimePortEngine, formatString: String) {
        let t = DispatchSource.makeTimerSource(queue: portQueue)
        t.schedule(deadline: .now() + 0.2, repeating: 0.25)
        t.setEventHandler { [weak self, weak engine] in
            guard let self, let engine else { return }
            var locked: Int32 = 0
            var pass: Int32 = 0
            let ret = AniTimeProbeLockStatus(&locked, &pass)
            let lockedNow = (locked != 0 || ret == 1)
            let ts = Self.timeString(format: formatString)
            if let err = engine.updateLocked(lockedNow, time: ts) {
                let msg = err.isEmpty ? "unknown error" : err
                if msg != self.lastErrorText {
                    self.lastErrorText = msg
                    self.mgr.logmsg("[overd0se] RebornTime update error: \(msg)")
                }
            }
            if self.lastReportedLocked != lockedNow {
                self.lastReportedLocked = lockedNow
                DispatchQueue.main.async {
                    if self.anitimeEngine != nil {
                        self.refreshAniTimeStatus()
                    }
                }
            }
        }
        anitimeTimer?.cancel()
        anitimeTimer = t
        t.resume()
    }

    private func stopAniTime(keepKeepalive: Bool, completion: (() -> Void)?) {
        anitimeTimer?.cancel()
        anitimeTimer = nil
        let eng = anitimeEngine
        anitimeEngine = nil
        portQueue.async { [weak self] in
            eng?.stop()
            DispatchQueue.main.async {
                guard let self else { completion?(); return }
                if !keepKeepalive {
                    self.disableKeepaliveIfOwned()
                }
                self.refreshAniTimeStatus()
                completion?()
            }
        }
    }

    func updateAniTimeSettings(_ new: AniTimeSettings) {
        let old = anitimeSettings
        guard new != old else { return }
        anitimeSettings = new
        persist()
        guard prepared, let eng = anitimeEngine else { return }
        if old.style != new.style {
            stopAniTime(keepKeepalive: true) { [weak self] in
                self?.startAniTime()
            }
        } else {
            let format = Self.makeFormatString(timeFormat: new.timeFormat, showSeconds: new.showSeconds)
            portQueue.async { [weak self, weak eng] in
                guard let self, let eng else { return }
                eng.clockSize = new.clockSize
                eng.spacing = new.spacing
                eng.hideDate = new.hideDate
                DispatchQueue.main.async {
                    if self.anitimeEngine != nil, let live = self.anitimeEngine {
                        self.startAniTimer(engine: live, formatString: format)
                    }
                }
            }
        }
    }

    func terminateNow() {
        anitimeTimer?.cancel()
        anitimeTimer = nil
        let eng = anitimeEngine
        anitimeEngine = nil
        portQueue.sync {
            eng?.stop()
        }
        disableKeepaliveIfOwned()
        mgr.terminateForLifecycle()
    }
}

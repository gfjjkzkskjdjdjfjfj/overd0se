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
    @Published var roundIconsSettings = RoundIconsSettings()
    @Published var roundIconsStatus = ""
    @Published var ipadDockStatus = ""
    @Published var showTouchesStatus = ""
    @Published var busyTweakID: String?
    @Published var alertTitle: String?
    @Published var alertMessage: String?

    private var preparedProfile = false
    private var preparedOnce = false
    private var anitimeEngine: AniTimePortEngine?
    private var anitimeTimer: DispatchSourceTimer?
    private let portQueue = DispatchQueue(label: "overd0se.anitime.queue", qos: .userInitiated)
    private var roundIconsEngine: RoundIconsPortEngine?
    private var roundIconsTimer: DispatchSourceTimer?
    private var showTouchesEngine: ShowTouchesPortEngine?
    private var showTouchesTimer: DispatchSourceTimer?
    private enum RoundIconsKeys {
        static let configStates = "overd0se_round_icons_config_states"
    }
    private enum IpadDockKeys {
        static let origSup = "overd0se_ipad_dock_orig_sup"
        static let origUtil = "overd0se_ipad_dock_orig_util"
        static let retOne = "overd0se_ipad_dock_ret1"
    }
    private var ipadDockApplied = false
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
        roundIconsSettings = state.roundIcons ?? RoundIconsSettings()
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
        refreshRoundIconsStatus()
        refreshIpadDockStatus()
        refreshShowTouchesStatus()
    }

    private func persist() {
        let state = Overd0seState(sources: sources, installed: installed, anitime: anitimeSettings, roundIcons: roundIconsSettings, language: language)
        store.saveState(state)
    }

    func setLanguage(_ lang: String) {
        let value = (lang == "en") ? "en" : "ru"
        guard value != language else { return }
        language = value
        persist()
        refreshAniTimeStatus()
        refreshRoundIconsStatus()
        refreshIpadDockStatus()
        refreshShowTouchesStatus()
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
        refreshRoundIconsStatus()
        refreshIpadDockStatus()
        refreshShowTouchesStatus()
    }

    func unprepare() {
        guard !preparing else { return }
        preparing = true
        prepareStatus = ""
        stopShowTouches { [weak self] in
            guard let self else { return }
            self.stopRoundIcons(restore: true) { [weak self] in
                guard let self else { return }
                self.stopIpadDock(restore: true) { [weak self] in
                    guard let self else { return }
                    self.stopAniTime(keepKeepalive: false) { [weak self] in
                        guard let self else { return }
                        self.syncKeepalive()
                        self.mgr.teardownForLifecycle(reason: "overd0se-unprepare", reinitAfter: false)
                        self.prepared = false
                        self.preparing = false
                        self.prepareStatus = ""
                        self.prepareError = nil
                        self.lastReportedLocked = nil
                        self.disableAllInstalled()
                        self.refreshAniTimeStatus()
                        self.refreshRoundIconsStatus()
                        self.refreshIpadDockStatus()
                        self.refreshShowTouchesStatus()
                        self.mgr.logmsg("[overd0se] Unprepare complete; KRW/RemoteCall cleaned up")
                    }
                }
            }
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
                self.refreshRoundIconsStatus()
                self.refreshIpadDockStatus()
                self.refreshShowTouchesStatus()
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
        } else if id == Overd0seDefaults.roundIconsID {
            if rec.enabled {
                startRoundIcons()
            } else {
                stopRoundIcons(restore: true) { [weak self] in
                    self?.syncKeepalive()
                    self?.refreshRoundIconsStatus()
                }
            }
        } else if id == Overd0seDefaults.ipadDockID {
            if rec.enabled {
                startIpadDock()
            } else {
                stopIpadDock(restore: true) { [weak self] in
                    self?.refreshIpadDockStatus()
                }
            }
        } else if id == Overd0seDefaults.showTouchesID {
            if rec.enabled {
                startShowTouches()
            } else {
                stopShowTouches { [weak self] in
                    self?.refreshShowTouchesStatus()
                }
            }
        }
    }

    func removeTweak(_ id: String) {
        if id == Overd0seDefaults.anitimeID {
            stopAniTime(keepKeepalive: false) { [weak self] in
                self?.finishRemoveTweak(id)
            }
        } else if id == Overd0seDefaults.roundIconsID {
            stopRoundIcons(restore: true) { [weak self] in
                self?.syncKeepalive()
                self?.finishRemoveTweak(id)
            }
        } else if id == Overd0seDefaults.ipadDockID {
            stopIpadDock(restore: true) { [weak self] in
                self?.finishRemoveTweak(id)
            }
        } else if id == Overd0seDefaults.showTouchesID {
            stopShowTouches { [weak self] in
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
        if id == Overd0seDefaults.roundIconsID {
            UserDefaults.standard.removeObject(forKey: RoundIconsKeys.configStates)
        }
        if id == Overd0seDefaults.ipadDockID {
            let d = UserDefaults.standard
            d.removeObject(forKey: IpadDockKeys.origSup)
            d.removeObject(forKey: IpadDockKeys.origUtil)
            d.removeObject(forKey: IpadDockKeys.retOne)
        }
        refreshAniTimeStatus()
        refreshRoundIconsStatus()
        refreshIpadDockStatus()
        refreshShowTouchesStatus()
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

    private func syncKeepalive() {
        let needed = (anitimeEngine != nil) || (showTouchesEngine != nil) || (roundIconsEngine != nil)
        if needed {
            if !kaenabled {
                toggleka()
                keepaliveEnabledByPort = true
            } else {
                kaensure()
            }
        } else if keepaliveEnabledByPort {
            if kaenabled { toggleka() }
            keepaliveEnabledByPort = false
        }
        keepaliveOn = kaenabled
    }

    private func refreshRoundIconsStatus() {
        let id = Overd0seDefaults.roundIconsID
        if installed[id] == nil {
            roundIconsStatus = L("Round Icons не установлен", "Round Icons is not installed")
        } else if !prepared {
            roundIconsStatus = L("Round Icons установлен и выключен; нажми Prepare, затем включи галочкой",
                                 "Round Icons is installed and disabled; run Prepare, then enable it")
        } else if installed[id]?.enabled != true {
            roundIconsStatus = L("Round Icons выключен; включи галочкой", "Round Icons is disabled; enable it with the checkmark")
        } else if roundIconsEngine == nil {
            roundIconsStatus = L("Запуск Round Icons...", "Starting Round Icons...")
        } else if roundIconsSettings.backgroundMode {
            roundIconsStatus = L("Round Icons активен (авто-обновление каждые 5 сек)", "Round Icons active (auto refresh every 5 sec)")
        } else {
            roundIconsStatus = L("Round Icons активен (фоновое обновление выключено)", "Round Icons active (background refresh off)")
        }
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
        let eng = AniTimePortEngine(remoteCall: proc)
        eng.style = anitimeSettings.style
        eng.clockSize = anitimeSettings.clockSize
        eng.spacing = anitimeSettings.spacing
        eng.hideDate = anitimeSettings.hideDate
        eng.assetsDirectory = dir.path
        anitimeEngine = eng
        syncKeepalive()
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
                    self.syncKeepalive()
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
                    self.syncKeepalive()
                }
                self.refreshAniTimeStatus()
                completion?()
            }
        }
    }

    private static func u64Hex(_ value: UInt64) -> String {
        String(format: "%llx", value)
    }

    private static func parseHexU64(_ value: String?) -> UInt64 {
        guard let value, !value.isEmpty else { return 0 }
        return UInt64(value, radix: 16) ?? 0
    }

    private func refreshIpadDockStatus() {
        let id = Overd0seDefaults.ipadDockID
        if installed[id] == nil {
            ipadDockStatus = L("iPad Dock не установлен", "iPad Dock is not installed")
        } else if !prepared {
            ipadDockStatus = L("iPad Dock установлен и выключен; нажми Prepare, затем включи галочкой",
                               "iPad Dock is installed and disabled; run Prepare, then enable it")
        } else if installed[id]?.enabled != true {
            ipadDockStatus = L("iPad Dock выключен; включи галочкой", "iPad Dock is disabled; enable it with the checkmark")
        } else if !ipadDockApplied {
            ipadDockStatus = L("Запуск iPad Dock...", "Starting iPad Dock...")
        } else {
            ipadDockStatus = L("iPad Dock активен (20 user + 3 recent)", "iPad Dock active (20 user + 3 recent)")
        }
    }

    func startIpadDock() {
        let id = Overd0seDefaults.ipadDockID
        guard Overd0seDevice.isSupported, prepared, let proc = mgr.sbProc, !ipadDockApplied else {
            refreshIpadDockStatus()
            return
        }
        guard let rec = installed[id], rec.enabled else {
            refreshIpadDockStatus()
            return
        }
        refreshIpadDockStatus()
        portQueue.async { [weak self] in
            guard let self else { return }
            let eng = IpadDockPortEngine(remoteCall: proc)
            var err = eng.start()
            if err == nil {
                err = eng.applyFloatingDockUserColumns(20, recents: 3)
            }
            if let err {
                eng.stop()
                DispatchQueue.main.async {
                    self.ipadDockApplied = false
                    if var rec = self.installed[id] {
                        rec.enabled = false
                        self.installed[id] = rec
                        self.persist()
                    }
                    self.refreshIpadDockStatus()
                    self.presentAlert(title: self.L("iPad Dock не запущен", "iPad Dock failed to start"), message: err)
                }
                return
            }
            let d = UserDefaults.standard
            d.set(Self.u64Hex(eng.savedOriginalSupportedIMP), forKey: IpadDockKeys.origSup)
            d.set(Self.u64Hex(eng.savedOriginalUtilitiesIMP), forKey: IpadDockKeys.origUtil)
            d.set(Self.u64Hex(eng.savedReturnOneIMP), forKey: IpadDockKeys.retOne)
            eng.stop()
            self.mgr.logmsg("[overd0se] iPad Dock applied (20 user + 3 recent)")
            DispatchQueue.main.async {
                guard self.installed[id]?.enabled == true else { return }
                self.ipadDockApplied = true
                self.refreshIpadDockStatus()
            }
        }
    }

    private func stopIpadDock(restore: Bool, completion: (() -> Void)?) {
        guard restore else {
            DispatchQueue.main.async {
                self.ipadDockApplied = false
                self.refreshIpadDockStatus()
                completion?()
            }
            return
        }
        let proc = mgr.sbProc
        portQueue.async { [weak self] in
            guard let self else {
                DispatchQueue.main.async { completion?() }
                return
            }
            let d = UserDefaults.standard
            let savedSup = d.string(forKey: IpadDockKeys.origSup)
            let savedUtil = d.string(forKey: IpadDockKeys.origUtil)
            let savedRet = d.string(forKey: IpadDockKeys.retOne)
            let hasState = !(savedSup ?? "").isEmpty || !(savedUtil ?? "").isEmpty || !(savedRet ?? "").isEmpty
            if hasState, let proc {
                let eng = IpadDockPortEngine(remoteCall: proc)
                eng.savedOriginalSupportedIMP = Self.parseHexU64(savedSup)
                eng.savedOriginalUtilitiesIMP = Self.parseHexU64(savedUtil)
                eng.savedReturnOneIMP = Self.parseHexU64(savedRet)
                var err = eng.start()
                if err == nil {
                    err = eng.restoreFloatingDock()
                }
                if err == nil {
                    err = eng.setDockColumns(4)
                }
                if let err {
                    self.mgr.logmsg("[overd0se] iPad Dock restore error: \(err)")
                }
                eng.stop()
            }
            d.removeObject(forKey: IpadDockKeys.origSup)
            d.removeObject(forKey: IpadDockKeys.origUtil)
            d.removeObject(forKey: IpadDockKeys.retOne)
            DispatchQueue.main.async {
                self.ipadDockApplied = false
                self.refreshIpadDockStatus()
                completion?()
            }
        }
    }

    // MARK: - Round Icons module

    private func loadRoundIconsSavedStates(into eng: RoundIconsPortEngine) {
        guard let stored = UserDefaults.standard.dictionary(forKey: RoundIconsKeys.configStates) as? [String: Data], !stored.isEmpty else { return }
        let dict = NSMutableDictionary()
        for (k, v) in stored { dict[k] = v }
        eng.savedConfigStates = dict
    }

    func startRoundIcons() {
        let id = Overd0seDefaults.roundIconsID
        guard Overd0seDevice.isSupported, prepared, let proc = mgr.sbProc, roundIconsEngine == nil else {
            refreshRoundIconsStatus()
            return
        }
        guard let rec = installed[id], rec.enabled else {
            refreshRoundIconsStatus()
            return
        }
        let eng = RoundIconsPortEngine(remoteCall: proc)
        loadRoundIconsSavedStates(into: eng)
        roundIconsEngine = eng
        refreshRoundIconsStatus()
        portQueue.async { [weak self, weak eng] in
            guard let self, let eng else { return }
            if let err = eng.applyRoundIcons() {
                let msg = err.isEmpty ? "unknown error" : err
                DispatchQueue.main.async {
                    self.roundIconsEngine = nil
                    if var rec = self.installed[id] {
                        rec.enabled = false
                        self.installed[id] = rec
                        self.persist()
                    }
                    self.syncKeepalive()
                    self.refreshRoundIconsStatus()
                    self.presentAlert(title: self.L("Round Icons не запущен", "Round Icons failed to start"), message: msg)
                }
                return
            }
            if let saved = eng.savedConfigStates as? [String: Data] {
                UserDefaults.standard.set(saved, forKey: RoundIconsKeys.configStates)
            }
            self.mgr.logmsg("[overd0se] Round Icons applied (background=\(self.roundIconsSettings.backgroundMode ? 1 : 0))")
            DispatchQueue.main.async {
                guard self.roundIconsEngine != nil else { return }
                self.syncKeepalive()
                self.refreshRoundIconsStatus()
                self.startRoundIconsTimer()
            }
        }
    }

    func handleScenePhaseBackground() {
        if prepared { syncKeepalive() }
        guard Overd0seDevice.isSupported, prepared,
              roundIconsSettings.backgroundMode,
              installed[Overd0seDefaults.roundIconsID]?.enabled == true,
              let eng = roundIconsEngine, mgr.sbProc != nil else { return }
        portQueue.async { _ = eng.refreshRoundIconsVisible() }
    }

    func handleScenePhaseActive() {
        if prepared { syncKeepalive() }
        guard Overd0seDevice.isSupported, prepared,
              roundIconsSettings.backgroundMode,
              installed[Overd0seDefaults.roundIconsID]?.enabled == true,
              let eng = roundIconsEngine, mgr.sbProc != nil else { return }
        portQueue.async { _ = eng.refreshRoundIconsVisible() }
    }

    private func startRoundIconsTimer() {
        roundIconsTimer?.cancel()
        roundIconsTimer = nil
        guard roundIconsEngine != nil, roundIconsSettings.backgroundMode else { return }
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            guard let self,
                  self.installed[Overd0seDefaults.roundIconsID]?.enabled == true,
                  self.roundIconsSettings.backgroundMode,
                  let eng = self.roundIconsEngine, self.mgr.sbProc != nil else { return }
            kaensure()
            self.keepaliveOn = kaenabled
            self.portQueue.async { _ = eng.refreshRoundIconsVisible() }
        }
        roundIconsTimer = timer
        timer.resume()
    }

    private func stopRoundIcons(restore: Bool, completion: (() -> Void)?) {
        roundIconsTimer?.cancel()
        roundIconsTimer = nil
        let eng = roundIconsEngine
        roundIconsEngine = nil
        portQueue.async { [weak self] in
            if restore, let eng {
                _ = eng.restoreSquareIcons()
                UserDefaults.standard.removeObject(forKey: RoundIconsKeys.configStates)
            }
            eng?.stop()
            DispatchQueue.main.async {
                guard let self else { completion?(); return }
                self.syncKeepalive()
                self.refreshRoundIconsStatus()
                completion?()
            }
        }
    }

    func setRoundIconsBackgroundMode(_ enabled: Bool) {
        var s = roundIconsSettings
        s.backgroundMode = enabled
        updateRoundIconsSettings(s)
    }

    func updateRoundIconsSettings(_ new: RoundIconsSettings) {
        let old = roundIconsSettings
        guard new != old else { return }
        roundIconsSettings = new
        persist()
        if old.backgroundMode != new.backgroundMode {
            if new.backgroundMode && roundIconsEngine != nil {
                startRoundIconsTimer()
            } else {
                roundIconsTimer?.cancel()
                roundIconsTimer = nil
            }
        }
        refreshRoundIconsStatus()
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

    // MARK: - Show Touches module

    private func refreshShowTouchesStatus() {
        let id = Overd0seDefaults.showTouchesID
        if installed[id] == nil {
            showTouchesStatus = L("Show Touches не установлен", "Show Touches is not installed")
        } else if !prepared {
            showTouchesStatus = L("Show Touches установлен и выключен; нажми Prepare, затем включи галочкой",
                                  "Show Touches is installed and disabled; run Prepare, then enable it")
        } else if installed[id]?.enabled != true {
            showTouchesStatus = L("Show Touches выключен; включи галочкой", "Show Touches is disabled; enable it with the checkmark")
        } else if showTouchesEngine == nil {
            showTouchesStatus = L("Запуск Show Touches...", "Starting Show Touches...")
        } else {
            showTouchesStatus = L("Show Touches активен (белые точки касания)", "Show Touches active (white touch dots)")
        }
    }

    func startShowTouches() {
        let id = Overd0seDefaults.showTouchesID
        guard Overd0seDevice.isSupported, prepared, let proc = mgr.sbProc, showTouchesEngine == nil else {
            refreshShowTouchesStatus()
            return
        }
        guard let rec = installed[id], rec.enabled else {
            refreshShowTouchesStatus()
            return
        }
        let eng = ShowTouchesPortEngine(remoteCall: proc)
        showTouchesEngine = eng
        syncKeepalive()
        refreshShowTouchesStatus()
        portQueue.async { [weak self, weak eng] in
            guard let self, let eng else { return }
            if let err = eng.start() {
                let msg = err.isEmpty ? "unknown error" : err
                DispatchQueue.main.async {
                    if self.showTouchesEngine === eng {
                        self.showTouchesEngine = nil
                    }
                    if var rec = self.installed[id] {
                        rec.enabled = false
                        self.installed[id] = rec
                        self.persist()
                    }
                    self.syncKeepalive()
                    self.refreshShowTouchesStatus()
                    self.presentAlert(title: self.L("Show Touches не запущен", "Show Touches failed to start"), message: msg)
                }
                return
            }
            self.mgr.logmsg("[overd0se] Show Touches started")
            DispatchQueue.main.async {
                guard self.showTouchesEngine === eng, self.installed[id]?.enabled == true else {
                    self.stopShowTouches { }
                    return
                }
                self.startShowTouchesTimer(engine: eng)
                self.refreshShowTouchesStatus()
            }
        }
    }

    private func startShowTouchesTimer(engine: ShowTouchesPortEngine) {
        let t = DispatchSource.makeTimerSource(queue: portQueue)
        t.schedule(deadline: .now() + .milliseconds(16), repeating: .milliseconds(16), leeway: .milliseconds(1))
        t.setEventHandler { [weak engine] in
            guard let engine else { return }
            _ = engine.pollAndUpdate()
        }
        showTouchesTimer?.cancel()
        showTouchesTimer = t
        t.resume()
    }

    private func stopShowTouches(completion: (() -> Void)?) {
        showTouchesTimer?.cancel()
        showTouchesTimer = nil
        let eng = showTouchesEngine
        showTouchesEngine = nil
        portQueue.async { [weak self] in
            eng?.stop()
            DispatchQueue.main.async {
                guard let self else { completion?(); return }
                self.syncKeepalive()
                self.refreshShowTouchesStatus()
                completion?()
            }
        }
    }

    func terminateNow() {
        showTouchesTimer?.cancel()
        showTouchesTimer = nil
        let seng = showTouchesEngine
        showTouchesEngine = nil
        portQueue.sync {
            seng?.stop()
        }
        anitimeTimer?.cancel()
        anitimeTimer = nil
        let aeng = anitimeEngine
        anitimeEngine = nil
        portQueue.sync {
            aeng?.stop()
        }
        let reng = roundIconsEngine
        roundIconsEngine = nil
        portQueue.sync {
            reng?.stop()
        }
        syncKeepalive()
        mgr.terminateForLifecycle()
    }
}

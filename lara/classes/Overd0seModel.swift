import Foundation
import Combine
import Dispatch
import Darwin

final class Overd0seModel: ObservableObject {
    let mgr = laramgr.shared
    let store = Overd0seStore.shared

    @Published var prepared = false
    @Published var preparing = false
    @Published var prepareStatus = "Not prepared"
    @Published var prepareError: String?
    @Published var keepaliveOn = false
    @Published var catalog: [TweakManifest] = []
    @Published var catalogStatus = ""
    @Published var repoBusy = false
    @Published var sources: [String] = []
    @Published var installed: [String: InstalledRecord] = [:]
    @Published var anitimeSettings = AniTimeSettings()
    @Published var anitimeStatus = "AniTime не установлен"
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

    init() {
        let state = store.loadState()
        sources = state.sources.isEmpty ? [Overd0seDefaults.defaultRepoURL] : state.sources
        var loadedInstalled = state.installed
        var changed = false
        for (id, var rec) in loadedInstalled {
            if rec.enabled {
                rec.enabled = false
                loadedInstalled[id] = rec
                changed = true
            }
        }
        installed = loadedInstalled
        anitimeSettings = state.anitime
        catalog = store.loadCatalogCache()
        if changed {
            persist()
        }
        if installed[Overd0seDefaults.anitimeID] != nil {
            anitimeStatus = "AniTime установлен и выключен; нажми Prepare, затем включи галочкой"
        }
    }

    private func persist() {
        let state = Overd0seState(sources: sources, installed: installed, anitime: anitimeSettings)
        store.saveState(state)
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
            presentAlert(title: "Неподдерживаемое устройство",
                         message: "Требуется iPhone 15,x на сборке iOS 24B119. Сейчас: \(Overd0seDevice.machine) / \(Overd0seDevice.build)")
            return
        }
        guard !preparing, !prepared else { return }
        guard preparedProfile else {
            presentAlert(title: "Профиль недоступен", message: "Не удалось загрузить signed profile для этого устройства/сборки.")
            return
        }
        preparing = true
        prepareError = nil
        prepareStatus = "Шаг 1/2: Init KRW..."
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
                self.prepareStatus = "Init KRW failed"
                self.prepareError = self.mgr.dsstatus.isEmpty ? "Unknown KRW error" : self.mgr.dsstatus
                self.presentAlert(title: "Prepare failed", message: self.prepareError ?? "Init KRW failed")
            }
        }
    }

    private func startRemoteCallStep() {
        prepareStatus = "Шаг 2/2: Init RemoteCall on SpringBoard..."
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
                self.preparing = false
                self.prepareStatus = "Init RemoteCall failed"
                self.prepareError = err.isEmpty ? "Unknown RemoteCall error" : err
                self.mgr.teardownForLifecycle(reason: "overd0se-prepare-failed", reinitAfter: false)
                self.presentAlert(title: "Prepare failed", message: self.prepareError ?? "RemoteCall failed")
            }
        }
    }

    private func finishPrepare() {
        prepared = true
        preparing = false
        prepareStatus = "Prepared: KRW + RemoteCall готовы"
        prepareError = nil
        mgr.logmsg("[overd0se] Prepare complete")
        if installed[Overd0seDefaults.anitimeID] == nil {
            anitimeStatus = "AniTime не установлен"
        } else if installed[Overd0seDefaults.anitimeID]?.enabled == true {
            startAniTime()
        } else {
            anitimeStatus = "AniTime выключен; включи галочкой"
        }
    }

    func unprepare() {
        guard !preparing else { return }
        preparing = true
        prepareStatus = "Остановка модулей и очистка KRW/RemoteCall..."
        stopAniTime(keepKeepalive: false) { [weak self] in
            guard let self else { return }
            self.disableKeepaliveIfOwned()
            self.mgr.teardownForLifecycle(reason: "overd0se-unprepare", reinitAfter: false)
            self.prepared = false
            self.preparing = false
            self.prepareStatus = "Not prepared"
            self.prepareError = nil
            self.lastReportedLocked = nil
            self.disableAllInstalled()
            self.anitimeStatus = self.installed[Overd0seDefaults.anitimeID] == nil ? "AniTime не установлен" : "AniTime выключен; нажми Prepare"
            self.mgr.logmsg("[overd0se] Unprepare complete; KRW/RemoteCall cleaned up")
        }
    }

    // MARK: - Repository / catalog

    func refreshRepos() {
        guard !repoBusy else { return }
        let urls = sources.isEmpty ? [Overd0seDefaults.defaultRepoURL] : sources
        repoBusy = true
        catalogStatus = "Обновление каталога..."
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
                    errors.append("\(url): \(error.localizedDescription)")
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
                self.catalogStatus = "Загружено твиков: \(list.count)"
            } else {
                self.catalogStatus = errors.isEmpty ? "Каталог пуст" : "Ошибка каталога: \(errors.joined(separator: "; "))"
            }
        }
    }

    func addSource(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            presentAlert(title: "Неверный URL", message: "Укажи http(s)-ссылку на repo.json")
            return
        }
        guard !sources.contains(value) else {
            presentAlert(title: "Источник уже добавлен", message: value)
            return
        }
        sources.append(value)
        persist()
        refreshRepos()
    }

    func removeSource(_ url: String) {
        guard sources.count > 1 else {
            presentAlert(title: "Нельзя удалить", message: "Должен остаться хотя бы один источник.")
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
            presentAlert(title: "Сначала Prepare", message: "Скачивание и установка твиков доступны только после Prepare (KRW + RemoteCall).")
            return
        }
        guard busyTweakID == nil else { return }
        busyTweakID = tweak.id
        catalogStatus = "Скачивание \(tweak.name)..."
        store.downloadAndInstall(tweak: tweak) { [weak self] result in
            guard let self else { return }
            self.busyTweakID = nil
            switch result {
            case .success:
                let rec = InstalledRecord(id: tweak.id, name: tweak.name, version: tweak.version, enabled: false, installedAt: Date())
                self.installed[tweak.id] = rec
                self.persist()
                self.catalogStatus = "\(tweak.name) установлен (выключен)"
                self.mgr.logmsg("[overd0se] installed \(tweak.id) v\(tweak.version) (disabled)")
                if tweak.id == Overd0seDefaults.anitimeID {
                    self.anitimeStatus = "AniTime установлен и выключен; включи галочкой"
                }
            case .failure(let error):
                self.catalogStatus = "Ошибка установки: \(error.localizedDescription)"
                self.presentAlert(title: "Не удалось установить", message: error.localizedDescription)
            }
        }
    }

    func toggleTweak(_ id: String) {
        guard prepared else {
            presentAlert(title: "Сначала Prepare", message: "Включение и выключение твиков доступно только после Prepare (KRW + RemoteCall).")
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
                stopAniTime(keepKeepalive: false, completion: nil)
                anitimeStatus = "AniTime выключен"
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
        if id == Overd0seDefaults.anitimeID {
            anitimeStatus = "AniTime не установлен"
        }
        catalogStatus = "Твик удалён"
    }

    // MARK: - AniTime module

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
        guard Overd0seDevice.isSupported, prepared, let proc = mgr.sbProc, anitimeEngine == nil else { return }
        guard let rec = installed[Overd0seDefaults.anitimeID], rec.enabled else {
            anitimeStatus = "AniTime выключен"
            return
        }
        let dir = store.packageDirectory(for: Overd0seDefaults.anitimeID)
        let hasAnimated = FileManager.default.fileExists(atPath: dir.appendingPathComponent("animated/colon.gif").path)
        let hasStatic = FileManager.default.fileExists(atPath: dir.appendingPathComponent("static/colon.gif").path)
        guard hasAnimated || hasStatic else {
            anitimeStatus = "Пакет AniTime не установлен или повреждён"
            presentAlert(title: "AniTime", message: "Пакет не установлен или повреждён. Переустанови AniTime из каталога.")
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
        anitimeStatus = "Запуск AniTime..."
        lastReportedLocked = nil
        lastErrorText = ""
        let format = Self.makeFormatString(timeFormat: anitimeSettings.timeFormat, showSeconds: anitimeSettings.showSeconds)
        portQueue.async { [weak self, weak eng] in
            guard let self, let eng else { return }
            if let err = eng.start() {
                let msg = err.isEmpty ? "unknown error" : err
                DispatchQueue.main.async {
                    self.anitimeEngine = nil
                    self.anitimeStatus = "Ошибка AniTime: \(msg)"
                    self.disableKeepaliveIfOwned()
                    self.presentAlert(title: "AniTime не запущен", message: msg)
                }
                return
            }
            self.mgr.logmsg("[overd0se] AniTime started (style=\(self.anitimeSettings.style))")
            DispatchQueue.main.async {
                if self.anitimeEngine != nil {
                    self.anitimeStatus = "AniTime активен"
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
                    self.mgr.logmsg("[overd0se] AniTime update error: \(msg)")
                }
            }
            if self.lastReportedLocked != lockedNow {
                self.lastReportedLocked = lockedNow
                DispatchQueue.main.async {
                    if self.anitimeEngine != nil {
                        self.anitimeStatus = lockedNow ? "AniTime активен (экран заблокирован)" : "AniTime активен"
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

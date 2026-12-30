import SwiftUI
import UIKit

struct Overd0seRootView: View {
    @StateObject private var model = Overd0seModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if Overd0seDevice.isSupported {
                Overd0seMainView(model: model)
            } else {
                UnsupportedDeviceView(model: model)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            model.terminateNow()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background {
                model.handleScenePhaseBackground()
            } else if phase == .active {
                model.handleScenePhaseActive()
            }
        }
    }
}

struct UnsupportedDeviceView: View {
    @ObservedObject var model: Overd0seModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.red)
                Text("overd0se")
                    .font(.largeTitle.bold())
                Text(model.L("Неподдерживаемое устройство", "Unsupported device"))
                    .font(.title3.bold())
                Text(model.L("overd0se работает только на iPhone 15,x (iPhone15,2 / 15,3 / 15,4 / 15,5) со сборкой iOS 24B119.",
                             "overd0se only works on iPhone 15,x (iPhone15,2 / 15,3 / 15,4 / 15,5) with iOS build 24B119."))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                VStack(spacing: 6) {
                    Text("\(model.L("Текущее устройство", "Current device")): \(Overd0seDevice.machine)")
                    Text("\(model.L("Текущая сборка", "Current build")): \(Overd0seDevice.build)")
                }
                .font(.system(.footnote, design: .monospaced))
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                Text(model.L("KRW и RemoteCall не запускались.", "KRW and RemoteCall were not started."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(28)
            .navigationTitle("overd0se")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct Overd0seMainView: View {
    @ObservedObject var model: Overd0seModel
    @ObservedObject private var logger = globallogger
    @State private var selectedTab = 0
    @State private var newSourceText = ""

    var body: some View {
        TabView(selection: $selectedTab) {
            tweaksTab
                .tabItem { Label(model.L("Твики", "Tweaks"), systemImage: "square.grid.2x2.fill") }
                .tag(0)
            installedTab
                .tabItem { Label(model.L("Установленные", "Installed"), systemImage: "checkmark.seal.fill") }
                .tag(1)
            sourcesTab
                .tabItem { Label(model.L("Источники", "Sources"), systemImage: "globe") }
                .tag(2)
            logTab
                .tabItem { Label(model.L("Лог", "Log"), systemImage: "terminal.fill") }
                .tag(3)
            settingsTab
                .tabItem { Label(model.L("Настройки", "Settings"), systemImage: "gearshape.fill") }
                .tag(4)
        }
        .onAppear {
            model.prepareIfNeeded()
            model.refreshRepos()
        }
    }

    private var logText: String {
        let lines = logger.logs.suffix(200)
        return lines.isEmpty ? model.L("(лог пуст)", "(log is empty)") : lines.joined(separator: "\n")
    }

    // MARK: - Prepare card

    private var prepareSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "iphone.gen3")
                    .font(.title2)
                    .foregroundStyle(.green)
                Text("\(Overd0seDevice.machine) / \(Overd0seDevice.build)")
                    .font(.system(.headline, design: .monospaced))
                Spacer()
                if model.prepared {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                }
            }
            if model.prepared {
                HStack {
                    Label("Prepared", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.headline)
                    Spacer()
                    Text(model.keepaliveOn ? "Keepalive ON" : "Keepalive OFF")
                        .font(.caption)
                        .foregroundStyle(model.keepaliveOn ? .green : .secondary)
                }
                Button(role: .destructive) {
                    model.unprepare()
                } label: {
                    Label(model.L("Остановить и очистить", "Stop & Unprepare"), systemImage: "xmark.shield")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(model.preparing)
            } else {
                Button {
                    model.prepare()
                } label: {
                    HStack(spacing: 8) {
                        if model.preparing { ProgressView().tint(.white) }
                        Image(systemName: "bolt.shield.fill")
                        Text(model.preparing ? model.L("Подготовка...", "Preparing...") : "Prepare")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.preparing || !Overd0seDevice.isSupported)
            }
        } header: {
            Text(model.L("Устройство / Prepare", "Device / Prepare"))
        }
    }

    // MARK: - Tweaks tab

    private var tweaksTab: some View {
        NavigationStack {
            List {
                prepareSection
                Section {
                    if model.repoBusy && model.catalog.isEmpty {
                        HStack { ProgressView(); Text(model.L("Загрузка каталога...", "Loading catalog...")) }
                    }
                    if model.catalog.isEmpty {
                        if model.repoBusy {
                            EmptyView()
                        } else if !model.catalogStatus.isEmpty {
                            Text(model.catalogStatus).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text(model.L("Каталог пуст. Добавь источник во вкладке Источники или обнови.",
                                         "Catalog is empty. Add a source in Sources or refresh."))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(model.catalog) { tweak in
                        CatalogRow(model: model, tweak: tweak)
                    }
                } header: {
                    Text(model.L("Каталог", "Catalog"))
                }
            }
            .navigationTitle("overd0se")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        model.refreshRepos()
                    } label: {
                        if model.repoBusy { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(model.repoBusy)
                }
            }
        }
    }

    // MARK: - Installed tab

    private var installedTab: some View {
        NavigationStack {
            List {
                if model.installed.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "shippingbox").font(.system(size: 42)).foregroundStyle(.secondary)
                        Text(model.L("Нет установленных твиков", "No installed tweaks")).font(.headline)
                        Text(model.L("Установи твик из вкладки Твики после Prepare.",
                                     "Install a tweak from Tweaks after Prepare."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    if !model.prepared {
                        Text(model.L("Сначала Prepare — включение/выключение твиков недоступно. Все твики по умолчанию выключены.",
                                     "Run Prepare first — enabling/disabling tweaks is unavailable. All tweaks are disabled by default."))
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    ForEach(model.installed.values.sorted { $0.installedAt > $1.installedAt }, id: \.id) { rec in
                        InstalledRow(model: model, record: rec)
                    }
                }
            }
            .navigationTitle(model.L("Установленные", "Installed"))
        }
    }

    // MARK: - Sources tab

    private var sourcesTab: some View {
        NavigationStack {
            List {
                Section(model.L("Источники", "Sources")) {
                    ForEach(model.sources, id: \.self) { source in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            if source == model.sources.first {
                                Text(model.L("по умолчанию", "default")).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                model.removeSource(source)
                            } label: {
                                Label(model.L("Удалить", "Delete"), systemImage: "trash")
                            }
                        }
                    }
                }
                Section(model.L("Добавить источник", "Add source")) {
                    TextField("https://.../repo.json", text: $newSourceText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button(model.L("Добавить источник", "Add source")) {
                        model.addSource(newSourceText)
                        newSourceText = ""
                    }
                    .disabled(newSourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Section {
                    Button {
                        model.refreshRepos()
                    } label: {
                        HStack {
                            if model.repoBusy { ProgressView() }
                            Text(model.repoBusy ? model.L("Обновление...", "Refreshing...") : model.L("Обновить каталог", "Refresh catalog"))
                        }
                    }
                    .disabled(model.repoBusy)
                }
            }
            .navigationTitle(model.L("Источники", "Sources"))
        }
    }

    // MARK: - Log tab

    private var logTab: some View {
        NavigationStack {
            ScrollView {
                Text(logText)
                    .font(.system(size: 11, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .textSelection(.enabled)
            }
            .navigationTitle(model.L("Лог", "Log"))
        }
    }

    // MARK: - Settings tab

    private var settingsTab: some View {
        NavigationStack {
            List {
                Section(model.L("Язык", "Language")) {
                    Picker(model.L("Язык интерфейса", "Interface language"), selection: Binding(get: {
                        model.language
                    }, set: { value in
                        model.setLanguage(value)
                    })) {
                        Text("Русский").tag("ru")
                        Text("English").tag("en")
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle(model.L("Настройки", "Settings"))
        }
    }
}

struct TweakIconView: View {
    @ObservedObject var model: Overd0seModel
    let tweakID: String
    let iconURL: String?
    let size: CGFloat

    private var localIcon: UIImage? {
        let path = Overd0seStore.shared.packageDirectory(for: tweakID).appendingPathComponent("icon.png").path
        if let ui = UIImage(contentsOfFile: path) { return ui }
        if tweakID == Overd0seDefaults.roundIconsID {
            return UIImage(named: "RoundIconsIcon")
        }
        if tweakID == Overd0seDefaults.ipadDockID {
            return UIImage(named: "IpadDockIcon")
        }
        if tweakID == Overd0seDefaults.showTouchesID {
            return UIImage(named: "ShowTouchesIcon")
        }
        return nil
    }

    var body: some View {
        Group {
            if let ui = localIcon {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
            } else if let iconURL, let url = URL(string: iconURL),
                      let scheme = url.scheme, scheme.hasPrefix("http") {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24))
    }

    private var placeholder: some View {
        let isRound = tweakID == Overd0seDefaults.roundIconsID
        let isDock = tweakID == Overd0seDefaults.ipadDockID
        let isTouch = tweakID == Overd0seDefaults.showTouchesID
        let tint: UIColor = isRound ? .systemBlue : (isDock ? .systemTeal : (isTouch ? .systemIndigo : .systemPurple))
        let symbol = isRound ? "circle.circle.fill" : (isDock ? "dock.rectangle" : (isTouch ? "hand.tap.fill" : "clock.fill"))
        return ZStack {
            Color(tint).opacity(0.18)
            Image(systemName: symbol)
                .font(.system(size: size * 0.45))
                .foregroundStyle(Color(tint))
        }
    }
}

struct CatalogRow: View {
    @ObservedObject var model: Overd0seModel
    let tweak: TweakManifest

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink {
                TweakDetailView(model: model, tweak: tweak)
            } label: {
                HStack(spacing: 12) {
                    TweakIconView(model: model, tweakID: tweak.id, iconURL: tweak.icon, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tweak.name).font(.headline)
                        Text("v\(tweak.version) · \(tweak.author ?? "overd0se")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(tweak.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            Spacer(minLength: 6)
            if model.installed[tweak.id] != nil {
                Label(model.L("Установлен", "Installed"), systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .foregroundStyle(.green)
                    .accessibilityLabel(model.L("Установлен", "Installed"))
            } else if model.busyTweakID == tweak.id {
                ProgressView()
            } else {
                Button(model.L("Установить", "Install")) {
                    model.install(tweak)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!model.prepared || model.busyTweakID != nil)
            }
        }
    }
}

struct InstalledRow: View {
    @ObservedObject var model: Overd0seModel
    let record: InstalledRecord

    private var manifest: TweakManifest? {
        model.catalog.first { $0.id == record.id }
    }

    var body: some View {
        HStack(spacing: 12) {
            NavigationLink {
                TweakSettingsView(model: model, id: record.id, fallbackName: record.name, fallbackVersion: record.version)
            } label: {
                HStack(spacing: 12) {
                    TweakIconView(model: model, tweakID: record.id, iconURL: manifest?.icon, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.name).font(.headline)
                        Text("v\(record.version) · \(record.enabled ? model.L("включён", "enabled") : model.L("выключен", "disabled"))")
                            .font(.caption)
                            .foregroundStyle(record.enabled ? .green : .secondary)
                    }
                }
            }
            Spacer(minLength: 6)
            Button {
                model.toggleTweak(record.id)
            } label: {
                Image(systemName: record.enabled ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 26))
                    .foregroundStyle(record.enabled ? .green : .secondary.opacity(model.prepared ? 1.0 : 0.35))
            }
            .buttonStyle(.borderless)
            .disabled(!model.prepared)
            .accessibilityLabel(record.enabled ? model.L("Выключить", "Disable") : model.L("Включить", "Enable"))
        }
    }
}

struct TweakDetailView: View {
    @ObservedObject var model: Overd0seModel
    let tweak: TweakManifest

    var body: some View {
        if model.installed[tweak.id] != nil {
            TweakSettingsView(model: model, id: tweak.id, fallbackName: tweak.name, fallbackVersion: tweak.version)
        } else {
            List {
                Section {
                    HStack(spacing: 14) {
                        TweakIconView(model: model, tweakID: tweak.id, iconURL: tweak.icon, size: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tweak.name).font(.title2.bold())
                            Text("v\(tweak.version) · \(tweak.author ?? "overd0se")")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section(model.L("Описание", "Description")) {
                    Text(tweak.description)
                }
                Section {
                    if !model.prepared {
                        Label(model.L("Сначала Prepare — установка недоступна", "Run Prepare first — installation is unavailable"),
                              systemImage: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if model.busyTweakID == tweak.id {
                        HStack { ProgressView(); Text(model.L("Скачивание и установка...", "Downloading and installing...")) }
                    } else {
                        Button {
                            model.install(tweak)
                        } label: {
                            Label(model.L("Установить", "Install"), systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!model.prepared || model.busyTweakID != nil)
                    }
                    if let size = tweak.size {
                        Text(String(format: model.L("Размер: %.2f МБ", "Size: %.2f MB"), Double(size) / 1024.0 / 1024.0))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let sha = tweak.sha256 {
                        Text("SHA256: \(sha)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle(tweak.name)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct TweakSettingsView: View {
    @ObservedObject var model: Overd0seModel
    let id: String
    let fallbackName: String
    let fallbackVersion: String

    private var manifest: TweakManifest? {
        model.catalog.first { $0.id == id }
    }

    private var styleBinding: Binding<String> {
        Binding(get: { model.anitimeSettings.style }, set: { newValue in
            var s = model.anitimeSettings; s.style = newValue; model.updateAniTimeSettings(s)
        })
    }
    private var sizeBinding: Binding<String> {
        Binding(get: { model.anitimeSettings.clockSize }, set: { newValue in
            var s = model.anitimeSettings; s.clockSize = newValue; model.updateAniTimeSettings(s)
        })
    }
    private var spacingBinding: Binding<String> {
        Binding(get: { model.anitimeSettings.spacing }, set: { newValue in
            var s = model.anitimeSettings; s.spacing = newValue; model.updateAniTimeSettings(s)
        })
    }
    private var formatBinding: Binding<Int> {
        Binding(get: { model.anitimeSettings.timeFormat }, set: { newValue in
            var s = model.anitimeSettings; s.timeFormat = newValue; model.updateAniTimeSettings(s)
        })
    }
    private var secondsBinding: Binding<Bool> {
        Binding(get: { model.anitimeSettings.showSeconds }, set: { newValue in
            var s = model.anitimeSettings; s.showSeconds = newValue; model.updateAniTimeSettings(s)
        })
    }
    private var hideDateBinding: Binding<Bool> {
        Binding(get: { model.anitimeSettings.hideDate }, set: { newValue in
            var s = model.anitimeSettings; s.hideDate = newValue; model.updateAniTimeSettings(s)
        })
    }

    var body: some View {
        List {
            if id == Overd0seDefaults.ipadDockID {
                Section {
                    HStack(spacing: 14) {
                        TweakIconView(model: model, tweakID: id, iconURL: manifest?.icon, size: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(manifest?.name ?? fallbackName).font(.title2.bold())
                            Text("v\(manifest?.version ?? fallbackVersion) · \(manifest?.author ?? "overd0se")")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section(model.L("Статус", "Status")) {
                    Label(model.ipadDockStatus, systemImage: model.installed[id]?.enabled == true ? "dock.rectangle" : "dock.rectangle")
                        .foregroundStyle(model.installed[id]?.enabled == true ? .green : .secondary)
                    if !model.prepared {
                        Text(model.L("Prepare не выполнен — настройки сохранятся и применятся после Prepare.",
                                     "Prepare has not been run — settings are saved and will apply after Prepare."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section(model.L("iPad Dock", "iPad Dock")) {
                    Text(model.L("Плавающий iPad-док: 20 пользовательских иконок + 3 recent apps, разделитель и App Library. При выключении возвращает стандартный iPhone-док.",
                                 "Floating iPad dock: 20 user icons + 3 recent apps, divider and App Library. Disabling restores the stock iPhone dock."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Toggle(model.L("iPad Dock включён", "iPad Dock enabled"), isOn: Binding(get: {
                        model.installed[id]?.enabled ?? false
                    }, set: { _ in
                        model.toggleTweak(id)
                    }))
                    .disabled(!model.prepared)
                    if !model.prepared {
                        Text(model.L("Сначала Prepare — включение твиков недоступно.",
                                     "Run Prepare first — enabling tweaks is unavailable."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    Text(model.L("Включение", "Enable"))
                }
            } else if id == Overd0seDefaults.roundIconsID {
                Section {
                    HStack(spacing: 14) {
                        TweakIconView(model: model, tweakID: id, iconURL: manifest?.icon, size: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(manifest?.name ?? fallbackName).font(.title2.bold())
                            Text("v\(manifest?.version ?? fallbackVersion) · \(manifest?.author ?? "overd0se")")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section(model.L("Статус", "Status")) {
                    Label(model.roundIconsStatus, systemImage: model.installed[id]?.enabled == true ? "circle.circle.fill" : "circle")
                        .foregroundStyle(model.installed[id]?.enabled == true ? .green : .secondary)
                    if !model.prepared {
                        Text(model.L("Prepare не выполнен — настройки сохранятся и применятся после Prepare.",
                                     "Prepare has not been run — settings are saved and will apply after Prepare."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section(model.L("Round Icons", "Round Icons")) {
                    Toggle(model.L("Фоновый режим", "Background mode"), isOn: Binding(get: {
                        model.roundIconsSettings.backgroundMode
                    }, set: { newValue in
                        model.setRoundIconsBackgroundMode(newValue)
                    }))
                    Text(model.L("Включено: при уходе приложения в фон и возврате в него выполняется одно обновление видимых иконок и слоёв Liquid Glass (без постоянного таймера и удержания процесса в фоне). Выключено: иконки применяются один раз при включении твика.",
                                 "On: one visible-icon/Liquid Glass refresh is performed when the app moves to background and returns (no periodic timer or background process keepalive). Off: icons are applied once when the tweak is enabled."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Toggle(model.L("Round Icons включён", "Round Icons enabled"), isOn: Binding(get: {
                        model.installed[id]?.enabled ?? false
                    }, set: { _ in
                        model.toggleTweak(id)
                    }))
                    .disabled(!model.prepared)
                    if !model.prepared {
                        Text(model.L("Сначала Prepare — включение твиков недоступно.",
                                     "Run Prepare first — enabling tweaks is unavailable."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    Text(model.L("Включение", "Enable"))
                }
            } else if id == Overd0seDefaults.showTouchesID {
                Section {
                    HStack(spacing: 14) {
                        TweakIconView(model: model, tweakID: id, iconURL: manifest?.icon, size: 64)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(manifest?.name ?? fallbackName).font(.title2.bold())
                            Text("v\(manifest?.version ?? fallbackVersion) · \(manifest?.author ?? "overd0se")")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section(model.L("Статус", "Status")) {
                    Label(model.showTouchesStatus, systemImage: model.installed[id]?.enabled == true ? "hand.tap.fill" : "hand.tap")
                        .foregroundStyle(model.installed[id]?.enabled == true ? .green : .secondary)
                    if !model.prepared {
                        Text(model.L("Prepare не выполнен — настройки сохранятся и применятся после Prepare.",
                                     "Prepare has not been run — settings are saved and will apply after Prepare."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section(model.L("Show Touches", "Show Touches")) {
                    Text(model.L("Белая точка в месте касания поверх всех приложений — как «Показывать нажатия» в Android. Поддерживается до 5 одновременных касаний; ввод не блокируется. Пока твик включён, overd0se удерживается в фоне, чтобы обновлять точки.",
                                 "A white dot at every touch point over all apps, like Android's \"Show taps\". Supports up to 5 simultaneous touches and does not block input. While enabled, overd0se stays alive in the background to update the dots."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Toggle(model.L("Show Touches включён", "Show Touches enabled"), isOn: Binding(get: {
                        model.installed[id]?.enabled ?? false
                    }, set: { _ in
                        model.toggleTweak(id)
                    }))
                    .disabled(!model.prepared)
                    if !model.prepared {
                        Text(model.L("Сначала Prepare — включение твиков недоступно.",
                                     "Run Prepare first — enabling tweaks is unavailable."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    Text(model.L("Включение", "Enable"))
                }
            } else if id == Overd0seDefaults.anitimeID || id == Overd0seDefaults.legacyAnitimeID {
                Section(model.L("Статус", "Status")) {
                    Label(model.anitimeStatus, systemImage: model.installed[id]?.enabled == true ? "clock.fill" : "clock")
                        .foregroundStyle(model.installed[id]?.enabled == true ? .green : .secondary)
                    if !model.prepared {
                        Text(model.L("Prepare не выполнен — настройки сохранятся и применятся после Prepare.",
                                     "Prepare has not been run — settings are saved and will apply after Prepare."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section(model.L("RebornTime", "RebornTime")) {
                    Picker(model.L("Стиль", "Style"), selection: styleBinding) {
                        Text("Animated").tag("animated")
                        Text("Static").tag("static")
                    }
                    .pickerStyle(.segmented)
                    Picker(model.L("Размер часов", "Clock size"), selection: sizeBinding) {
                        Text(model.L("Маленький", "Small")).tag("small")
                        Text(model.L("Компактный", "Compact")).tag("compact")
                        Text(model.L("Обычный", "Normal")).tag("normal")
                    }
                    .pickerStyle(.segmented)
                    Picker(model.L("Интервал", "Spacing"), selection: spacingBinding) {
                        Text(model.L("Очень плотный", "Very Tight")).tag("veryTight")
                        Text(model.L("Плотный", "Tight")).tag("tight")
                        Text(model.L("Обычный", "Normal")).tag("normal")
                        Text(model.L("Широкий", "Wide")).tag("wide")
                    }
                    Picker(model.L("Формат времени", "Time format"), selection: formatBinding) {
                        Text(model.L("Система", "System")).tag(0)
                        Text("12h").tag(1)
                        Text("24h").tag(2)
                    }
                    .pickerStyle(.segmented)
                    Toggle(model.L("Показывать секунды", "Show seconds"), isOn: secondsBinding)
                    Toggle(model.L("Скрыть дату", "Hide date"), isOn: hideDateBinding)
                }
                Section {
                    Toggle(model.L("RebornTime включён", "RebornTime enabled"), isOn: Binding(get: {
                        model.installed[id]?.enabled ?? false
                    }, set: { _ in
                        model.toggleTweak(id)
                    }))
                    .disabled(!model.prepared)
                    if !model.prepared {
                        Text(model.L("Сначала Prepare — включение твиков недоступно.",
                                     "Run Prepare first — enabling tweaks is unavailable."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    Text(model.L("Включение", "Enable"))
                }
            } else {
                Section(model.L("Твик", "Tweak")) {
                    Text(manifest?.name ?? fallbackName).font(.headline)
                    Text("v\(manifest?.version ?? fallbackVersion)").font(.caption).foregroundStyle(.secondary)
                    Text(manifest?.description ?? "").font(.footnote)
                }
            }
            Section {
                Button(role: .destructive) {
                    model.removeTweak(id)
                } label: {
                    Label(model.L("Удалить твик", "Remove tweak"), systemImage: "trash")
                }
            }
            if let m = manifest {
                Section(model.L("Пакет", "Package")) {
                    Text(m.package).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    if let sha = m.sha256 {
                        Text("SHA256: \(sha)").font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle(manifest?.name ?? fallbackName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct Overd0seView: View {
    var body: some View {
        Overd0seRootView()
    }
}

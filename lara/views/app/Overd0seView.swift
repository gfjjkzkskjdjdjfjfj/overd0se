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
                UnsupportedDeviceView()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
            model.terminateNow()
        }
    }
}

struct UnsupportedDeviceView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.red)
                Text("overd0se")
                    .font(.largeTitle.bold())
                Text("Неподдерживаемое устройство")
                    .font(.title3.bold())
                Text("overd0se работает только на iPhone 15,x (iPhone15,2 / 15,3 / 15,4 / 15,5) со сборкой iOS 24B119.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                VStack(spacing: 6) {
                    Text("Текущее устройство: \(Overd0seDevice.machine)")
                    Text("Текущая сборка: \(Overd0seDevice.build)")
                }
                .font(.system(.footnote, design: .monospaced))
                .padding()
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                Text("KRW и RemoteCall не запускались.")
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
                .tabItem { Label("Tweaks", systemImage: "square.grid.2x2.fill") }
                .tag(0)
            installedTab
                .tabItem { Label("Installed", systemImage: "checkmark.seal.fill") }
                .tag(1)
            sourcesTab
                .tabItem { Label("Sources", systemImage: "globe") }
                .tag(2)
            logTab
                .tabItem { Label("Log", systemImage: "terminal.fill") }
                .tag(3)
        }
        .onAppear {
            model.prepareIfNeeded()
            if model.catalog.isEmpty { model.refreshRepos() }
        }
    }

    private var logText: String {
        let lines = logger.logs.suffix(200)
        return lines.isEmpty ? "(лог пуст)" : lines.joined(separator: "\n")
    }

    // MARK: - Prepare card

    private var prepareSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "iphone.gen3")
                    .font(.title2)
                    .foregroundStyle(Overd0seDevice.isSupported ? .green : .red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Overd0seDevice.machine) / \(Overd0seDevice.build)")
                        .font(.system(.headline, design: .monospaced))
                    Text(Overd0seDevice.isSupported ? "Поддерживается: iPhone 15,x + 24B119" : "Не поддерживается")
                        .font(.caption)
                        .foregroundStyle(Overd0seDevice.isSupported ? .green : .red)
                }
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
                    Label("Stop & Unprepare", systemImage: "xmark.shield")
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
                        Text(model.preparing ? "Preparing..." : "Prepare")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.preparing || !Overd0seDevice.isSupported)
            }
            if !model.prepareStatus.isEmpty {
                Text(model.prepareStatus)
                    .font(.footnote)
                    .foregroundStyle(model.prepareError != nil ? .red : .secondary)
            }
            if let err = model.prepareError, !err.isEmpty {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        } header: {
            Text("Device / Prepare")
        } footer: {
            Text("Prepare объединяет Init KRW + Init RemoteCall on SpringBoard. Пока активен хотя бы один твик, silent audio keepalive держит приложение в фоне. Перед закрытием приложения нажми Stop & Unprepare — иначе возможен kernel panic.")
        }
    }

    // MARK: - Tweaks tab

    private var tweaksTab: some View {
        NavigationStack {
            List {
                prepareSection
                Section {
                    if model.repoBusy && model.catalog.isEmpty {
                        HStack { ProgressView(); Text("Загрузка каталога...") }
                    }
                    if model.catalog.isEmpty {
                        if !model.catalogStatus.isEmpty {
                            Text(model.catalogStatus).font(.footnote).foregroundStyle(.secondary)
                        } else {
                            Text("Каталог пуст. Добавь источник во вкладке Sources или обнови.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(model.catalog) { tweak in
                        CatalogRow(model: model, tweak: tweak)
                    }
                    if !model.catalogStatus.isEmpty && !model.catalog.isEmpty {
                        Text(model.catalogStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Каталог")
                } footer: {
                    Text("Каталог: \(Overd0seDefaults.defaultRepoURL)")
                        .font(.caption2)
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
                        Text("Нет установленных твиков").font(.headline)
                        Text("Установи AniTime из вкладки Tweaks после Prepare.").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
                } else {
                    if !model.prepared {
                        Text("Сначала Prepare — включение/выключение твиков недоступно. Все твики по умолчанию выключены.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    ForEach(model.installed.values.sorted { $0.installedAt > $1.installedAt }, id: \.id) { rec in
                        InstalledRow(model: model, record: rec)
                    }
                }
            }
            .navigationTitle("Installed")
        }
    }

    // MARK: - Sources tab

    private var sourcesTab: some View {
        NavigationStack {
            List {
                Section("Источники") {
                    ForEach(model.sources, id: \.self) { source in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            if source == model.sources.first {
                                Text("по умолчанию").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                model.removeSource(source)
                            } label: {
                                Label("Удалить", systemImage: "trash")
                            }
                        }
                    }
                }
                Section("Добавить источник") {
                    TextField("https://.../repo.json", text: $newSourceText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Button("Добавить источник") {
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
                            Text(model.repoBusy ? "Обновление..." : "Обновить каталог")
                        }
                    }
                    .disabled(model.repoBusy)
                    if !model.catalogStatus.isEmpty {
                        Text(model.catalogStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Sources")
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
            .navigationTitle("Log")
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
        return UIImage(contentsOfFile: path)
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
        ZStack {
            Color.purple.opacity(0.15)
            Image(systemName: "clock.fill")
                .font(.system(size: size * 0.45))
                .foregroundStyle(.purple)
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
                Label("Установлен", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .foregroundStyle(.green)
                    .accessibilityLabel("Установлен")
            } else if model.busyTweakID == tweak.id {
                ProgressView()
            } else {
                Button("Установить") {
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
                        Text("v\(record.version) · \(record.enabled ? "включён" : "выключен")")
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
                    .foregroundStyle(record.enabled ? .green : (model.prepared ? .secondary : .secondary.opacity(0.35)))
            }
            .buttonStyle(.borderless)
            .disabled(!model.prepared)
            .accessibilityLabel(record.enabled ? "Выключить" : "Включить")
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
                Section("Описание") {
                    Text(tweak.description)
                }
                Section {
                    if !model.prepared {
                        Label("Сначала Prepare — установка недоступна", systemImage: "lock.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if model.busyTweakID == tweak.id {
                        HStack { ProgressView(); Text("Скачивание и установка...") }
                    } else {
                        Button {
                            model.install(tweak)
                        } label: {
                            Label("Установить", systemImage: "arrow.down.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!model.prepared || model.busyTweakID != nil)
                    }
                    if let size = tweak.size {
                        Text(String(format: "Размер: %.2f МБ", Double(size) / 1024.0 / 1024.0))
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
            if id == Overd0seDefaults.anitimeID {
                Section("Статус") {
                    Label(model.anitimeStatus, systemImage: model.installed[id]?.enabled == true ? "clock.fill" : "clock")
                        .foregroundStyle(model.installed[id]?.enabled == true ? .green : .secondary)
                    if !model.prepared {
                        Text("Prepare не выполнен — настройки сохранятся и применятся после Prepare.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("AniTime") {
                    Picker("Стиль", selection: styleBinding) {
                        Text("Animated").tag("animated")
                        Text("Static").tag("static")
                    }
                    .pickerStyle(.segmented)
                    Picker("Размер часов", selection: sizeBinding) {
                        Text("Small").tag("small")
                        Text("Compact").tag("compact")
                        Text("Normal").tag("normal")
                    }
                    .pickerStyle(.segmented)
                    Picker("Spacing", selection: spacingBinding) {
                        Text("Very Tight").tag("veryTight")
                        Text("Tight").tag("tight")
                        Text("Normal").tag("normal")
                        Text("Wide").tag("wide")
                    }
                    Picker("Формат времени", selection: formatBinding) {
                        Text("Система").tag(0)
                        Text("12h").tag(1)
                        Text("24h").tag(2)
                    }
                    .pickerStyle(.segmented)
                    Toggle("Show seconds", isOn: secondsBinding)
                    Toggle("Hide date", isOn: hideDateBinding)
                }
                Section {
                    Toggle("AniTime включён", isOn: Binding(get: {
                        model.installed[id]?.enabled ?? false
                    }, set: { _ in
                        model.toggleTweak(id)
                    }))
                    .disabled(!model.prepared)
                    if !model.prepared {
                        Text("Сначала Prepare — включение твиков недоступно.")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Включение")
                }
            } else {
                Section("Твик") {
                    Text(manifest?.name ?? fallbackName).font(.headline)
                    Text("v\(manifest?.version ?? fallbackVersion)").font(.caption).foregroundStyle(.secondary)
                    Text(manifest?.description ?? "").font(.footnote)
                }
            }
            Section {
                Button(role: .destructive) {
                    model.removeTweak(id)
                } label: {
                    Label("Удалить твик", systemImage: "trash")
                }
            }
            if let m = manifest {
                Section("Пакет") {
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

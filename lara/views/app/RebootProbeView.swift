import SwiftUI
import Darwin
import Foundation
import Combine

final class RebootProbeModel: ObservableObject {
    let mgr = laramgr.shared
    @Published var prepared = false
    @Published var rcBusy = false
    @Published var rcReady = false
    @Published var rcStatus = "Not run"
    @Published var busyTitle = ""
    @Published var lastAttempt: String? = nil
    @Published var alertTitle: String?
    @Published var alertMessage: String?
    private var preparedOnce = false
    private var rebootInFlight = false

    private static func sysctlString(_ name: String) -> String {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "?" }
        return String(cString: bytes)
    }

    private static var markerURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("reboot_attempt.txt")
    }

    var targetLine: String {
        "\(Self.sysctlString("hw.machine")) / \(Self.sysctlString("kern.osversion"))"
    }

    private func loadLastAttempt() {
        lastAttempt = try? String(contentsOf: Self.markerURL, encoding: .utf8)
    }

    private func writeMarker(_ text: String) {
        try? text.write(to: Self.markerURL, atomically: true, encoding: .utf8)
        lastAttempt = text
    }

    private func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
    }

    func prepareIfNeeded() {
        loadLastAttempt()
        guard !preparedOnce else { return }
        preparedOnce = true
        let machine = Self.sysctlString("hw.machine")
        let build = Self.sysctlString("kern.osversion")
        print("[probe] === Reboot Probe v4 (launchd RemoteCall -> reboot) ===")
        print("[probe] target machine=\(machine) build=\(build)")
        _ = RemoteProfileUpdater.shared.ensureProfileForStartup()
        offsets_init()
        init_offsets()
        mgr.hasOffsets = true
        prepared = lara_profile_ready()
        print("[probe] profile ready=\(prepared ? 1 : 0)")
    }

    func initKRW() {
        guard !mgr.dsrunning, !mgr.dsready else { return }
        guard prepared else {
            mgr.logmsg("[probe] profile not ready")
            return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        mgr.logmsg("=== Reboot Probe v4: Init KRW ===")
        mgr.run { success in
            UIApplication.shared.isIdleTimerDisabled = false
            print("[probe] krw init success=\(success ? 1 : 0) dsready=\(self.mgr.dsready ? 1 : 0)")
        }
    }

    func prepareLaunchdRemoteCall() {
        guard mgr.dsready, !rcBusy, !mgr.rcready, !mgr.rcrunning else { return }
        rcBusy = true
        rcReady = false
        rcStatus = "Initializing RemoteCall on launchd..."
        mgr.logmsg("=== launchd RemoteCall prepare (getpid check, session kept alive) ===")
        mgr.rcinit(process: "launchd", migbypass: false) { ok in
            if !ok {
                self.rcBusy = false
                self.rcReady = false
                var err = "unknown"
                if let e = self.mgr.rcLastError, !e.isEmpty { err = e }
                else if let e = RemoteCall.lastInitError(), !e.isEmpty { err = e }
                self.rcStatus = "RemoteCall init failed: \(err)"
                print("[probe] RemoteCall launchd init failed: \(err)")
                self.mgr.logmsg("[probe] RemoteCall launchd init failed: \(err)")
                return
            }
            self.rcStatus = "RemoteCall ready; calling getpid()..."
            DispatchQueue.global(qos: .userInitiated).async {
                let ret = self.mgr.rccall(name: "getpid", timeout: 5000)
                DispatchQueue.main.async {
                    let match = (ret == 1)
                    let before = "launchd".withCString { proc_find_by_name($0) }
                    print("[probe] launchd getpid ret=\(ret) expected=1 match=\(match ? 1 : 0) launchdProc=\(String(format: "0x%llx", before))")
                    self.mgr.logmsg(String(format: "[probe] launchd RemoteCall getpid() = %llu (expected 1) -> %@", ret, match ? "PASS" : "MISMATCH"))
                    if match {
                        self.rcBusy = false
                        self.rcReady = true
                        self.rcStatus = "RemoteCall ready on launchd: getpid() = 1 PASS. Reboot button enabled."
                        self.mgr.logmsg("[probe] launchd RemoteCall ready (session kept alive for reboot test)")
                    } else {
                        self.rcStatus = "launchd getpid() = \(ret), expected 1 — MISMATCH; destroying"
                        self.mgr.logmsg("[probe] launchd getpid mismatch; destroying RemoteCall")
                        self.mgr.rcdestroy {
                            self.rcBusy = false
                            self.rcReady = false
                            self.rcStatus = "RemoteCall destroyed after getpid mismatch"
                        }
                    }
                }
            }
        }
    }

    func performReboot() {
        guard mgr.dsready, mgr.rcready, rcReady, !rcBusy else { return }
        guard dlsym(UnsafeMutableRawPointer(bitPattern: -2), "reboot") != nil else {
            presentAlert(title: "Ошибка", message: "Символ reboot не найден в libsystem — перезагрузка не запускалась.")
            return
        }
        rebootInFlight = true
        rcBusy = true
        busyTitle = "Отправка reboot(0) в launchd…"
        rcStatus = "Отправка reboot(0) в launchd через RemoteCall…"
        let stamp = ISO8601DateFormatter().string(from: Date())
        let marker = "REBOOT ATTEMPT \(stamp): calling launchd reboot(0) via RemoteCall\n"
        writeMarker(marker)
        mgr.logmsg("=== Reboot Probe: calling reboot(0) in launchd via RemoteCall ===")
        UIApplication.shared.isIdleTimerDisabled = true
        DispatchQueue.global(qos: .userInitiated).async {
            let ret = self.mgr.rccall(name: "reboot", args: [0], timeout: 10000)
            let retText = String(ret, radix: 16)
            let line = "reboot(0) returned 0x\(retText) — device did not reboot\n"
            DispatchQueue.main.async {
                self.rebootInFlight = false
                self.rcBusy = false
                self.busyTitle = ""
                UIApplication.shared.isIdleTimerDisabled = false
                self.writeMarker(marker + line)
                self.mgr.logmsg("[probe] \(line)")
                self.rcStatus = "reboot(0) returned 0x\(retText) — перезагрузка не произошла"
                self.presentAlert(
                    title: "Перезагрузка не произошла",
                    message: "Вызов reboot(0) вернулся со значением 0x\(retText). Устройство не перезагрузилось. Пришли лог."
                )
            }
        }
    }

    func cleanupAll() {
        guard !rebootInFlight else { return }
        guard mgr.dsready || mgr.rcready || mgr.dsrunning || mgr.rcrunning else { return }
        rcBusy = false
        rcReady = false
        mgr.teardownForLifecycle(reason: "manual", reinitAfter: false)
        rcStatus = "Destroyed / cleaned up"
    }
}

struct RebootProbeView: View {
    @StateObject private var model = RebootProbeModel()
    @ObservedObject private var logger = globallogger
    @Environment(\.scenePhase) private var scenePhase
    @State private var showRebootConfirm = false

    private var logText: String {
        let lines = logger.logs.suffix(400)
        return lines.isEmpty ? "(лог пуст)" : lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Target") {
                    Text(model.targetLine)
                        .font(.system(.body, design: .monospaced))
                    Text("Profile: \(model.prepared ? "ready" : "not ready")")
                        .font(.footnote)
                        .foregroundColor(model.prepared ? .green : .orange)
                    if let last = model.lastAttempt, !last.isEmpty {
                        Text("Last attempt:\n\(last)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                    }
                }

                Section("1. Kernel R/W") {
                    Button("Init KRW") {
                        model.initKRW()
                    }
                    .disabled(model.mgr.dsrunning || model.mgr.dsready)
                    if model.mgr.dsrunning {
                        HStack {
                            ProgressView()
                            Text(model.mgr.dsstatus.isEmpty ? "Running..." : model.mgr.dsstatus)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                    if model.mgr.dsready {
                        Text(String(format: "KRW ready. base=0x%llx slide=0x%llx", model.mgr.kernbase, model.mgr.kernslide))
                            .font(.caption)
                            .foregroundColor(.green)
                    } else if model.mgr.dsfailed {
                        Text(model.mgr.dsstatus.isEmpty ? "KRW failed" : model.mgr.dsstatus)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                }

                Section {
                    Button("Init RemoteCall on launchd (getpid check)") {
                        model.prepareLaunchdRemoteCall()
                    }
                    .disabled(!model.mgr.dsready || model.rcBusy || model.mgr.rcready || model.mgr.rcrunning)
                    if model.rcBusy || model.mgr.rcrunning {
                        HStack {
                            ProgressView()
                            Text(model.busyTitle.isEmpty ? "Working..." : model.busyTitle)
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                    }
                    Text(model.rcStatus)
                        .font(.footnote)
                        .foregroundColor(model.rcReady ? .green : .secondary)
                        .textSelection(.enabled)
                    Button("Destroy / Cleanup", role: .destructive) {
                        model.cleanupAll()
                    }
                    .disabled(!(model.mgr.dsready || model.mgr.rcready || model.mgr.dsrunning || model.mgr.rcrunning) || model.rcBusy)
                } header: {
                    Text("2. launchd RemoteCall")
                } footer: {
                    Text("Инициализирует RemoteCall на launchd, проверяет getpid() = 1 и оставляет сессию активной. Это read-only шаг; reboot ещё не выполняется.")
                }

                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Внимание: настоящая перезагрузка", systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundColor(.orange)
                        Text("После подтверждения приложение вызовет reboot(0) внутри launchd через RemoteCall. Устройство немедленно перезагрузится. Это не Respring. Убедись, что заряд достаточен, нет важной записи/звонка/обновления, и ты помнишь пароль.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Button(role: .destructive) {
                        showRebootConfirm = true
                    } label: {
                        Label("Перезагрузить устройство", systemImage: "power")
                    }
                    .disabled(!model.rcReady || model.rcBusy || model.mgr.rcrunning)
                    .alert("Перезагрузить iPhone?", isPresented: $showRebootConfirm) {
                        Button("Отмена", role: .cancel) {}
                        Button("Перезагрузить", role: .destructive) {
                            model.performReboot()
                        }
                    } message: {
                        Text("Устройство немедленно перезагрузится через launchd RemoteCall (reboot(0)). Это не Respring. Продолжить?")
                    }
                } header: {
                    Text("3. Actual Reboot")
                } footer: {
                    Text("После перезагрузки открой Reboot Probe снова: в Documents/reboot_attempt.txt и Documents/lara.log сохранится отметка о попытке.")
                }

                Section("Log (Documents/lara.log)") {
                    ScrollView {
                        Text(logText)
                            .font(.system(size: 11, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 260)
                }
            }
            .navigationTitle("Reboot Probe")
            .navigationBarTitleDisplayMode(.inline)
            .overlay {
                if model.rcBusy && !model.busyTitle.isEmpty {
                    ProgressView(model.busyTitle)
                        .padding()
                        .background(.ultraThinMaterial)
                        .cornerRadius(12)
                }
            }
            .alert(model.alertTitle ?? "Reboot Probe", isPresented: Binding(
                get: { model.alertMessage != nil },
                set: {
                    if !$0 {
                        model.alertMessage = nil
                        model.alertTitle = nil
                    }
                }
            )) {
                Button("OK", role: .cancel) {
                    model.alertMessage = nil
                    model.alertTitle = nil
                }
            } message: {
                Text(model.alertMessage ?? "")
            }
            .onAppear {
                model.prepareIfNeeded()
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active && (model.mgr.dsready || model.mgr.rcready || model.mgr.dsrunning || model.mgr.rcrunning) {
                    model.cleanupAll()
                }
            }
        }
    }
}

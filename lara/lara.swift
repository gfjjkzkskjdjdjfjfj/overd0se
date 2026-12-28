import SwiftUI
import Darwin

var weonadebugbuild_pjbweouttahereexclamationmark: Bool = false
var gAutorunMode: Bool = false

@main
struct Overd0seApp: App {
    init() {
        globallogger.capture()
    }

    var body: some Scene {
        WindowGroup {
            Overd0seView()
        }
    }
}

extension String: @retroactive Error {}

import Foundation
import CryptoKit
import Darwin

enum Overd0seDefaults {
    static let anitimeID = "com.overd0se.anitime"
    static let legacyAnitimeID = "com.overd0se.reborntime"
    static let roundIconsID = "com.overd0se.roundicons"
    static let ipadDockID = "com.overd0se.ipaddock"
    static let showTouchesID = "com.overd0se.showtouches"
    static let defaultRepoURL = "https://raw.githubusercontent.com/gfjjkzkskjdjdjfjfj/overd0se-repo/main/repo.json"
}

struct Overd0seDevice {
    static func sysctlString(_ name: String) -> String {
        var size: size_t = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "?" }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "?" }
        return String(cString: bytes)
    }

    static var machine: String { sysctlString("hw.machine") }
    static var build: String { sysctlString("kern.osversion") }
    static var isSupported: Bool {
        machine.hasPrefix("iPhone15,") && build == "24B119"
    }
}

struct TweakManifest: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var version: String
    var description: String
    var author: String?
    var package: String
    var sha256: String?
    var size: Int?
    var icon: String?

    func resolvingPackage(against baseURL: URL) -> TweakManifest {
        var copy = self
        if let absolute = URL(string: package, relativeTo: baseURL)?.absoluteURL {
            copy.package = absolute.absoluteString
        }
        if let icon, !icon.hasPrefix("http") {
            if let absolute = URL(string: icon, relativeTo: baseURL)?.absoluteURL {
                copy.icon = absolute.absoluteString
            }
        }
        return copy
    }
}

struct RepoManifest: Codable {
    var name: String
    var version: Int?
    var tweaks: [TweakManifest]
}

struct AniTimeSettings: Codable, Equatable {
    var style: String = "animated"
    var clockSize: String = "normal"
    var spacing: String = "tight"
    var timeFormat: Int = 0
    var showSeconds: Bool = false
    var hideDate: Bool = false
}

struct RoundIconsSettings: Codable, Equatable {
    var backgroundMode: Bool = true
}

struct InstalledRecord: Codable {
    var id: String
    var name: String
    var version: String
    var enabled: Bool
    var installedAt: Date
}

struct Overd0seState: Codable {
    var sources: [String] = [Overd0seDefaults.defaultRepoURL]
    var installed: [String: InstalledRecord] = [:]
    var anitime: AniTimeSettings = AniTimeSettings()
    var roundIcons: RoundIconsSettings? = nil
    var language: String? = nil
}

final class Overd0seStore {
    static let shared = Overd0seStore()

    private let fm = FileManager.default

    var baseDirectory: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("overd0se", isDirectory: true)
    }
    var packagesDirectory: URL {
        baseDirectory.appendingPathComponent("packages", isDirectory: true)
    }
    var stateURL: URL {
        baseDirectory.appendingPathComponent("state.json")
    }
    var catalogCacheURL: URL {
        baseDirectory.appendingPathComponent("catalog_cache.json")
    }

    func packageDirectory(for id: String) -> URL {
        packagesDirectory.appendingPathComponent(id, isDirectory: true)
    }

    init() {
        try? fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: packagesDirectory, withIntermediateDirectories: true)
    }

    func loadState() -> Overd0seState {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(Overd0seState.self, from: data) else {
            return Overd0seState()
        }
        return state
    }

    func saveState(_ state: Overd0seState) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    func loadCatalogCache() -> [TweakManifest] {
        guard let data = try? Data(contentsOf: catalogCacheURL) else { return [] }
        let dec = JSONDecoder()
        if let repo = try? dec.decode(RepoManifest.self, from: data) {
            return repo.tweaks
        }
        if let list = try? dec.decode([TweakManifest].self, from: data) {
            return list
        }
        return []
    }

    func saveCatalogCache(_ tweaks: [TweakManifest], source: String) {
        let repo = RepoManifest(name: source, version: 1, tweaks: tweaks)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(repo) {
            try? data.write(to: catalogCacheURL, options: .atomic)
        }
    }

    func fetchRepo(urlString: String, completion: @escaping (Result<(RepoManifest, URL), Error>) -> Void) {
        guard let url = URL(string: urlString) else {
            completion(.failure(NSError(domain: "overd0se", code: 1, userInfo: [NSLocalizedDescriptionKey: "Bad repo URL"])))
            return
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let data else {
                DispatchQueue.main.async { completion(.failure(NSError(domain: "overd0se", code: 2, userInfo: [NSLocalizedDescriptionKey: "Empty repo response"]))) }
                return
            }
            do {
                let repo = try JSONDecoder().decode(RepoManifest.self, from: data)
                let base = url.deletingLastPathComponent()
                let resolved = repo.tweaks.map { $0.resolvingPackage(against: base) }
                var fixed = repo
                fixed.tweaks = resolved
                DispatchQueue.main.async { completion(.success((fixed, url))) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }.resume()
    }

    func downloadAndInstall(tweak: TweakManifest, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let url = URL(string: tweak.package) else {
            completion(.failure(NSError(domain: "overd0se", code: 3, userInfo: [NSLocalizedDescriptionKey: "Bad package URL"])))
            return
        }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }
            guard let data, !data.isEmpty else {
                DispatchQueue.main.async { completion(.failure(NSError(domain: "overd0se", code: 4, userInfo: [NSLocalizedDescriptionKey: "Empty package"]))) }
                return
            }
            if let expected = tweak.sha256?.lowercased(), !expected.isEmpty {
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                if digest != expected {
                    DispatchQueue.main.async {
                        completion(.failure(NSError(domain: "overd0se", code: 5, userInfo: [NSLocalizedDescriptionKey: "SHA256 mismatch: got \(digest)"])))
                    }
                    return
                }
            }
            do {
                let dest = self.packageDirectory(for: tweak.id)
                if self.fm.fileExists(atPath: dest.path) {
                    try self.fm.removeItem(at: dest)
                }
                try self.fm.createDirectory(at: dest, withIntermediateDirectories: true)
                let archive = try ZipArchive(data: data)
                for entry in archive.entries {
                    let normalized = entry.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if normalized.isEmpty || normalized.contains("..") { continue }
                    let out = dest.appendingPathComponent(normalized)
                    if entry.isDirectory {
                        try self.fm.createDirectory(at: out, withIntermediateDirectories: true)
                    } else {
                        try self.fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let extracted = try archive.extract(entry)
                        try extracted.write(to: out, options: .atomic)
                    }
                }
                // RebornTime needs its animated/static glyph pack; other built-in modules may only carry icon/assets.
                if tweak.id == Overd0seDefaults.anitimeID || tweak.id == Overd0seDefaults.legacyAnitimeID {
                    let hasAnimated = self.fm.fileExists(atPath: dest.appendingPathComponent("animated/colon.gif").path)
                    let hasStatic = self.fm.fileExists(atPath: dest.appendingPathComponent("static/colon.gif").path)
                    guard hasAnimated || hasStatic else {
                        throw NSError(domain: "overd0se", code: 6, userInfo: [NSLocalizedDescriptionKey: "Package has no animated/static glyphs"])
                    }
                }
                if !self.fm.fileExists(atPath: dest.appendingPathComponent("icon.png").path) {
                    laramgr.shared.logmsg("[overd0se] package \(tweak.id): icon.png missing, using placeholder icon")
                }
                DispatchQueue.main.async { completion(.success(dest)) }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }.resume()
    }
}

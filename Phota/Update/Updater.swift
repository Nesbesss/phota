import AppKit
import CryptoKit
import Security

/// Looks once a day whether there's a newer Phota on GitHub, and puts that in the place of this one when you say yes.
/// It only takes one that was signed with the same key, so nobody else can slip in a frog of their own.
final class Updater {
    struct Release: Equatable, Sendable { var version: String, words: String, zip: URL, size: Int, digest: String }
    enum State: Equatable { case none, looking, ready(Release), fetching(Release, Double), unpacking, swapped, failed(String) }
    enum Trouble: Error { case offline, odd(String), readOnly, wrongKey
        var words: String {
            switch self {
            case .offline: "i can't reach github right now"
            case .odd(let what): what
            case .readOnly: "i can't change myself in this folder. put me in applications first"
            case .wrongKey: "that one isn't signed by the one who makes me, so i left it alone"
            }
        }
    }

    private(set) var state = State.none { didSet { if state != oldValue { onChange() } } }
    var onChange: () -> Void = {}
    private var timer: Timer?, task: Task<Void, Never>?, later: String?

    /// The key every Phota from GitHub is signed with.
    nonisolated static let key = "EC8AF804BE9C77E4925EABC3A6F6AD2745F31F32"
    static let name = "app.phota.mac"
    nonisolated static var isKeySet: Bool { key.count == 40 }

    static var version: String {
        #if DEBUG
        if let v = UserDefaults.standard.string(forKey: "version") { return v }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// One you built yourself stays the way you built it.
    static let isFromGitHub: Bool = {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "releases") != nil { return true }
        #endif
        return isKeySet && isMine(Bundle.main.bundleURL)
    }()

    /// Whether it looks by itself. You can switch that off in the settings.
    static var isCurious: Bool {
        get { Kept.store.object(forKey: "updates") as? Bool ?? true }
        set { Kept.store.set(newValue, forKey: "updates") }
    }

    // MARK: Looking

    private static var list: URL {
        #if DEBUG
        if let other = UserDefaults.standard.string(forKey: "releases").flatMap(URL.init) { return other }
        #endif
        return URL(string: "https://api.github.com/repos/Nesbesss/phota/releases/latest")!
    }

    func start() {
        guard Updater.isFromGitHub, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.lookIfDue() } }
        lookIfDue()
    }

    private func lookIfDue() {
        guard Updater.isCurious, state == .none, (Kept.store.object(forKey: "updates.looked") as? Date).map({ $0.timeIntervalSinceNow < -20 * 3600 }) ?? true else { return }
        look()
    }

    /// `done` hears what came out of it: a newer one, nothing new, or what went wrong.
    func look(then done: @escaping (Result<Release?, Trouble>) -> Void = { _ in }) {
        if case .ready(let r) = state { return done(.success(r)) }
        guard task == nil else { return }
        state = .looking
        task = Task {
            defer { task = nil }
            do {
                let r = try await Updater.latest()
                Kept.store.set(Date.now, forKey: "updates.looked")
                guard Updater.isNewer(r.version, than: Updater.version) else { state = .none; return done(.success(nil)) }
                state = .ready(r)
                done(.success(r))
            } catch { state = .none; done(.failure(error as? Trouble ?? .offline)) }
        }
    }

    /// Not now. It asks again when there's another one, or when you ask for it.
    func wait() { if case .ready(let r) = state { later = r.version; Kept.store.set(r.version, forKey: "updates.later"); onChange() } }
    /// Something to tell you about.
    var news: Release? { if case .ready(let r) = state, (later ?? Kept.store.string(forKey: "updates.later")) != r.version { r } else { nil } }

    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let x = parts(a), y = parts(b)
        for n in 0..<max(x.count, y.count) { let p = n < x.count ? x[n] : 0, q = n < y.count ? y[n] : 0; if p != q { return p > q } }
        return false
    }

    private nonisolated static func session(_ guide: Guide? = nil) -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 20; c.httpCookieStorage = nil; c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": "Phota", "Accept": "application/vnd.github+json"]
        return URLSession(configuration: c, delegate: guide, delegateQueue: nil)
    }

    private nonisolated static func isFromHere(_ u: URL?) -> Bool {
        guard let u, let host = u.host()?.lowercased() else { return false }
        #if DEBUG
        if host == "127.0.0.1" { return true }
        #endif
        return u.scheme == "https" && (host == "github.com" || host.hasSuffix(".github.com") || host.hasSuffix(".githubusercontent.com"))
    }

    @concurrent private static func latest() async throws -> Release {
        let data: Data, answer: URLResponse
        do { (data, answer) = try await session().data(from: list) } catch { throw Trouble.offline }
        guard (answer as? HTTPURLResponse)?.statusCode == 200, data.count < 2_000_000, let j = try? JSONDecoder().decode(JSON.self, from: data) else { throw Trouble.offline }
        let tag = j["tag_name"].text ?? "", version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard !version.isEmpty, version.count < 20, version.allSatisfy({ $0.isNumber || $0 == "." }),
              let asset = j["assets"].list.first(where: { $0["name"].text == "Phota.zip" }), let zip = asset["browser_download_url"].text.flatMap(URL.init), isFromHere(zip)
        else { throw Trouble.odd("there's something odd about the last version, so i left it alone") }
        return Release(version: version, words: String((j["body"].text ?? "").prefix(4000)), zip: zip, size: Int(asset["size"].number ?? 0), digest: asset["digest"].text ?? "")
    }

    // MARK: Swapping

    /// Yes! Gets the new one, checks it, and puts it here. `done` is called when it's time to start again.
    func swap(then done: @escaping () -> Void) {
        guard case .ready(let r) = state else { return }
        state = .fetching(r, 0)
        let here = Bundle.main.bundleURL.resolvingSymlinksInPath()
        task = Task {
            defer { task = nil }
            do {
                // Opened straight from the downloads, macOS runs a copy that nobody can change.
                guard !here.path.contains("/AppTranslocation/"), here.pathExtension == "app", FileManager.default.isWritableFile(atPath: here.deletingLastPathComponent().path) else { throw Trouble.readOnly }
                try await Updater.renew(here, with: r) { part in Task { @MainActor in if case .fetching = self.state { self.state = part < 1 ? .fetching(r, part) : .unpacking } } }
                Kept.store.set(r.words, forKey: "updates.words")
                state = .swapped
                done()
            } catch {
                state = .failed((error as? Trouble)?.words ?? "something went wrong, so i'm still the old me")
            }
        }
    }

    /// After something went wrong it can try again.
    func recover() { if case .failed = state { state = .none } }

    @concurrent private static func renew(_ here: URL, with r: Release, tell: @escaping @Sendable (Double) -> Void) async throws {
        let files = FileManager.default
        // On the same disk, so the swap itself takes no time at all.
        let room = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: here, create: true)
        defer { try? files.removeItem(at: room) }
        let zip = room.appending(path: "Phota.zip"), box = room.appending(path: "new", directoryHint: .isDirectory)
        try await fetch(r, to: zip, tell: tell)
        tell(1)

        try files.createDirectory(at: box, withIntermediateDirectories: true)
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, box.path]) else { throw Trouble.odd("the new me didn't come out of its box") }
        let new = box.appending(path: "Phota.app", directoryHint: .isDirectory)
        guard let info = NSDictionary(contentsOf: new.appending(path: "Contents/Info.plist")), info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, info["CFBundleShortVersionString"] as? String == r.version else { throw Trouble.odd("that isn't the version i was looking for") }
        guard isMine(new) else { throw Trouble.wrongKey }
        if let least = info["LSMinimumSystemVersion"] as? String {
            let v = ProcessInfo.processInfo.operatingSystemVersion
            if isNewer(least, than: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)") { throw Trouble.odd("the new me needs macos \(least)") }
        }

        // Out with the old, in with the new. If the second half fails, the old one goes back.
        let old = room.appending(path: "old.app", directoryHint: .isDirectory)
        do { try files.moveItem(at: here, to: old) } catch { throw Trouble.readOnly }
        do { try files.moveItem(at: new, to: here) } catch { try? files.moveItem(at: old, to: here); throw Trouble.odd("i couldn't move in, so i'm still the old me") }
    }

    private final class Guide: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let to: URL, size: Int, tell: @Sendable (Double) -> Void
        var done: CheckedContinuation<Void, any Error>?, trouble: (any Error)?
        init(to: URL, size: Int, tell: @escaping @Sendable (Double) -> Void) { self.to = to; self.size = size; self.tell = tell }
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(isFromHere(request.url) ? request : nil) }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite: Int64) {
            // Never more than it said it would be.
            if size > 0, n > size { downloadTask.cancel() } else if size > 0 { tell(min(0.99, Double(n) / Double(size))) }
        }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo at: URL) {
            guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { trouble = Trouble.offline; return }
            do { try FileManager.default.moveItem(at: at, to: to) } catch { trouble = error }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            if error != nil || trouble != nil { done?.resume(throwing: Trouble.offline) } else { done?.resume() }
            done = nil
        }
    }

    private nonisolated static func fetch(_ r: Release, to file: URL, tell: @escaping @Sendable (Double) -> Void) async throws {
        let guide = Guide(to: file, size: r.size, tell: tell), session = session(guide)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { c in guide.done = c; session.downloadTask(with: r.zip).resume() }
        // GitHub says what the file should look like.
        guard r.digest.hasPrefix("sha256:") else { return }
        guard let handle = try? FileHandle(forReadingFrom: file) else { throw Trouble.offline }
        var sum = SHA256()
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty { sum.update(data: part) }
        guard sum.finalize().map({ String(format: "%02x", $0) }).joined() == r.digest.dropFirst(7).lowercased() else { throw Trouble.odd("the download got damaged on the way. try again?") }
    }

    /// Signed with the key of the one who makes Phota, and nothing in it was changed since.
    nonisolated static func isMine(_ app: URL) -> Bool {
        var key = key, name = "app.phota.mac"
        #if DEBUG
        if let other = UserDefaults.standard.string(forKey: "release-key") { key = other }
        if let other = Bundle.main.bundleIdentifier { name = other }
        #endif
        var code: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("identifier \"\(name)\" and certificate leaf = H\"\(key)\"" as CFString, [], &rule) == errSecSuccess, let rule else { return false }
        return SecStaticCodeCheckValidityWithErrors(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode), rule, nil) == errSecSuccess
    }

    private nonisolated static func run(_ program: String, _ arguments: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(filePath: program); p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    /// Someone has to open the new one after this one is gone.
    static func startAgain() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "stay") { exit(0) }
        #endif
        let p = Process()
        p.executableURL = URL(filePath: "/bin/sh")
        p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$2\"", "phota", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.resolvingSymlinksInPath().path]
        try? p.run()
        NSApp.terminate(nil)
    }

    // MARK: Afterwards

    /// What's new, if this is the first time you see this version. Someone who's new here doesn't need to hear about it.
    static func arrived() -> (version: String, words: String)? {
        let last = Kept.store.string(forKey: "version"), now = version
        Kept.store.set(now, forKey: "version")
        guard let last, isNewer(now, than: last) else { return nil }
        let words = Kept.store.string(forKey: "updates.words") ?? ""
        Kept.store.removeObject(forKey: "updates.words"); Kept.store.removeObject(forKey: "updates.later")
        return (now, words)
    }
}

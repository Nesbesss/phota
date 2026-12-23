import Foundation
import PDFKit

/// Finding files and looking into them. All of this happens on this Mac.
nonisolated struct Files: Sendable {
    let manners: Manners
    var home: String { manners.home }

    struct Found: Sendable, Equatable { var path: String, size: Int, changed: Date, isFolder: Bool }

    private static let kinds: [String: Set<String>] = [
        "pdf": ["pdf"], "document": ["pdf", "doc", "docx", "pages", "txt", "md", "rtf", "odt", "tex"], "spreadsheet": ["xls", "xlsx", "numbers", "csv", "tsv"], "presentation": ["ppt", "pptx", "key"],
        "photo": Scan.pictures, "video": Scan.videos.union(["mkv", "avi", "webm"]), "audio": ["mp3", "wav", "m4a", "aac", "flac", "aiff"], "archive": ["zip", "rar", "7z", "tar", "gz", "dmg"],
        "code": ["swift", "js", "ts", "tsx", "jsx", "py", "rb", "go", "rs", "java", "kt", "c", "cpp", "h", "cs", "php", "html", "css", "sh", "json", "vue", "svelte"], "design": ["fig", "sketch", "psd", "ai", "xd", "afdesign", "blend", "indd"],
    ]
    static let kindNames = kinds.keys.sorted().joined(separator: ", ") + ", folder, app"
    /// Folders full of files nobody made.
    private static let boring: Set<String> = ["node_modules", "bower_components", "Pods", "Carthage", "DerivedData", "__pycache__", "site-packages", "venv", "dist", "build", "target", "vendor", "Library", "Caches"]

    // MARK: Finding

    /// The best first: the words are in the name, and it changed lately.
    @concurrent func find(_ words: String, kind: String? = nil, days: Double? = nil, folder: String? = nil, most: Int = 20) async -> [Found] {
        let root = folder.map(manners.full) ?? home, parts = words.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var paths: [String] = []
        let kind = kind?.lowercased(), isApp = kind == "app"
        if isApp { paths = ["/Applications", "/System/Applications", home + "/Applications"].flatMap { d in ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".app") }.map { d + "/" + $0 } } }
        else if !words.isEmpty { paths = Files.spotlight(["-onlyin", root, "-name", words]) + Files.spotlight(["-onlyin", root, words]) }
        // Spotlight doesn't know every place, and it can't look for nothing.
        if paths.isEmpty { paths = walk(root, most: 120_000).map(\.path) }
        var seen: Set<String> = [], found: [(Found, Double)] = []
        for p in paths.prefix(60_000) where seen.insert(p).inserted {
            guard !manners.isSecret(p), isApp || !p.dropFirst(home.count).split(separator: "/").contains(where: { Files.boring.contains(String($0)) || $0.hasPrefix(".") }) else { continue }
            let name = (p as NSString).lastPathComponent.lowercased(), hits = parts.count { name.contains($0) }
            guard parts.isEmpty || hits > 0 || p.count < 4000 && !isApp && paths.count < 4000 else { continue }
            guard let f = Files.about(p) else { continue }
            if let kind, !isApp { if kind == "folder" { guard f.isFolder else { continue } } else if let e = Files.kinds[kind] { guard e.contains((name as NSString).pathExtension) else { continue } } }
            let age = -f.changed.timeIntervalSinceNow / 86400
            if let days, age > days { continue }
            found.append((f, Double(hits) / Double(max(1, parts.count)) * 3 + 1 / (1 + age / 30) + (f.isFolder ? 0.2 : 0)))
        }
        return found.sorted { $0.1 > $1.1 }.prefix(most).map(\.0)
    }

    /// What to call it. Every website is an "index.html", so those are called after their folder.
    static func name(_ path: String) -> String {
        let p = path as NSString, name = p.lastPathComponent
        return ["index.html", "index.htm"].contains(name.lowercased()) && p.deletingLastPathComponent.count > 1 ? (p.deletingLastPathComponent as NSString).lastPathComponent : name
    }

    static func about(_ path: String) -> Found? {
        var s = stat()
        guard lstat(path, &s) == 0 else { return nil }
        return Found(path: path, size: Int(s.st_size), changed: Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec)), isFolder: s.st_mode & S_IFMT == S_IFDIR)
    }

    private static func spotlight(_ arguments: [String]) -> [String] { run("/usr/bin/mdfind", arguments, seconds: 4).split(separator: "\n").prefix(4000).map(String.init) }

    /// Runs one of the small programs of macOS, and doesn't wait forever for it.
    static func run(_ program: String, _ arguments: [String], seconds: Double) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: program); p.arguments = arguments
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let late = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: late)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        late.cancel()
        return String(decoding: data, as: UTF8.self)
    }

    /// Everything below a folder that somebody made.
    func walk(_ root: String, most: Int) -> [Found] {
        var found: [Found] = [], open = [root]
        while let folder = open.popLast(), found.count < most {
            guard !Task.isCancelled, let dir = opendir(folder) else { continue }
            while let e = readdir(dir) {
                guard e.pointee.d_name.0 != 46 else { continue }
                let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
                guard !Files.boring.contains(name), let f = Files.about(folder + "/" + name) else { continue }
                found.append(f)
                // An app or a photo library looks like a folder, but it's one thing.
                if f.isFolder, (name as NSString).pathExtension.isEmpty || !["app", "photoslibrary", "xcodeproj", "bundle", "framework", "logicx", "band", "fcpbundle", "pages", "numbers", "key"].contains((name as NSString).pathExtension.lowercased()) { open.append(f.path) }
            }
            closedir(dir)
        }
        return found
    }

    // MARK: Looking

    /// What's in a folder, in a few lines.
    @concurrent func look(_ folder: String) async -> String {
        let p = manners.full(folder)
        guard !manners.isSecret(p) else { return Manners.keepsOut }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: p) else { return "There's no folder there, or macOS doesn't allow it." }
        let all = names.filter { !$0.hasPrefix(".") }.compactMap { Files.about(p + "/" + $0) }.filter { !manners.isSecret($0.path) }.sorted { $0.changed > $1.changed }
        guard !all.isEmpty else { return "It's empty." }
        var lines = all.prefix(50).map { f in
            let inside = f.isFolder ? (try? FileManager.default.contentsOfDirectory(atPath: f.path))?.count { !$0.hasPrefix(".") } : nil
            return Redact.clean((f.path as NSString).lastPathComponent) + (inside.map { "/  \($0) things" } ?? "  \(Files.size(f.size))") + "  \(Files.day(f.changed))"
        }
        if all.count > 50 {
            let kinds = Dictionary(grouping: all.dropFirst(50)) { $0.isFolder ? "folders" : ($0.path as NSString).pathExtension.lowercased() }.mapValues(\.count).sorted { $0.value > $1.value }.prefix(6)
            lines.append("and \(all.count - 50) more: " + kinds.map { "\($0.value) \($0.key)" }.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    /// The beginning of a file, without the numbers and keys in it.
    @concurrent func peek(_ path: String, letters: Int = 3000) async -> String {
        let p = manners.full(path)
        guard !manners.isSecret(p) else { return Manners.keepsOut }
        guard !Manners.isPicture(p) else { return "That's a photo or a video. Those stay on this Mac." }
        guard let f = Files.about(p), !f.isFolder else { return "There's no file there." }
        // Files that only live in iCloud would have to be downloaded first.
        var s = stat()
        guard lstat(p, &s) == 0, s.st_flags & UInt32(SF_DATALESS) == 0 else { return "It's in iCloud, and not on this Mac." }
        let words: String
        switch (p as NSString).pathExtension.lowercased() {
        case "pdf":
            guard f.size < 80_000_000, let d = PDFDocument(url: URL(filePath: p)) else { return "I can't read that one." }
            words = (0..<min(4, d.pageCount)).compactMap { d.page(at: $0)?.string }.joined(separator: "\n")
        case "doc", "docx", "rtf", "rtfd", "odt", "webarchive": words = Files.run("/usr/bin/textutil", ["-convert", "txt", "-stdout", p], seconds: 8)
        default:
            guard let h = FileHandle(forReadingAtPath: p), let data = try? h.read(upToCount: letters * 4), !data.prefix(2000).contains(0) else { return "It isn't text." }
            words = String(decoding: data, as: UTF8.self)
        }
        let clean = Redact.clean(words.replacingOccurrences(of: #"\n\s*\n\s*\n+"#, with: "\n\n", options: .regularExpression)).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "There are no words in it." : clean.count > letters ? clean.prefix(letters) + "\n(there's more)" : clean
    }

    /// Into the Trash. Where it ended up, or nil if it didn't work.
    static func trash(_ path: String, home: String) -> URL? {
        #if DEBUG
        // A pretend home has its own Trash.
        if home != NSHomeDirectory() {
            let trash = home + "/.Trash", to = trash + "/" + UUID().uuidString.prefix(4) + " " + (path as NSString).lastPathComponent
            try? FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
            return (try? FileManager.default.moveItem(atPath: path, toPath: to)) == nil ? nil : URL(filePath: to)
        }
        #endif
        var to: NSURL?
        return (try? FileManager.default.trashItem(at: URL(filePath: path), resultingItemURL: &to)) == nil ? nil : to as URL?
    }

    static func size(_ n: Int) -> String { n < 1000 ? "\(n) b" : n < 1_000_000 ? "\(n / 1000) kb" : n < 1_000_000_000 ? "\(n / 1_000_000) mb" : String(format: "%.1f gb", Double(n) / 1e9) }
    static func day(_ d: Date) -> String { d.formatted(.iso8601.year().month().day()) }
}

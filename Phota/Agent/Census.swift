import CoreServices
import Foundation

/// The first look around: what kind of Mac this is, without opening a single file. It gives the frog a map, so it knows
/// where to look.
nonisolated struct Census: Sendable {
    let files: Files
    private static let signs: Set<String> = ["package.json", "Package.swift", "Cargo.toml", "pyproject.toml", "requirements.txt", "go.mod", "Gemfile", "composer.json", "pom.xml", "build.gradle", "CMakeLists.txt", "project.yml", "pubspec.yaml"]
    private static let writing: Set<String> = ["pdf", "doc", "docx", "pages", "txt", "md", "rtf", "xls", "xlsx", "numbers", "csv", "ppt", "pptx", "key", "fig", "sketch"]

    struct Project: Sendable { var path: String, changed: Date }
    struct Map: Sendable { var words: String, projects: [Project], count: Int }

    @concurrent func take() async -> Map {
        let home = files.home, all = files.walk(home, most: 400_000).filter { !files.manners.looksSecret($0.path) }
        func short(_ p: String) -> String { "~" + p.dropFirst(home.count) }
        var lines: [String] = []

        // The big folders, and what's in them.
        var inside: [String: (n: Int, last: Date, kinds: [String: Int])] = [:]
        for f in all where !f.isFolder {
            let parts = f.path.dropFirst(home.count + 1).split(separator: "/").dropLast()
            for depth in 1...2 where parts.count >= depth {
                let k = parts.prefix(depth).joined(separator: "/")
                inside[k, default: (0, .distantPast, [:])].n += 1
                inside[k]!.last = max(inside[k]!.last, f.changed)
                inside[k]!.kinds[(f.path as NSString).pathExtension.lowercased(), default: 0] += 1
            }
        }
        lines.append("Folders in the home folder, the ones with something new first:")
        lines += inside.sorted { $0.value.last > $1.value.last }.prefix(45).map { k, v in "  ~/\(k): \(v.n) files, last change \(Files.day(v.last)), mostly \(v.kinds.sorted { $0.value > $1.value }.prefix(3).map { $0.key.isEmpty ? "no ending" : $0.key }.joined(separator: " "))" }

        // Projects: a folder with a sign that something gets built there. Not the ones inside another one.
        var projects: [Project] = [], roots: [String] = []
        let newest = Dictionary(grouping: all.filter { !$0.isFolder }) { ($0.path as NSString).deletingLastPathComponent }.mapValues { $0.map(\.changed).max()! }
        for f in all.filter({ Census.signs.contains(($0.path as NSString).lastPathComponent) || $0.path.hasSuffix(".xcodeproj") }).sorted(by: { $0.path.count < $1.path.count }) {
            let folder = (f.path as NSString).deletingLastPathComponent
            guard folder != home, !roots.contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) else { continue }
            roots.append(folder)
            projects.append(Project(path: folder, changed: newest.filter { $0.key == folder || $0.key.hasPrefix(folder + "/") }.values.max() ?? f.changed))
        }
        projects.sort { $0.changed > $1.changed }
        if !projects.isEmpty { lines.append("Projects, the last ones first (\(projects.count) in all):"); lines += projects.prefix(25).map { "  \(short($0.path)), \(Files.day($0.changed))" } }

        let papers = all.filter { !$0.isFolder && Census.writing.contains(($0.path as NSString).pathExtension.lowercased()) && !roots.contains(where: $0.path.hasPrefix) }.sorted { $0.changed > $1.changed }
        lines.append("Documents, the last ones first:"); lines += papers.prefix(45).map { "  \(short($0.path)), \(Files.day($0.changed))" }

        let apps = self.apps()
        if !apps.isEmpty { lines.append("Apps, by when they were last used:"); lines += [apps.prefix(45).map { $0.name + ($0.used.map { " (\(Files.day($0)))" } ?? "") }.joined(separator: ", ")] }

        // When are things being made? The hours say something about somebody.
        var hours = [Int](repeating: 0, count: 24), days = [Int](repeating: 0, count: 7)
        let calendar = Calendar.current
        for f in all where !f.isFolder && f.changed > .now.addingTimeInterval(-60 * 86400) { hours[calendar.component(.hour, from: f.changed)] += 1; days[calendar.component(.weekday, from: f.changed) - 1] += 1 }
        if hours.reduce(0, +) > 30 {
            lines.append("Files changed in the last 60 days, by hour from 0 to 23: " + hours.map(String.init).joined(separator: " "))
            lines.append("And from sunday to saturday: " + days.map(String.init).joined(separator: " "))
        }
        let isReal = home == NSHomeDirectory()
        lines.insert("The home folder is \(home)." + (isReal ? " The account is called \(NSFullUserName())." : "") + " Languages: \(Locale.preferredLanguages.prefix(4).joined(separator: ", ")). Time zone: \(TimeZone.current.identifier). \(all.count) files and folders.", at: 0)
        return Map(words: Redact.clean(lines.joined(separator: "\n")), projects: projects, count: all.count)
    }

    private func apps() -> [(name: String, used: Date?)] {
        let isReal = files.home == NSHomeDirectory()
        // Spotlight knows when an app was last opened. If it doesn't answer quickly, the date of the app itself has to do.
        var knows = isReal
        return (isReal ? ["/Applications", files.home + "/Applications"] : [files.home + "/Applications"]).flatMap { d in ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".app") }.map { name in
            let path = d + "/" + name, start = Date.now
            let used = knows ? MDItemCreate(nil, path as CFString).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) } as? Date : Files.about(path)?.changed
            if start.timeIntervalSinceNow < -1 { knows = false }
            return (String(name.dropLast(4)), used)
        } }.sorted { ($0.1 ?? .distantPast) > ($1.1 ?? .distantPast) }
    }
}

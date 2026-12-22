import Foundation

/// What Phota knew when it was last open, so the next time everything is there right away. The frog looks for what's new
/// while you're already busy.
nonisolated struct Saved: Codable, Sendable {
    /// Everything that's a file. What's in the Photos app is asked again, because that's quick.
    var items: [Item]
    var picked: Highlights.Picked
    /// Goes up every time, so the main menu is a bit different every time.
    var turn = 0

    private static let url = RecordFile.folder.appending(path: "library-1")
    static var isThere: Bool { FileManager.default.fileExists(atPath: url.path) }

    static func read() -> Saved? { (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode(Saved.self, from: $0) } }

    func write() {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try? encoder.encode(self).write(to: Saved.url, options: .atomic)
    }
}

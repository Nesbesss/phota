import Foundation

/// What the frog knows about you. It's a plain file on this Mac: you can read everything in it, and erase any of it.
final class Notebook {
    struct Note: Codable, Equatable, Identifiable { var id: Int, page: Page, text: String, date: Date }
    /// In the order you leaf through them.
    enum Page: String, Codable, CaseIterable { case you, likes, work, projects, mac }

    /// Longer than this isn't a note, and more than this nobody reads.
    static let longest = 160, most = 150

    private struct Kept: Codable { var notes: [Note] = [], next = 1, lessons: [String: Date] = [:], isPaused = false, yes: Date? }
    private var kept: Kept
    private let url: URL
    /// Something was written or erased.
    var onChange: (Note?) -> Void = { _ in }

    init(folder: URL) {
        url = folder.appending(path: "notebook.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        kept = (try? Data(contentsOf: url)).flatMap { try? decoder.decode(Kept.self, from: $0) } ?? Kept()
    }

    var notes: [Note] { kept.notes }
    func notes(on page: Page) -> [Note] { kept.notes.filter { $0.page == page } }

    /// You said yes to all of it, and when.
    var hasYes: Bool { kept.yes != nil }
    func sayYes() { kept.yes = .now; kept.isPaused = false; save() }
    var isPaused: Bool { get { kept.isPaused } set { kept.isPaused = newValue; save(); onChange(nil) } }

    /// When a lesson was last done.
    func lesson(_ name: String) -> Date? { kept.lessons[name] }
    func finish(_ name: String) { kept.lessons[name] = .now; save() }

    enum Trouble: Error { case tooLong, full, known, empty }

    @discardableResult
    func write(_ text: String, on page: Page) throws(Trouble) -> Note {
        let text = Redact.clean(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces))
        guard !text.isEmpty else { throw .empty }
        guard text.count <= Notebook.longest else { throw .tooLong }
        guard kept.notes.count < Notebook.most else { throw .full }
        guard !kept.notes.contains(where: { $0.text.caseInsensitiveCompare(text) == .orderedSame }) else { throw .known }
        let note = Note(id: kept.next, page: page, text: text, date: .now)
        kept.next += 1
        kept.notes.append(note)
        save(); onChange(note)
        return note
    }

    @discardableResult
    func erase(_ id: Int) -> Bool {
        guard let n = kept.notes.firstIndex(where: { $0.id == id }) else { return false }
        kept.notes.remove(at: n)
        save(); onChange(nil)
        return true
    }

    /// Everything. It doesn't know you anymore, and it has to ask again before it learns anything.
    func burn() { kept = Kept(); save(); onChange(nil) }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? encoder.encode(kept) else { return }
        try? data.write(to: url, options: .atomic)
        // Only for you.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The way the frog reads it.
    var words: String {
        kept.notes.isEmpty ? "(still empty)" : Page.allCases.compactMap { p in
            let list = notes(on: p)
            return list.isEmpty ? nil : "\(p.rawValue):\n" + list.map { "  [\($0.id)] \($0.text)" }.joined(separator: "\n")
        }.joined(separator: "\n")
    }
}

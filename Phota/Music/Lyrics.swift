import Foundation

/// The words of the song that's playing, and which line it's at. It only looks them up while there's a card that shows them.
final class Lyrics {
    static let shared = Lyrics()

    nonisolated struct Line: Equatable, Sendable { var at: Double, text: String }
    /// What there is for a song. Without times, `lines` all start at 0.
    nonisolated enum Sheet: Equatable, Sendable { case timed([Line]), plain([Line]), instrumental, none }
    nonisolated enum State: Equatable, Sendable { case quiet, looking, offline, here(Sheet) }

    /// What's playing, and where it is in the song.
    var playing: () -> (song: Song?, position: Double) = { (nil, 0) }

    private var known: [String: Sheet] = [:], order: [String] = [], busy: Set<String> = [], failed: [String: Date] = [:]

    /// The longer name, so two versions of a song keep their own words.
    static func key(_ s: Song) -> String { "\(s.title.lowercased())|\(s.artist.lowercased())|\(Int(s.seconds.rounded()))" }

    /// What it knows about this song now. If that's nothing, it starts looking.
    func state(of song: Song?) -> State {
        guard let song else { return .quiet }
        let k = Lyrics.key(song)
        if let s = known[k] { return .here(s) }
        if let f = failed[k], f.timeIntervalSinceNow > -30 { return .offline }
        look(song, k)
        return .looking
    }

    private func look(_ song: Song, _ k: String) {
        guard !busy.contains(k) else { return }
        busy.insert(k)
        Task {
            // When you skip through songs, it only looks up the one you stay with.
            try? await Task.sleep(for: .milliseconds(400))
            defer { busy.remove(k) }
            guard playing().song.map(Lyrics.key) == k else { return }
            do {
                known[k] = try await LyricsSearch.find(song)
                failed[k] = nil
                order.append(k)
                if order.count > 40 { known[order.removeFirst()] = nil }
            } catch { failed[k] = .now }
        }
    }
}

/// Looks up lyrics at LRCLIB, a free library that needs no account. What goes out is the title, the artist, the album and the
/// length of the song that's playing. Nothing else.
nonisolated enum LyricsSearch {
    enum Problem: Error { case offline }

    private struct Record: Decodable, Sendable { var trackName: String?, artistName: String?, duration: Double?, instrumental: Bool?, plainLyrics: String?, syncedLyrics: String? }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.waitsForConnectivity = false; c.httpCookieStorage = nil; c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": "Phota/0.1", "Accept": "application/json"]
        return URLSession(configuration: c)
    }()

    static func find(_ song: Song) async throws -> Lyrics.Sheet {
        #if DEBUG
        // A test has its own words. It never goes out for them.
        if let file = UserDefaults.standard.string(forKey: "lyrics") { return (try? String(contentsOfFile: file, encoding: .utf8)).map { .timed(read($0)) } ?? .none }
        if UserDefaults.standard.string(forKey: "film") != nil { return .none }
        #endif
        var best: Record?
        var exact = [("track_name", song.title), ("artist_name", song.artist)]
        if !song.album.isEmpty { exact.append(("album_name", song.album)) }
        if song.seconds >= 1 { exact.append(("duration", String(Int(song.seconds.rounded())))) }
        if let d = try await load("get", exact) { best = try? JSONDecoder().decode(Record.self, from: d) }
        if let r = best, r.instrumental == true || r.syncedLyrics?.isEmpty == false { return sheet(r) }

        // Another record of the same song has the same words. The length has to be close, or the times are wrong.
        let bare = song.title.replacing(#/\s*[\(\[].*?[\)\]]|\s+-\s+.*$/#, with: "")
        if let d = try await load("search", [("track_name", bare.isEmpty ? song.title : bare), ("artist_name", song.artist)]), let all = try? JSONDecoder().decode([Record].self, from: d) {
            let title = Song.plain(song.title), artist = Song.plain(song.artist)
            let same = all.filter { r in
                let a = Song.plain(r.artistName ?? "")
                return Song.plain(r.trackName ?? "") == title && !a.isEmpty && (a.contains(artist) || artist.contains(a))
            }
            func off(_ r: Record) -> Double { song.seconds > 0 ? abs((r.duration ?? 0) - song.seconds) : 0 }
            if let r = same.filter({ $0.syncedLyrics?.isEmpty == false && off($0) <= 3 }).min(by: { off($0) < off($1) }) { return sheet(r) }
            if best?.plainLyrics?.isEmpty != false { best = same.filter { $0.plainLyrics?.isEmpty == false }.min { off($0) < off($1) } ?? best }
        }
        return best.map(sheet) ?? .none
    }

    private static func sheet(_ r: Record) -> Lyrics.Sheet {
        if let t = r.syncedLyrics { let l = read(t); if !l.isEmpty { return .timed(l) } }
        if let t = r.plainLyrics, !t.isEmpty { return .plain(t.split(whereSeparator: \.isNewline).map { Lyrics.Line(at: 0, text: $0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.text.isEmpty }.prefix(400).map { $0 }) }
        return r.instrumental == true ? .instrumental : .none
    }

    /// "[01:23.45] words". A line can have more than one time, and an empty one is a moment without singing.
    static func read(_ lrc: String) -> [Lyrics.Line] {
        var out: [Lyrics.Line] = [], shift = 0.0
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = raw.drop { $0.isWhitespace }, times: [Double] = []
            if let m = rest.prefixMatch(of: #/\[offset:\s*([+-]?\d+)\s*\]/#) { shift = (Double(m.1) ?? 0) / 1000; continue }
            while let m = rest.prefixMatch(of: #/\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]\s*/#) {
                times.append((Double(m.1) ?? 0) * 60 + (Double(m.2.replacing(":", with: ".")) ?? 0))
                rest = rest[m.range.upperBound...]
            }
            let words = String(rest).replacing(#/<\d+:\d+(?:\.\d+)?>\s*/#, with: "").trimmingCharacters(in: .whitespaces)
            out += times.map { Lyrics.Line(at: $0, text: words) }
        }
        return Array(out.map { Lyrics.Line(at: max(0, $0.at - shift), text: $0.text) }.sorted { $0.at < $1.at }.prefix(600))
    }

    /// Nothing, if it isn't there.
    private static func load(_ page: String, _ values: [(String, String)]) async throws -> Data? {
        var u = URLComponents(string: "https://lrclib.net/api/" + page)!
        u.queryItems = values.map { URLQueryItem(name: $0.0, value: $0.1) }
        // A plus would arrive as a space.
        u.percentEncodedQuery = u.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let (data, answer) = try? await session.data(from: u.url!), let code = (answer as? HTTPURLResponse)?.statusCode else { throw Problem.offline }
        if code == 404 || code == 400 { return nil }
        guard code < 300, data.count < 3_000_000 else { throw Problem.offline }
        return data
    }
}

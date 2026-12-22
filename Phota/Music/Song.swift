import CoreGraphics
import Foundation
import ImageIO

/// A song, from a search or from what's playing.
nonisolated struct Song: Equatable, Sendable {
    var title: String, artist: String, album = ""
    var seconds = 0.0
    var cover: URL?
    /// What Spotify calls it. Often there are a few that are the same song. The best one is first.
    var ids: [String] = []

    /// The same song, even if one of them has a longer name for it.
    func isSame(as other: Song) -> Bool { !Set(ids).isDisjoint(with: other.ids) || (Song.plain(title) == Song.plain(other.title) && Song.plain(artist) == Song.plain(other.artist)) }

    /// Without "(feat. ...)", "- 2011 remaster", accents and capitals.
    static func plain(_ s: String) -> String {
        let short = s.replacing(#/\s*[\(\[].*?[\)\]]|\s+-\s+.*$/#, with: "").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber || $0 == " " }
        return short.trimmingCharacters(in: .whitespaces).isEmpty ? s.lowercased() : short.trimmingCharacters(in: .whitespaces)
    }
}

/// Looks up songs by name. This is the only part of Phota that uses the internet, and only when you ask for a song:
/// what goes out is the name of the song you typed. Photos, and questions about photos, never come here.
nonisolated struct SongSearch: Sendable {
    enum Problem: Error { case offline, busy }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 9
        c.waitsForConnectivity = false
        c.httpCookieStorage = nil
        c.httpAdditionalHeaders = ["User-Agent": "song-lookup/1.0"]
        return URLSession(configuration: c)
    }()

    /// The best matches, with what Spotify calls them. If nobody knows that, the song only stays if it's exactly what you typed.
    static func find(_ words: String, most: Int = 6) async throws -> [Song] {
        var u = URLComponents(string: "https://itunes.apple.com/search")!
        u.queryItems = [.init(name: "term", value: words), .init(name: "entity", value: "song"), .init(name: "limit", value: "25"), .init(name: "country", value: Locale.current.region?.identifier ?? "US")]
        struct Answer: Decodable {
            struct Result: Decodable { var trackName: String?, artistName: String?, collectionName: String?, artworkUrl100: String?, trackTimeMillis: Double? }
            var results: [Result]
        }
        let found = try JSONDecoder().decode(Answer.self, from: await load(URLRequest(url: u.url!)))
        let all = found.results.compactMap { r -> Song? in
            guard let title = r.trackName, let artist = r.artistName else { return nil }
            return Song(title: title, artist: artist, album: r.collectionName ?? "", seconds: (r.trackTimeMillis ?? 0) / 1000, cover: r.artworkUrl100.flatMap { URL(string: $0.replacingOccurrences(of: "100x100", with: "400x400")) })
        }
        let typed = Song.plain(words), guesses = guesses(words)
        let (known, sure) = try await named(all, guesses)
        // Many are the same song on another record. You get the version everybody knows, unless you ask for another one.
        var songs: [Song] = [], odd: [Int] = []
        func place(of song: Song) -> Int? { songs.firstIndex { Song.plain($0.title) == Song.plain(song.title) && lead($0.artist) == lead(song.artist) } }
        for song in known {
            let k = strangeness(song, words)
            if let n = place(of: song) {
                if k < odd[n] { songs[n] = song; odd[n] = k } else if k == odd[n] { songs[n].ids += song.ids.filter { !songs[n].ids.contains($0) } }
            } else { songs.append(song); odd.append(k) }
        }
        // Your words were a title and an artist. That beats everything, also when Apple doesn't have it.
        if !sure.contains(where: { g in place(of: g).map { odd[$0] == 0 && !songs[$0].ids.isEmpty } ?? false }), var best = sure.max(by: { ($0.ids.count, $0.title.count) < ($1.ids.count, $1.title.count) }) {
            if let n = place(of: best) { best.seconds = songs[n].seconds; songs.remove(at: n); odd.remove(at: n) }
            best.cover = await front(best.ids[0])
            songs.insert(best, at: 0); odd.insert(0, at: 0)
        }
        // Some of the most famous ones are missing there. Wikidata knows those.
        let missing = songs.indices.filter { songs[$0].ids.isEmpty && odd[$0] == 0 }.prefix(2)
        let ids = await withTaskGroup(of: (Int, [String]).self) { group in
            for n in missing { let song = songs[n]; group.addTask { (n, await famous(song)) } }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        for (n, more) in ids { songs[n].ids = more }
        // Exactly what you typed comes first, odd versions later, and karaoke last.
        func isExact(_ s: Song) -> Bool { let title = Song.plain(s.title); return typed == title || (typed.contains(title) && typed.contains(lead(s.artist))) }
        func rank(_ n: Int) -> Int {
            let s = songs[n]
            return ((s.title + s.artist + s.album).lowercased().contains(#/karaoke|tribute|kidz bop|backing track|originally performed|made famous|lullab|rockabye|workout/#) ? 100 : 0) + (odd[n] > 1 ? 10 : 0) + (isExact(s) ? 0 : 5)
        }
        let first = songs.indices.first { odd[$0] == 0 && isExact(songs[$0]) }
        return Array(songs.indices.filter { !songs[$0].ids.isEmpty || $0 == first }.sorted { (rank($0), $0) < (rank($1), $1) }.prefix(most).map { songs[$0] })
    }

    /// "creep radiohead" could be a title and an artist, cut anywhere, in any order.
    private static func guesses(_ words: String) -> [Song] {
        let w = words.split(separator: " ").map(String.init).filter { $0 != "by" && $0 != "-" }
        guard (2...10).contains(w.count) else { return [] }
        return (1..<w.count).flatMap { k in let a = w[..<k].joined(separator: " "), b = w[k...].joined(separator: " "); return [Song(title: a, artist: b), Song(title: b, artist: a)] }
    }

    /// The first artist, if there are more.
    private static func first(_ artist: String) -> String { artist.split(separator: #/,\s| & | x | feat\.? /#).first.map(String.init) ?? artist }
    private static func lead(_ artist: String) -> String { Song.plain(first(artist)) }

    /// The cover, as Spotify shows it when somebody shares the song.
    private static func front(_ id: String) async -> URL? {
        struct Card: Decodable { var thumbnail_url: String? }
        guard let data = try? await load(URLRequest(url: URL(string: "https://open.spotify.com/oembed?url=https://open.spotify.com/track/" + id)!)) else { return nil }
        return (try? JSONDecoder().decode(Card.self, from: data))?.thumbnail_url.flatMap(URL.init)
    }

    /// How far a version is from what you asked for: live when you didn't say so, or the other way around.
    private static func strangeness(_ s: Song, _ words: String) -> Int {
        let kinds = ["live", "remix", "instrumental", "acoustic", "sped up", "slowed", "demo", "karaoke", "edit", "commentary", "mix"]
        func isIn(_ kind: String, _ text: String) -> Bool { (" " + text.lowercased().map { $0.isLetter ? String($0) : " " }.joined() + " ").contains(" " + kind + " ") }
        // Only what comes after the real name counts. "Live and Let Die" isn't live.
        let extra = s.title.firstMatch(of: #/[\(\[].*|\s-\s.*/#).map { String($0.0) } ?? ""
        return kinds.count { isIn($0, extra) != isIn($0, words) } * 2 + (isIn("live", s.album) && !isIn("live", words) ? 1 : 0)
    }

    /// Asks ListenBrainz, a free music encyclopedia, what Spotify calls these songs. And if any of the guesses is a song.
    private static func named(_ songs: [Song], _ guesses: [Song]) async throws -> ([Song], [Song]) {
        guard !songs.isEmpty || !guesses.isEmpty else { return ([], []) }
        struct Ask: Encodable { var artist_name: String, release_name = "", track_name: String }
        struct Answer: Decodable { var spotify_track_ids: [String]? }
        // Everybody writes "with" in another way, so it asks in a few.
        func ways(_ s: Song) -> [Ask] {
            let guest = s.title.firstMatch(of: #/\s*[\(\[](?:feat|with|ft)\.?\s+(.*?)[\)\]]/#.ignoresCase()), bare = guest.map { s.title.replacingCharacters(in: $0.range, with: "") } ?? s.title
            let everyone = (s.artist + (guest.map { ", " + $0.1 } ?? "")).replacing(" & ", with: ", ").replacing(" and ", with: ", ")
            let guests = everyone.split(separator: ", ").dropFirst().joined(separator: " and ")
            return [
                Ask(artist_name: s.artist, release_name: s.album.replacing(#/\s+-\s+(Single|EP)$/#, with: ""), track_name: s.title), Ask(artist_name: s.artist, track_name: s.title),
                Ask(artist_name: everyone, track_name: bare), Ask(artist_name: everyone, track_name: s.title), Ask(artist_name: first(s.artist), track_name: bare), Ask(artist_name: first(s.artist), track_name: bare + " - Remastered"),
                Ask(artist_name: everyone, track_name: guests.isEmpty ? bare + " (Remastered)" : "\(bare) (feat. \(guests))"),
            ]
        }
        var r = URLRequest(url: URL(string: "https://labs.api.listenbrainz.org/spotify-id-from-metadata/json")!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(songs.flatMap(ways) + guesses.map { Ask(artist_name: $0.artist, track_name: $0.title) })
        let answers = try JSONDecoder().decode([Answer].self, from: await load(r)).map { $0.spotify_track_ids ?? [] }
        guard answers.count == songs.count * 7 + guesses.count else { return (songs, []) }
        func known(_ s: Song, _ ids: some Sequence<String>) -> Song { var s = s; for id in ids where !s.ids.contains(id) { s.ids.append(id) }; return s }
        return (songs.indices.map { known(songs[$0], answers[$0 * 7..<$0 * 7 + 7].joined()) }, guesses.indices.map { known(guesses[$0], answers[songs.count * 7 + $0]) }.filter { !$0.ids.isEmpty })
    }

    /// Looks a song up in Wikidata, that knows what Spotify calls the famous ones.
    private static func famous(_ song: Song) async -> [String] {
        struct Found: Decodable { struct Query: Decodable { struct Page: Decodable { var title: String }; var search: [Page] }; var query: Query }
        struct Things: Decodable {
            struct Text: Decodable { var value: String }
            struct Claim: Decodable { struct Snak: Decodable { struct Value: Decodable { var value: String? ; enum Key: CodingKey { case value }; init(from d: any Decoder) throws { value = try? d.container(keyedBy: Key.self).decode(String.self, forKey: .value) } }; var datavalue: Value? }; var mainsnak: Snak }
            struct Thing: Decodable { var labels: [String: Text]?, descriptions: [String: Text]?, claims: [String: [Claim]]? }
            var entities: [String: Thing]
        }
        func ask(_ values: [(String, String)]) async -> Data? {
            var u = URLComponents(string: "https://www.wikidata.org/w/api.php")!
            u.queryItems = (values + [("format", "json")]).map { URLQueryItem(name: $0.0, value: $0.1) }
            return try? await load(URLRequest(url: u.url!))
        }
        let title = Song.plain(song.title), artist = lead(song.artist), name = song.title.replacing(#/\s*[\(\[].*/#, with: "")
        guard let a = await ask([("action", "query"), ("list", "search"), ("srlimit", "6"), ("srsearch", "\(name) \(first(song.artist)) haswbstatement:P2207")]), let pages = try? JSONDecoder().decode(Found.self, from: a).query.search, !pages.isEmpty,
              let b = await ask([("action", "wbgetentities"), ("props", "labels|descriptions|claims"), ("languages", "en|mul"), ("ids", pages.map(\.title).joined(separator: "|"))]), let things = try? JSONDecoder().decode(Things.self, from: b).entities else { return [] }
        var ids: [String] = []
        for page in pages {
            guard let t = things[page.title], (t.labels ?? [:]).values.contains(where: { Song.plain($0.value) == title }), (t.descriptions ?? [:]).values.contains(where: { Song.plain($0.value).contains(artist) }) else { continue }
            for c in t.claims?["P2207"] ?? [] { if let id = c.mainsnak.datavalue?.value, id.count == 22, !ids.contains(id) { ids.append(id) } }
        }
        return ids
    }

    private static func load(_ request: URLRequest) async throws -> Data {
        do {
            let (data, answer) = try await session.data(for: request)
            guard let code = (answer as? HTTPURLResponse)?.statusCode, code < 400 else { throw Problem.busy }
            return data
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw error.code == .timedOut ? Problem.busy : Problem.offline
        }
    }

    /// The front of a record.
    @concurrent static func cover(_ url: URL) async -> Sent<CGImage>? {
        guard url.scheme == "https" || url.isFileURL else { return nil }
        let data = url.isFileURL ? try? Data(contentsOf: url) : try? await load(URLRequest(url: url))
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480] as CFDictionary).map(Sent.init)
    }
}

/// What you can say to the frog about music.
nonisolated enum Wish: Equatable, Sendable {
    case find(String), play, pause, next, back, louder, softer, volume(Double), shuffle, what

    /// Whether these words are about music. Everything else is a question about your photos.
    init?(_ text: String) {
        let t = text.lowercased().trimmingCharacters(in: .whitespaces)
        if let m = text.lowercased().wholeMatch(of: #/\s*(?:play me|play|put on|listen to|song|speel|draai|luister naar)\s+(.*)/#) {
            let name = m.1.replacing(#/^(the song|some|a song by|songs by|het nummer|wat)\s+/#, with: "").trimmingCharacters(in: .whitespaces)
            self = .find(name); return
        }
        if let m = t.wholeMatch(of: #/(?:volume|volume to)\s+(\d{1,3})\s*%?/#) { self = .volume(clamp(Double(m.1)!, 0, 100)); return }
        switch t {
        case "play", "resume", "continue", "play music", "music on", "speel", "verder": self = .play
        case "pause", "stop", "stop music", "stop the music", "music off", "pauze": self = .pause
        case "next", "next song", "skip", "skip this", "volgende": self = .next
        case "previous", "previous song", "last song", "go back", "vorige": self = .back
        case "louder", "volume up", "turn it up", "harder": self = .louder
        case "quieter", "softer", "volume down", "turn it down", "zachter": self = .softer
        case "shuffle": self = .shuffle
        case "what's playing", "whats playing", "what song is this", "what is this song", "wat is dit": self = .what
        default: return nil
        }
    }

    /// What it will do when you press return.
    var promise: String {
        switch self {
        case .find: ""
        case .play: "play"
        case .pause: "pause"
        case .next: "next song"
        case .back: "previous song"
        case .louder: "louder"
        case .softer: "softer"
        case .volume(let n): "volume \(Int(n))"
        case .shuffle: "shuffle"
        case .what: "what's playing"
        }
    }
}

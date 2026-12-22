#if DEBUG
import Foundation

/// A music app that isn't there, for making films without touching the real one. It has a few songs that don't exist.
/// The records are pictures in a folder: 0.png, 1.png and so on.
actor PretendPlayer: Jukebox.Player {
    nonisolated let app = Remote.App.spotify
    private let songs: [Song], saysNo: Bool
    private var n: Int?, isPlaying: Bool, start = Date.now, position = 0.0, volume = 60.0, isShuffling = false, isAllowed: Bool

    init(folder: String, playing: Int?, needsAsking: Bool = false, saysNo: Bool = false) {
        songs = PretendPlayer.all(folder)
        n = playing; isPlaying = playing != nil
        position = playing == nil ? 0 : 42
        self.saysNo = saysNo
        isAllowed = !needsAsking
    }

    static func all(_ folder: String) -> [Song] {
        [("green light", "the lily pads", 201), ("midnight pond", "neon newt", 187), ("one more hop", "daft frog", 320), ("rain on the roof", "tad pole", 154), ("jump", "hopscotch", 172), ("slow river", "marsh & mellow", 243)].enumerated().map { i, s in
            Song(title: s.0, artist: s.1, album: "", seconds: Double(s.2), cover: URL(filePath: folder + "/\(i).png"), ids: ["pretend\(i)"])
        }
    }

    /// Finds everything, but the one you named comes first.
    static func find(_ words: String, _ folder: String) async -> [Song] {
        try? await Task.sleep(for: .milliseconds(650))
        let w = Set(words.lowercased().split(separator: " ")), all = all(folder)
        func score(_ s: Song) -> Int { w.count { (s.title + " " + s.artist).contains($0) } }
        return words.contains("xq") ? [] : Array(all.sorted { score($0) > score($1) }.prefix(5))
    }

    private var at: Double { position + (isPlaying ? Date.now.timeIntervalSince(start) : 0) }
    private func stand(_ p: Double) { position = p; start = .now }

    func access(ask: Bool) async -> Remote.Access { if ask { try? await Task.sleep(for: .seconds(2)); isAllowed = !saysNo }; return isAllowed ? .allowed : ask ? .denied : .unknown }
    func open() async -> Bool { true }
    func read() async -> Jukebox.Status? { Jukebox.Status(song: n.map { songs[$0] }, isPlaying: isPlaying, position: at, volume: volume, isShuffling: isShuffling) }

    func order(_ order: Jukebox.Order) async throws {
        try? await Task.sleep(for: .milliseconds(60))
        switch order {
        case .play: if !isPlaying { stand(position); isPlaying = true; n = n ?? 0 }
        case .pause: stand(at); isPlaying = false
        case .next, .back: n = ((n ?? 0) + (order == .next ? 1 : songs.count - 1)) % songs.count; stand(0); isPlaying = true
        case .seek(let s): stand(s)
        case .volume(let v): volume = v
        case .shuffle(let on): isShuffling = on
        case .song(let ids): n = songs.firstIndex { $0.ids == ids }; stand(0); isPlaying = true
        }
    }
}
#endif

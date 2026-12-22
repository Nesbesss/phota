import AppKit

/// What the music is doing right now, and the buttons for it.
final class Jukebox {
    /// Everything a music app can tell.
    nonisolated struct Status: Equatable, Sendable {
        var song: Song?, isPlaying = false, position = 0.0, volume = 50.0, isShuffling = false
        /// The front of the record, if the app gives it right away.
        var art: Data?
    }

    nonisolated enum Order: Equatable, Sendable { case play, pause, next, back, seek(Double), volume(Double), shuffle(Bool), song([String]) }

    /// Something that plays music. A real app, or a pretend one while testing.
    nonisolated protocol Player: Sendable {
        var app: Remote.App { get }
        /// `ask` lets macOS ask you for permission, if it hasn't yet.
        func access(ask: Bool) async -> Remote.Access
        func read() async -> Status?
        func order(_ order: Order) async throws
        func open() async -> Bool
    }

    private(set) var status = Status()
    private(set) var player: (any Player)?
    /// You said no when macOS asked.
    private(set) var isDenied = false
    /// It may read and press buttons.
    private(set) var isAllowed = false
    /// Waiting for the app to answer, or for you.
    private(set) var isBusy = false

    private var now = 0.0, heardAt = 0.0, askedAt = -10.0, held: Double?, heldVolume: Double?, isReading = false, turn = 0
    private var listeners: [any NSObjectProtocol] = []

    var onSong: (_ old: Song?, _ new: Song?) -> Void = { _, _ in }
    var onPlaying: (Bool) -> Void = { _ in }

    /// There's something to play music with.
    var isThere: Bool { player != nil }
    var song: Song? { status.song }
    var isPlaying: Bool { status.isPlaying && status.song != nil }

    /// Where in the song it is, in seconds. In between it counts along by itself.
    var position: Double {
        if let held { return held }
        let p = status.position + (status.isPlaying ? now - heardAt : 0), all = status.song?.seconds ?? 0
        return all > 0 ? min(p, all) : p
    }
    var part: Double { let all = status.song?.seconds ?? 0; return all > 0 ? clamp(position / all) : 0 }
    var volume: Double { heldVolume ?? status.volume }

    /// Finds the music app. It doesn't touch it yet, so macOS has nothing to ask.
    func find() {
        guard player == nil else { return }
        let all = Remote.App.allCases.map { RealPlayer(remote: Remote(app: $0)) }.filter(\.remote.isInstalled)
        // The one that's open goes first, and Spotify before Music.
        use(all.first(where: \.remote.isRunning) ?? all.first)
        // Both tell everyone when a song starts or stops. Nobody has to give permission for that.
        for (app, name) in [(Remote.App.spotify, "com.spotify.client.PlaybackStateChanged"), (.music, "com.apple.Music.playerInfo")] {
            listeners.append(DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] note in
                let news = News(note.userInfo ?? [:], app)
                MainActor.assumeIsolated { self?.heard(news, app) }
            })
        }
    }

    func use(_ player: (any Player)?) {
        self.player = player
        isAllowed = false; isDenied = false
        guard let player else { return }
        Task { if await player.access(ask: false) == .allowed { isAllowed = true; await read() } }
    }

    // MARK: Listening

    private nonisolated struct News: Sendable {
        var song: Song?, isPlaying: Bool, position: Double?
        init(_ info: [AnyHashable: Any], _ app: Remote.App) {
            isPlaying = info["Player State"] as? String == "Playing"
            position = info["Playback Position"] as? Double
            guard let name = info["Name"] as? String else { return }
            let length = (info["Duration"] as? Double ?? info["Total Time"] as? Double ?? 0) / 1000
            song = Song(title: name, artist: info["Artist"] as? String ?? "", album: info["Album"] as? String ?? "", seconds: length, ids: (info["Track ID"] as? String).map { [$0.replacingOccurrences(of: "spotify:track:", with: "")] } ?? [])
        }
    }

    private func heard(_ news: News, _ app: Remote.App) {
        // The other app started playing? Then the card is about that one.
        if app != player?.app { guard news.isPlaying else { return }; use(RealPlayer(remote: Remote(app: app))) }
        if isAllowed { Task { await read() } } else {
            var s = status
            s.isPlaying = news.isPlaying
            if let song = news.song { s.song = song }
            if let p = news.position { s.position = p }
            take(s)
        }
    }

    private func read() async {
        guard let player, !isReading else { return }
        isReading = true
        let mine = turn, new = await player.read()
        isReading = false
        askedAt = now
        // If you pressed something in the meantime, this is old news.
        if let new, mine == turn { take(new) }
    }

    private func take(_ new: Status) {
        let old = status
        status = new
        // The same song, but told in fewer words.
        if let a = old.song, var b = new.song, a.isSame(as: b) { b.cover = b.cover ?? a.cover; status.song = b }
        heardAt = now
        if (old.song == nil) != (new.song == nil) || (old.song.map { a in new.song.map { !a.isSame(as: $0) } ?? true } ?? false) { onSong(old.song, status.song) }
        if old.isPlaying != new.isPlaying { onPlaying(new.isPlaying) }
    }

    /// Checks every now and then, more often while something plays.
    func step(_ dt: Double, isWatched: Bool) {
        now += dt
        guard isAllowed, isWatched, now - askedAt > (status.isPlaying ? 2 : 6) else { return }
        askedAt = now
        Task { await read() }
    }

    // MARK: The buttons

    /// You want something. The first time, macOS asks if that's all right.
    func tell(_ order: Order) {
        guard let player else { return }
        turn += 1
        let mine = turn
        // It shows right away, and the app catches up.
        var guess = status
        switch order {
        case .play: guess.isPlaying = true
        case .pause: guess.isPlaying = false; guess.position = position
        case .seek(let s): guess.position = s
        case .volume(let v): guess.volume = v
        case .shuffle(let on): guess.isShuffling = on
        case .next, .back, .song: break
        }
        if guess != status, status.song != nil || order != .play { take(guess) }
        isBusy = true
        Task {
            defer { if mine == turn { isBusy = false } }
            guard await getAccess(player) else { return }
            try? await player.order(order)
            // Right after, it still tells you about the last song.
            for wait in [140, 350, 700] {
                try? await Task.sleep(for: .milliseconds(wait))
                guard mine == turn else { return }
                await read()
            }
        }
    }

    /// Plays a song by the names Spotify has for it. False if none of them does it.
    func play(_ song: Song) async -> Bool {
        guard let player else { return false }
        turn += 1
        let mine = turn
        isBusy = true
        defer { if mine == turn { isBusy = false } }
        guard await getAccess(player) else { return false }
        for id in song.ids.prefix(4) {
            guard (try? await player.order(.song([id]))) != nil else { return false }
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(250))
                guard mine == turn else { return true }
                // Not every one can be played everywhere. If nothing starts, it tries the next.
                if let s = await player.read(), s.isPlaying, let playing = s.song, playing.ids.contains(id) || playing.isSame(as: song) { if mine == turn { take(s) }; return true }
            }
        }
        return false
    }

    private func getAccess(_ player: any Player) async -> Bool {
        if isAllowed { return true }
        guard await player.open() else { return false }
        let answer = await player.access(ask: true)
        isDenied = answer == .denied
        isAllowed = answer == .allowed
        return isAllowed
    }

    /// Opens the page of the music app where you can find it.
    func search(_ song: Song) {
        var u = URLComponents()
        u.scheme = "spotify"
        u.path = "search:" + song.title + " " + song.artist
        if player is RealPlayer, let url = u.url { NSWorkspace.shared.open(url) }
    }

    /// While you drag, it shows where you are. The app only hears about it when you let go.
    func hold(_ seconds: Double?) { held = seconds }
    func holdVolume(_ v: Double?) { heldVolume = v }
}

/// Spotify or Music, the real ones.
nonisolated struct RealPlayer: Jukebox.Player {
    let remote: Remote
    nonisolated var app: Remote.App { remote.app }
    private static let line = DispatchQueue(label: "phota.music", qos: .userInitiated)

    /// Everything goes one at a time, and never on the main thread: the other app may take a moment.
    private func quietly<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T { await withCheckedContinuation { c in RealPlayer.line.async { c.resume(returning: work()) } } }

    func access(ask: Bool) async -> Remote.Access { await quietly { remote.access(ask: ask) } }

    /// Opens the app in the background, if it isn't open yet.
    func open() async -> Bool {
        if remote.isRunning { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.rawValue) else { return false }
        let how = NSWorkspace.OpenConfiguration()
        how.activates = false; how.hides = true
        guard (try? await NSWorkspace.shared.openApplication(at: url, configuration: how)) != nil else { return false }
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(250))
            if remote.isRunning, await access(ask: false) != .closed { try? await Task.sleep(for: .milliseconds(1200)); return true }
        }
        return false
    }

    func read() async -> Jukebox.Status? {
        // Asking an app that isn't open would open it.
        guard remote.isRunning else { return Jukebox.Status() }
        return await quietly {
            guard let state = try? remote.get("pPlS") else { return nil }
            var s = Jukebox.Status()
            s.isPlaying = [state.enumCodeValue, state.typeCodeValue].contains(Remote.code("kPSP"))
            s.volume = (try? remote.get("pVol")).map { Double($0.int32Value) } ?? 50
            guard let title = (try? remote.get("pTrk", "pnam"))?.stringValue, !title.isEmpty else { return s }
            s.position = (try? remote.get("pPos"))?.doubleValue ?? 0
            var song = Song(title: title, artist: (try? remote.get("pTrk", "pArt"))?.stringValue ?? "", album: (try? remote.get("pTrk", "pAlb"))?.stringValue ?? "")
            let length = (try? remote.get("pTrk", "pDur"))?.doubleValue ?? 0
            if app == .spotify {
                // Spotify says it counts in seconds, but these are thousandths.
                song.seconds = length > 20_000 ? length / 1000 : length
                song.ids = (try? remote.get("pTrk", "ID  "))?.stringValue.map { [$0.replacingOccurrences(of: "spotify:track:", with: "")] } ?? []
                song.cover = (try? remote.get("pTrk", "aUrl"))?.stringValue.flatMap { URL(string: $0.replacingOccurrences(of: "http://", with: "https://")) }
                s.isShuffling = (try? remote.get("pShu"))?.booleanValue ?? false
            } else {
                song.seconds = length
                s.isShuffling = (try? remote.get("pShE"))?.booleanValue ?? false
            }
            s.song = song
            return s
        }
    }

    func order(_ order: Jukebox.Order) async throws {
        try await quietly { Result { try obey(order) } }.get()
    }

    private func obey(_ order: Jukebox.Order) throws {
        switch order {
        case .play: try remote.tell("Play")
        case .pause: try remote.tell("Paus")
        case .next: try remote.tell("Next")
        case .back:
            // Later in a song, this would only start it over. You asked for the one before.
            if let at = try? remote.get("pPos").doubleValue, at > 3 { try? remote.set("pPos", to: NSAppleEventDescriptor(double: 0)) }
            try remote.tell("Prev")
        case .seek(let s): try remote.set("pPos", to: NSAppleEventDescriptor(double: s))
        case .volume(let v): try remote.set("pVol", to: NSAppleEventDescriptor(int32: Int32(v.rounded())))
        case .shuffle(let on): try remote.set(app == .spotify ? "pShu" : "pShE", to: NSAppleEventDescriptor(boolean: on))
        case .song(let ids): if app == .spotify, let id = ids.first { try remote.tell("PCtx", NSAppleEventDescriptor(string: "spotify:track:" + id)) }
        }
    }
}

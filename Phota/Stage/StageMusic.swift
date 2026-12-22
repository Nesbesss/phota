import AppKit
import simd

/// The part of the show that's about music: the record player, finding songs, and the frog who loves it.
extension Stage {
    /// Changing a record: the frog's tongue takes the old one, and it spits out the new one.
    struct Show { var start: Double, song: Song, next: Deck.Record? = nil, isTaken = false, isEaten = false, spat: Double? = nil }

    private static let tempo = 1.9
    static var pretendRecords: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "music")
        #else
        return nil
        #endif
    }

    /// Where the record player stands if you haven't moved it.
    var usualDeck: CGPoint { CGPoint(x: (size.width / 2).rounded(), y: ((menu.bottom + perch.y - 60) / 2).rounded()) }
    var deckPlace: CGPoint { desk.place("music", usual: usualDeck, size: Deck.size) }

    func setUpMusic() {
        box.onSong = { [unowned self] _, new in heard(new) }
        box.onPlaying = { [unowned self] isOn in if isOn, scene == .menu || scene == .songs { isSent = false } }
        deck.onLand = { [unowned self] in sounds.needle() }
        #if DEBUG
        if let folder = Stage.pretendRecords {
            let n = UserDefaults.standard.string(forKey: "playing").flatMap(Int.init)
            return box.use(PretendPlayer(folder: folder, playing: n, needsAsking: UserDefaults.standard.string(forKey: "asks") != nil, saysNo: UserDefaults.standard.string(forKey: "asks") == "no"))
        }
        // Without a window nobody can see it, so leave the real one alone.
        if UserDefaults.standard.string(forKey: "film") != nil { return }
        #endif
        box.find()
    }

    // MARK: Records

    /// There's another song on.
    private func heard(_ song: Song?) {
        guard let song else { return }
        frog.tune = song.title.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 }
        if show == nil, let r = deck.record, r.song.isSame(as: song) {
            // The same one, but now we know what it looks like.
            if !r.hasCover, let url = song.cover { Task { if let c = await SongSearch.cover(url), deck.record?.song.isSame(as: song) == true { deck.dress(c.value) } } }
            return
        }
        if let s = show, s.song.isSame(as: song) { return }
        let isSeen = (scene == .menu || scene == .songs) && deck.isOpen && !calm && since > 1
        if isSeen {
            if show == nil {
                show = Show(start: now, song: song)
                if deck.record != nil, !deck.isEmpty { frog.snatch(side: clamp((deck.hub.x - frog.ground.x) / 160, -1, 1)) } else { show!.isTaken = true; show!.isEaten = true; show!.start = now - 0.7 }
            } else { show!.song = song; show!.next = nil }
        } else if scene == .wall { notice = ("\(song.title.lowercased())", now + 3.5) }
        Task {
            let cover = song.cover == nil ? nil : await SongSearch.cover(song.cover!)
            let r = Deck.Record(song, cover: cover?.value)
            if show?.song == song { show!.next = r } else if show == nil, box.song?.isSame(as: song) != false { deck.put(r) }
        }
    }

    private func change() {
        guard var s = show else { return }
        let t = now - s.start, b = Frog.Beat.snatch
        if !s.isTaken, t > b.pull / 1000 { s.isTaken = true; deck.take(); deck.knock(-50) }
        if !s.isEaten, t > b.home / 1000 {
            s.isEaten = true
            frog.play(.gulp); sounds.gulp(4)
            frog.fat.response = 0.3; frog.fat.damping = 0.6; frog.fat.goal = 0.45
        }
        if s.isEaten, s.spat == nil, t > 0.95, s.next != nil || t > 3 { s.spat = now; frog.play(.spit); frog.fat.goal = 0 }
        if let spat = s.spat, now - spat > 0.13 {
            deck.put(s.next ?? Deck.Record(s.song), from: frog.mouth(), side: 26)
            show = nil
            return
        }
        show = s
    }

    /// True if something about the music changed on the screen.
    func music(_ dt: Double) -> Bool {
        box.step(dt, isWatched: true)
        if now > isQuietAt { isQuietAt = .infinity; let v = box.volume.rounded(); box.holdVolume(nil); box.tell(.volume(v)) }
        change()
        let isOnStage = scene == .menu || scene == .songs, isDancing = box.isPlaying && show == nil && !deck.isLanding && !calm
        frog.groove.goal = isDancing && (isOnStage || (scene == .wall && preview.item == nil)) && grip?.thing != .part(.record) ? 1 : 0
        let beat = Int(frog.beat)
        if box.isPlaying { frog.beat += dt * Stage.tempo }
        // Headphones on when there's music, or when it's listening for some.
        let wantsPhones: Double = heard != nil || box.isPlaying || scene == .songs || isLooking4Songs ? 1 : 0
        if frog.phones.goal != wantsPhones, [.menu, .songs, .wall].contains(scene) || heard != nil || scene == .talk && !box.isPlaying { frog.phones.goal = wantsPhones; if isOnStage { sounds.phones(wantsPhones == 1) } }
        sounds.isBehindMusic = box.isPlaying
        let isScratching = grip.map { $0.thing == .part(.record) && $0.isMoving } ?? false
        if isScratching { coolUntil = now + 1.6 }
        frog.shades.goal = now < coolUntil || (box.isPlaying && box.volume > 88 && isOnStage) ? 1 : 0
        frog.hand = isScratching && seat == .deck ? pointer.map { p in
            // It can't reach further than the edge of the record.
            let h = deck.hub, d = SIMD2(p.x - h.x, p.y - h.y), far = simd_length(d), k = min(1, 52 / max(1, far))
            return CGPoint(x: h.x + d.x * k, y: h.y + d.y * k)
        } : nil
        if isDancing, isOnStage, Int(frog.beat) != beat, frog.groove.value > 0.4 {
            let ink = deck.record?.ink ?? Style.inks[1]
            if frog.isSinging { notes.add(at: frog.mouth(), Int(frog.beat) % 2 == 0 ? Style.paper : ink) } else if Int(frog.beat) % 2 == 0 { notes.add(at: CGPoint(x: deck.hub.x, y: deck.frame.minY + 4), Int(frog.beat) % 4 == 0 ? Style.paper : ink) }
        }
        notes.step(dt)
        let holding: Deck.Part? = if case .part(let p) = grip?.thing { p } else { nil }
        let isAsking = box.isBusy && !box.isAllowed
        let hasChanged = deck.step(dt, box, pointer: grip == nil || holding != nil ? pointer : nil, holding: holding, note: box.isDenied ? ("not allowed", "click to fix") : isAsking && box.song == nil ? ("one moment", "macos asks you") : nil)
        return songs.step(dt) || hasChanged || notes.isBusy || show != nil
    }

    /// What the label says about the part of the record player you point at.
    var deckTip: String? {
        guard scene == .menu, let part = deck.hovered else { return nil }
        if box.isDenied { return "macos said no" }
        switch part {
        case .record: return box.isPlaying ? "scratch me" : box.song == nil ? "no record yet" : "play"
        case .back: return "previous song"
        case .play: return box.isPlaying ? "pause" : "play"
        case .next: return "next song"
        case .bar: return "anywhere in the song"
        case .volume: return "volume \(Int(box.volume.rounded()))"
        case .words, .body: return "find a song"
        }
    }

    // MARK: Buttons

    func press(_ part: Deck.Part) {
        guard !box.isDenied else { return openSettings() }
        sounds.button()
        switch part {
        case .play, .record: box.tell(box.isPlaying ? .pause : .play)
        case .next: box.tell(.next)
        case .back: box.tell(.back)
        case .words, .body: ask("play ")
        case .bar, .volume: break
        }
    }

    /// You said no before. Only you can change that.
    private func openSettings() { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") { NSWorkspace.shared.open(url) } }

    func setVolume(by step: Double) { box.tell(.volume(clamp(box.volume + step, 0, 100))); notice = ("volume \(Int(box.volume.rounded()))", now + 1.4); sounds.loudness(box.volume) }

    /// Two fingers up over the record player: louder. The music app hears about it when you stop.
    func turnVolume(_ d: Double) {
        guard !box.isDenied, box.isThere, let pointer, deck.contains(pointer) else { return }
        let last = Int(box.volume / 5)
        box.holdVolume(clamp(box.volume + d * 0.25, 0, 100))
        isQuietAt = now + 0.16
        if Int(box.volume / 5) != last { sounds.loudness(box.volume) }
    }

    // MARK: Finding songs

    /// Your words are about music. Songs come out of the frog instead of photos.
    func tune(_ wish: Wish, _ text: String, now isNow: Bool) {
        typed = text
        asking?.cancel()
        enterSongs()
        guard case .find(let words) = wish else {
            isLooking4Songs = false; frog.stop(.listen)
            foundFor = nil; songs.close()
            hint = "return: " + wish.promise
            if isNow { obey(wish) }
            return
        }
        // The song that was found for these words, or the one you point at.
        if isNow, foundFor == words, !songs.covers.isEmpty { return pick(songs.selected ?? 0) }
        if foundFor == words { return }
        guard words.count > 1 else { hint = "a song"; foundFor = nil; songs.close(); isLooking4Songs = false; frog.stop(.listen); return }
        isEager = isNow
        hint = "listening"
        if !isLooking4Songs { isLooking4Songs = true; frog.play(.listen) }
        asking = Task {
            if !isNow { try? await Task.sleep(for: .milliseconds(480)) }
            guard !Task.isCancelled else { return }
            var found: [Song] = [], problem = ""
            do { found = try await SongSearch.look(words) } catch SongSearch.Problem.offline { problem = "no internet" } catch SongSearch.Problem.busy { problem = "try again in a moment" } catch { problem = Task.isCancelled ? "" : "something went wrong" }
            guard !Task.isCancelled, scene == .songs else { return }
            isLooking4Songs = false; frog.stop(.listen)
            foundFor = problem.isEmpty ? words : nil
            if found.isEmpty { songs.close(); hint = problem.isEmpty ? "never heard of it" : problem; frog.play(.no); return }
            hint = "return: play"
            frog.play(.spit)
            songs.open(found, from: frog.mouth())
            sounds.cards(found.count)
            say("\(found.count) songs. The first one is \(found[0].title) by \(found[0].artist)")
            if isEager { try? await Task.sleep(for: .milliseconds(900)); if !Task.isCancelled, scene == .songs, foundFor == words { pick(songs.selected ?? 0) } }
        }
    }

    private func enterSongs() {
        guard scene != .songs else { return }
        menu.close(); book.close(); cog.close()
        if !wall.isEmpty { wall.arrange([], in: area, scale: scale, wanted: nil) }
        if !deck.isOpen { deck.open(at: deckPlace) }
        go(.songs)
        songs.resize(size, middle: menu.row)
        label.place(nest, size: Style.perch.text, animated: !calm)
        goTo(.label)
    }

    /// It was about photos after all.
    func leaveSongs() {
        isLooking4Songs = false; frog.stop(.listen)
        foundFor = nil
        songs.close(); deck.close()
    }

    /// The cover flies to the turntable and becomes a record.
    func pick(_ n: Int) {
        guard songs.covers.indices.contains(n) else { return }
        let c = songs.covers[n], f = songs.frame(n)
        // Nobody knows what Spotify calls it. Then Spotify has to look for it, and you press play there.
        if c.song.ids.isEmpty {
            box.search(c.song)
            notice = ("press play in spotify", now + 6)
            typed = ""; asking?.cancel()
            sounds.choose(n, 6)
            leaveSongsQuietly()
            return showMenu()
        }
        asking?.cancel()
        isLooking4Songs = false; frog.stop(.listen)
        foundFor = nil; typed = ""
        show = nil
        deck.put(Deck.Record(c.song, cover: c.image), from: CGPoint(x: f.midX, y: f.midY), side: f.width, isSquare: true)
        songs.close(chosen: n)
        sounds.choose(n, 6)
        say("\(c.song.title) by \(c.song.artist)")
        isSent = false
        goTo(.deck)
        frog.tune = c.song.title.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 }
        Task {
            let isOn = await box.play(c.song)
            if !isOn { notice = (box.isDenied ? "macos said no" : "that one won't play", now + 4); frog.play(.no) }
        }
        backAt = now + 0.75
    }

    /// For Froggy agent: the record goes on the turntable, and it plays.
    func play(_ song: Song) async -> Bool {
        let cover = song.cover == nil ? nil : await SongSearch.cover(song.cover!)
        show = nil
        if scene == .menu {
            deck.put(Deck.Record(song, cover: cover?.value), from: frog.mouth(), side: 26)
            isSent = false
            goTo(.deck)
        }
        frog.tune = song.title.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 9973 }
        return await box.play(song)
    }

    private func obey(_ wish: Wish) {
        switch wish {
        case .find: return
        case .play: box.tell(.play)
        case .pause: box.tell(.pause)
        case .next: box.tell(.next)
        case .back: box.tell(.back)
        case .louder: setVolume(by: 15)
        case .softer: setVolume(by: -15)
        case .volume(let v): box.tell(.volume(v)); notice = ("volume \(Int(v))", now + 1.4)
        case .shuffle: box.tell(.shuffle(!box.status.isShuffling)); notice = (box.status.isShuffling ? "shuffle on" : "shuffle off", now + 1.6)
        case .what: notice = (box.song.map { "\($0.title.lowercased())" } ?? "it's quiet here", now + 4); if let s = box.song { say("\(s.title) by \(s.artist)") }
        }
        sounds.button()
        typed = ""
        showMenu()
    }

    // MARK: Drawing

    func drawMusic(_ pen: Renderer.Pen) {
        deck.draw(pen)
        songs.draw(pen, pictures)
    }

    /// The tongue with a record on it, and the arm that scratches.
    func drawLimbs(_ pen: Renderer.Pen) {
        if frog.isPlaying(.snatch), frog.tongue > 0.01 {
            let m = frog.mouth(), h = deck.hub, k = frog.tongue, tip = CGPoint(x: mix(m.x, h.x, k), y: mix(m.y, h.y, k))
            pen.quads(pictures) { Limb.write(to: $0, from: SIMD2(m.x, m.y), to: SIMD2(tip.x, tip.y), frog: frog, color: Style.tongue) }
            if show?.isTaken == true { deck.drawTaken(pen, at: tip, size: 0.18 + 0.82 * k) }
        }
        if let hand = frog.hand {
            let pose = frog.pose(), from = frog.screen(CGPoint(x: -7, y: -4), pose)
            pen.quads(pictures) { Limb.write(to: $0, from: SIMD2(from.x, from.y), to: SIMD2(hand.x, hand.y), frog: frog, color: frog.art.skin) }
        }
    }
}

extension SongSearch {
    /// Finds songs, or pretends to while testing.
    @MainActor static func look(_ words: String) async throws -> [Song] {
        #if DEBUG
        if let folder = Stage.pretendRecords { return await PretendPlayer.find(words, folder) }
        #endif
        return try await find(words)
    }
}

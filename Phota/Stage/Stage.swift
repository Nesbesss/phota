import AppKit
import Metal

/// The whole show. It decides what happens when, passes on what you do, and knows nothing about windows.
final class Stage {
    enum Scene { case enter, home, hunt, inhale, hold, burst, trance, wake, arrive, menu, songs, talk, wall, leave, nothing, setup }

    private(set) var scene = Scene.enter
    /// Seconds in this scene.
    private(set) var since = 0.0
    private(set) var now = 0.0

    let library = Library(), pictures: Pictures, renderer: Renderer, brain = Brain()
    let wall = Wall(), frog: Frog, label = Label(), flies = Flies(), trance = Trance(), desk: Desk, menu: Menu, preview: Preview, reel: Reel
    let sounds = Sounds()
    let box = Jukebox(), deck = Deck(), songs: Songs, notes = Notes()
    /// Froggy agent, the paper it talks on, and its notebook.
    let froggy = Froggy(), paper: Paper, book = Book(), hat = TopHat(), cog = Cog()
    let talk = Talk()
    /// The first time you're here.
    let setup = Setup()
    private var huntsAt: Double?
    private var frogCanvas = FrogArt.canvas
    private let backdrop = Backdrop()
    private let medium = Shelf(.medium, count: 1024), large = Shelf(.large, count: 192)

    /// Where to look, and whether to ask for the Photos library.
    var folders = Library.everywhere, withPhotos = true
    /// Reduce Motion: nothing flies, things simply appear.
    var calm = false { didSet { frog.calm = calm; backdrop.calm = calm; wall.calm = calm; preview.calm = calm; menu.calm = calm; desk.calm = calm; deck.calm = calm; songs.calm = calm; paper.calm = calm; book.calm = calm; hat.calm = calm; cog.calm = calm; froggy.shelf.calm = calm } }

    private(set) var size = CGSize(width: 1280, height: 800), scale = 2.0
    private struct Look { var aspect: Float = 1, average: UInt32 = 0, ink = 0 }
    private var looks: [Look] = []
    private(set) var pointer: CGPoint?
    private(set) var everything: [Int] = []
    /// What it holds up, what it turned into pixels, and what it wants to eat.
    let memories = Memories(), studio = Studio(), dinner = Dinner()
    /// What's on the wall when you're not asking for anything. If you asked on the main menu, that's nothing.
    enum Base { case everything, album(name: String, list: [Int]), nothing }
    var base = Base.everything
    var typed = "", asking: Task<Void, Never>?
    private var answers: Int?, search: Search?
    /// What the main menu shows, and how often Phota was opened before.
    private var picked: Highlights.Picked?, turn = 0
    /// Where the frog sits, where it wants to go, and since when.
    enum Spot: Equatable { case label, card(Int), deck, cover(Int), pin(Int) }
    private(set) var seat = Spot.label
    private var wish = Spot.label, chosen = 0.0, isPointing = false
    /// What you have in your hand. Until it moves, it may still be a click.
    struct Grip {
        enum Thing: Equatable { case strip, card(Int), deck, part(Deck.Part), frog, label, book, hat, cog, reset, pin(Int) }
        var thing: Thing, start: CGPoint, offset: CGSize, isMoving = false, angle = 0.0
    }
    private(set) var grip: Grip?
    /// A card on its way to the main menu, and where it comes from.
    var coming: (card: Card, from: CGPoint)?
    /// You put the frog somewhere yourself, so it stays there until there's new music.
    var isSent = false
    /// Music: changing a record, looking for songs, and what the frog has to say about it.
    var show: Show?, isLooking4Songs = false, isEager = false, foundFor: String?, hint = "", coolUntil = 0.0, backAt = Double.infinity, isQuietAt = Double.infinity
    /// It has everything from last time back. And the scan that looks for what's new since then.
    private var isRestored = false, isLooking = false, hasLooked = false
    private var themes: Themes?
    /// How many photos the brain hasn't seen yet, how many of those it has done, and whether that's nearly all of them.
    private var toStudy = 0, studied = 0, isNew = false
    /// The last photos it studied, and its words for them.
    private var dreamt: [(item: Int, word: Int?)] = []
    /// The size of the tiles, if you picked one. Otherwise everything fits on the screen.
    private var wanted: Double?
    private var eaten = 0, lastStrike = 0.0, lastHatch = 0.0, bait: [Int] = [], tasted = 0, tastedFrom: [String: Int] = [:], sorted = 0.0, isSorting = false, isSorted = false
    private var dates: (item: Int, text: String)?, names: (item: Int, text: String)?, lengths: (item: Int, text: String)?
    /// The frog is on the time line of a video. You may be holding it, and the last thing it passed.
    private var isRiding = false, passed = -1, scrubbed: Double?
    private var isCarried: Bool { grip?.thing == .strip }
    /// Something to tell you, for a moment.
    var notice: (text: String, until: Double)?
    /// Since when the news is on its label.
    var newsAt = 0.0
    private var watched: Int?, hurried: Set<Int> = [], looked = 0.0
    /// Files that can't be shown, and how many of those have left the wall.
    private var broken: Set<Int> = [], gone = 0, swept = 0.0
    private var isStale = true
    /// The shortest dream, in seconds.
    private static let dream = 11.0
    /// Something moves that has to look smooth. The frog's own little moves don't need every frame of the screen.
    private(set) var isLively = true

    /// Someone holds the key and talks: what it hears, how loud, and what its throat does.
    var heard: (words: String, bars: [Int], voice: Double)?
    /// Things to do as soon as the show has begun.
    private var wishes: [(at: Double, what: () -> Void)] = []
    private var isAwake = false

    /// `quietly` leaves your photos alone until someone needs them.
    init(renderer: Renderer, frog svg: Data, quietly: Bool = false) {
        self.renderer = renderer
        pictures = Pictures(device: renderer.device, photos: library.photos, brain: brain)
        Growth.begin(isKnown: Saved.isThere || Kept.store.bool(forKey: "met"))
        frog = Frog(art: FrogArt(svg: svg))
        preview = Preview(renderer: renderer, photos: library.photos)
        reel = Reel(device: renderer.device, photos: library.photos)
        songs = Songs(renderer: renderer)
        paper = Paper(renderer: renderer)
        desk = Desk(); menu = Menu(desk: desk)
        _ = Movie.moreKinds
        preview.items = { [unowned self] in library.items }
        preview.ink = { [unowned self] in $0 < looks.count ? looks[$0].ink : 0 }
        preview.aspect = { [unowned self] in library.items[$0].width > 0 ? library.items[$0].aspect : $0 < looks.count ? looks[$0].aspect : 1 }
        flies.picture = { [unowned self] in wall.hasPicture($0) ? (looks[$0].aspect, looks[$0].average) : nil }
        flies.onSwallow = { [unowned self] in swallowed() }
        frog.onLand = { [unowned self] in
            if scene == .setup { return landOnPond() }
            switch seat { case .card(let n): menu.knock(n); case .deck: deck.knock(110); case .cover(let n): songs.knock(n); case .label: label.knock(110); case .pin(let n): froggy.shelf.knock(n, 130) }
            if frog.hopHeight > 20 { sounds.land() }
        }
        frog.onMove = { [unowned self] in if $0 == .hop { sounds.hop(frog.hopHeight) } else { sounds.frog($0) } }
        // Once you're busy it keeps its voice down.
        frog.onCroak = { [unowned self] in if scene == .home { sounds.croak() } }
        trance.onSink = { [unowned self] in sounds.sink() }
        trance.onWord = { [unowned self] in sounds.word($0) }
        menu.hasPicture = { [unowned self] in wall.hasPicture($0) }
        menu.look = { [unowned self] in (looks[$0].aspect, looks[$0].average) }
        menu.isVideo = { [unowned self] in library.items[$0].isVideo }
        trance.name = { Theme.all[$0].name }
        trance.tile = { [unowned self] in wall.frame(of: $0) }
        trance.picture = { [unowned self] in wall.hasPicture($0) ? (looks[$0].aspect, looks[$0].average) : nil }
        if let new = Updater.arrived() { whenReady(in: 1.5) { [unowned self] in frog.play(.wake); sounds.tada(); mention("ta-da! i'm \(new.version) now", for: 8) } }
        Task { [brain] in themes = await Themes(brain) }
        setUpMusic()
        setUpFroggy()
        if Saved.isThere { scene = .arrive }
        if setup.startsByItself { scene = .setup }
        if !quietly { wake() }
    }

    /// Gets your photos ready.
    func wake() {
        guard !isAwake else { return }
        isAwake = true
        if Saved.isThere { Task { await restore() } }
    }

    /// While nobody looks, only the sound and the music go on.
    func idle(_ dt: Double) { sounds.step(dt); box.step(dt, isWatched: true) }

    func whenReady(in seconds: Double = 0, _ what: @escaping () -> Void) { wishes.append((now + seconds, what)) }

    // MARK: Places

    private var home: CGPoint { CGPoint(x: (size.width / 2).rounded(), y: (size.height / 2 + 15).rounded()) }
    /// On the main menu the frog lives wherever you put it.
    var nest: CGPoint { let c = desk.place("frog", usual: CGPoint(x: perch.x, y: perch.y - 16), size: CGSize(width: 90, height: 100)); return CGPoint(x: c.x, y: c.y + 16) }
    var perch: CGPoint { CGPoint(x: (size.width / 2).rounded(), y: size.height - 24 - Double(Label.height) * Style.perch.text) }
    var area: CGRect { CGRect(x: Style.margin, y: Style.margin, width: size.width - 2 * Style.margin, height: size.height - Style.margin - Style.below) }
    private var isHome: Bool { [.enter, .home, .hunt, .inhale, .hold, .nothing].contains(scene) || (scene == .burst && since < 1.35) || (scene == .trance && since < 1.6) }

    /// There are photos already, from this time or from last time.
    var hasPhotos: Bool { isRestored || !everything.isEmpty || Saved.isThere }

    func resize(_ size: CGSize, scale: Double) {
        guard size != self.size || scale != self.scale || !label.isPlaced else { return }
        let isFirst = !label.isPlaced
        self.size = size; self.scale = scale
        backdrop.resize(size)
        isStale = true
        label.room = size.width
        desk.resize(size)
        menu.height = box.isThere ? 0.36 : 0.44
        menu.floor = box.isThere ? perch.y - 60 - Deck.size.height - 56 : perch.y - 60
        trance.resize(size); menu.resize(size); songs.resize(size, middle: menu.row)
        if deck.isOpen { deck.move(to: deckPlace) }
        if book.isOpen { book.move(to: bookPlace) }
        if hat.isOpen { hat.move(to: hatPlace) }
        if cog.isOpen { cog.move(to: cogPlace) }
        setup.pond.resize(size)
        if scene == .menu { layCards() }
        paper.resize(size, anchor: paperSpot)
        if isFirst { getInPlace() } else {
            let spot = isHome ? home : scene == .menu || scene == .songs ? nest : perch
            grip = nil
            frog.place(at: scene == .setup ? setup.pond.rest : spot, size: isHome ? Style.home.frog : Style.perch.frog)
            label.place(spot, size: isHome ? Style.home.text : Style.perch.text, animated: false)
            seat = .label; wish = .label
        }
        if !wall.isEmpty { wall.arrange(wall.order, in: area, scale: scale, wanted: wanted) }
        preview.resize(size, scale)
    }

    /// Before the curtain: the frog waits on the left, and its label below the screen.
    private func getInPlace() {
        if scene == .setup { label.place(CGPoint(x: perch.x, y: size.height + 40), size: Style.perch.text, animated: false); setup.pond.resize(size); frog.place(at: CGPoint(x: -90, y: setup.pond.rest.y), size: Style.perch.frog); return beginSetup() }
        let isBack = scene == .arrive, (spot, frogSize, textSize) = isBack ? (nest, Style.perch.frog, Style.perch.text) : (home, Style.home.frog, Style.home.text)
        frog.place(at: CGPoint(x: -80, y: spot.y), size: frogSize)
        label.place(CGPoint(x: spot.x, y: calm ? spot.y : size.height + 40), size: textSize, animated: false)
    }

    func go(_ next: Scene) {
        scene = next; since = 0
        Console.now?.stop()
        if next != .menu { froggy.shelf.close() }
        if ![.wall, .talk].contains(next) { dinner.isOn = false; dinner.isAsking = false }
    }

    // MARK: The story

    /// Click the frog and it goes looking.
    func hunt() {
        guard scene == .home || scene == .enter || scene == .nothing else { return }
        frog.place(at: home, size: Style.home.frog)
        label.place(home, size: Style.home.text, animated: !calm)
        frog.hop(height: 46)
        frog.alert.goal = 1
        frog.fat.response = 0.4; frog.fat.damping = 0.55
        eaten = 0; lastStrike = 0; lastHatch = 0; bait = []; tasted = 0; tastedFrom = [:]; sorted = 0; isSorting = false; isSorted = false
        pictures.wait(true)
        library.start(folders, withPhotos: withPhotos)
        go(.hunt)
    }

    private func swallowed() {
        eaten += 1
        frog.play(.gulp)
        sounds.gulp(eaten)
        frog.fat.goal = 0.92 * (1 - exp(-Double(eaten) / 7))
        label.knock(24)
    }

    private func story(_ dt: Double) {
        since += dt
        if setup.isWanted, since > 0.5, [.menu, .songs, .wall, .talk, .home, .nothing].contains(scene), !froggy.isBusy { if preview.item == nil { return beginSetup() }; shut() }
        switch scene {
        case .enter:
            // The label comes up, and the frog hops in from the side.
            if calm { frog.place(at: home, size: Style.home.frog); go(.home); return }
            if passed(0.15, dt) { label.place(home, size: Style.home.text, animated: !calm) }
            if passed(0.35, dt) { frog.hop(to: CGPoint(x: size.width * 0.24, y: home.y), height: 150) }
            if passed(1.0, dt) { frog.hop(to: home, height: 190) }
            if since > 1.58 { go(.home) }

        case .home: if let t = huntsAt, now >= t { huntsAt = nil; hunt() }
        case .nothing: break
        case .setup: setupStory(dt)

        case .hunt:
            bringFlies()
            if frog.time(in: .strike) == nil, since > 0.9, since - lastStrike > 0.34, flies.hunt(with: frog) { lastStrike = since }
            guard library.isDone, since > (calm ? 0.6 : 2.8), calm || eaten >= 4 || since > 6 || library.found < 12 else { return }
            if library.found == 0 { flies.clear(); frog.alert.goal = 0; frog.play(.no); return go(.nothing) }
            guard isSorted else { return settle() }
            if calm { land(); return }
            frog.play(.inhale)
            sounds.inhale(1.02)
            frog.fat.response = 0.8; frog.fat.damping = 0.8; frog.fat.goal = 1
            let ready = everything.filter(wall.hasPicture)
            flies.inhale(ready.isEmpty ? [] : (0..<240).map { ready[$0 * 97 % ready.count] }, into: frog.mouth(), screen: size, over: 1)
            go(.inhale)

        case .inhale where since > 1.02:
            frog.stop(.inhale); frog.play(.gulp)
            sounds.gulp()
            label.knock(40)
            go(.hold)

        case .hold:
            if passed(0.28, dt) { frog.play(.hold) }
            label.shake = since > 0.5 ? 1.4 * wave(since * 1000, 90) : 0
            if since > 1.05 {
                label.shake = 0
                frog.stop(.hold); frog.play(.burst)
                frog.fat.response = 0.9; frog.fat.damping = 1; frog.fat.goal = 0
                wall.arrange(everything, in: area, scale: scale, wanted: nil)
                go(.burst)
            }

        case .burst:
            if passed(0.07, dt) { wall.burst(from: frog.mouth(), over: 0.95, height: size.height) }
            if isNew, brain.isThere { if since > 1.6 { fallAsleep() } } else {
                if passed(1.35, dt) { land() }
                if since > 2 { go(.wall); say(label.spoken) }
            }

        case .trance:
            if passed(1.6, dt) { label.place(perch, size: Style.perch.text, animated: !calm) }
            // Even if there's little to study, a dream takes a moment.
            if studied >= toStudy, since > Stage.dream { trance.end(); sounds.wakeUp(); go(.wake) }

        case .wake:
            if passed(0.6, dt) {
                frog.stop(.trance); frog.play(.wake)
                frog.alert.goal = 1
                wall.dream.awake = 1
            }
            if passed(1.35, dt) { trance.stop(); frog.hop(to: perch, size: Style.perch.frog, height: 120) }
            if wall.dream.awake > 0 { wall.dream.awake += dt * (700 + wall.dream.awake * 3.2) }
            if since > 2.6 { wall.dream = .init(); frog.alert.goal = 0; go(.wall); say("Ask me anything") }

        case .arrive:
            // You've been here before. It hops in along the bottom, and has your photos with it.
            if calm { frog.place(at: nest, size: Style.perch.frog); if isReady { showMenu() }; return }
            if passed(0.05, dt) { label.place(nest, size: Style.perch.text, animated: true) }
            if passed(0.12, dt) { frog.hop(to: CGPoint(x: nest.x * 0.52, y: nest.y), height: 100) }
            if passed(0.74, dt) { frog.hop(to: nest, height: 150) }
            if since > 1.42, isReady { showMenu() }

        case .songs:
            roam()
            if now > backAt { backAt = .infinity; showMenu() }

        case .menu:
            roam()
            // Now that nothing moves anymore, see what's new.
            if since > 1.5, !hasLooked { lookAgain() }
            offerMemory()

        case .leave:
            if passed(0.6, dt) { frog.stop(.inhale); frog.play(.gulp); sounds.gulp() }
            if since > 0.84 { frog.fat.response = 0.5; frog.fat.damping = 1; frog.fat.goal = 0; showMenu() }

        default: break
        }
    }

    /// Everything from last time is back, or it was never gone.
    private var isReady: Bool { isRestored || !everything.isEmpty }

    /// Whatever is on the screen goes away.
    func clearDesk() {
        asking?.cancel(); grip = nil
        if froggy.isBusy { froggy.interrupt() }
        menu.close(); leaveSongsQuietly(); deck.close(); book.close(); hat.close(); cog.close()
        if paper.isOpen { paper.close() }
        if !wall.isEmpty { wall.arrange([], in: area, scale: scale, wanted: nil) }
        seat = .label; wish = .label; backAt = .infinity
    }

    /// After the pond: to the middle of the screen, or to the main menu.
    func leavePond(hunting: Bool) {
        guard hasPhotos else {
            go(.home)
            label.place(home, size: Style.home.text, animated: !calm)
            frog.hop(to: home, size: Style.home.frog, height: 130)
            if hunting { huntsAt = now + (calm ? 0 : 1) }
            return
        }
        // The way it always comes in, but it's here already.
        go(.arrive)
        label.place(nest, size: Style.perch.text, animated: !calm)
        if !calm { since = 0.7 }
    }

    /// True in the one step where the scene gets this old.
    func passed(_ t: Double, _ dt: Double) -> Bool { since >= t && since - dt < t }

    private func bringFlies() {
        guard !calm else { return }
        // Real photos make the best flies, and a few from every folder make the best mix. Ask for those right away.
        while tasted < library.items.count, bait.count < 90 {
            let item = library.items[tasted], folder = item.path.map { ($0 as NSString).deletingLastPathComponent } ?? "", many = tastedFrom[folder, default: 0]
            if !item.isVideo, min(item.width, item.height) >= 400 || tasted > 3000, many < 4 + tasted / 200 {
                tastedFrom[folder] = many + 1
                bait.append(tasted)
                pictures.fetch([.init(item: tasted, source: item)])
            }
            tasted += 1
        }
        let want = Int(min(16, 3 + since * 5))
        if flies.number < want, since - lastHatch > 0.09, let n = bait.indices.filter({ wall.hasPicture(bait[$0]) }).randomElement() {
            flies.add(bait.remove(at: n), around: frog, screen: size)
            lastHatch = since
        }
        // Meanwhile, start on the newest.
        if since - sorted > 0.6, library.found > 0, !library.isDone {
            sorted = since
            Task { let order = await library.newestFirst(); if scene == .hunt, !isSorting { fetchSmall(Array(order.prefix(3000))) } }
        }
    }

    /// What you're looking at can't wait its turn.
    private func hurry(around i: Int) {
        guard let slot = wall.slot(of: i) else { return }
        let columns = wall.layout.columns
        hurry((-5...5).flatMap { r in (-5...5).map { slot + r * columns + $0 } }.filter(wall.order.indices.contains).map { wall.order[$0] })
    }

    func hurry(_ list: [Int]) {
        pictures.fetch(list.filter { !wall.hasPicture($0) && hurried.insert($0).inserted }.map { .init(item: $0, source: library.items[$0]) })
    }

    private func fetchSmall(_ list: [Int]) {
        let items = library.items, missing = list.filter { !wall.hasPicture($0) && !broken.contains($0) }, pictures = pictures
        Task.detached { pictures.fetchLater(missing.map { Pictures.Job(item: $0, source: items[$0]) }) }
    }

    /// Everything that's missing: first the pictures that were read before, because those are there at once. Then the photos
    /// the brain has never seen, which get their picture at the same time.
    private func fetchEverything() async {
        let items = library.items, list = everything, pictures = pictures, brain = brain, shown = Set(list.filter(wall.hasPicture))
        toStudy = await Task.detached(priority: .userInitiated) {
            let new = brain.isThere ? list.filter { !pictures.memory.has(items[$0].key) } : [], isNew = Set(new)
            let quick = list.filter { !shown.contains($0) && (pictures.isSaved(items[$0].key) || !isNew.contains($0)) }
            pictures.fetchLater(quick.map { Pictures.Job(item: $0, source: items[$0]) } + new.map { Pictures.Job(item: $0, source: items[$0], isStudy: true) })
            return new.count
        }.value
        studied = 0
        isNew = toStudy > 0 && toStudy * 3 >= list.count
    }

    /// The scan is over: put everything in order, and get ready to find things.
    private func settle() {
        guard !isSorting else { return }
        isSorting = true
        hurried = []
        pictures.wait(false)
        Task {
            everything = await library.newestFirst().filter { !broken.contains($0) }
            gone = broken.count
            await fetchEverything()
            isSorted = true
            await getReady()
            await remember()
        }
    }

    // MARK: Next time

    /// Everything from last time is back before the frog has even landed.
    private func restore() async {
        guard let old = await Task.detached(priority: .userInitiated, operation: Saved.read).value else { if scene != .setup { scene = .enter; getInPlace() }; return }
        await library.restore(old.items, withPhotos: withPhotos)
        grow()
        everything = await library.newestFirst()
        (picked, turn) = (old.picked, old.turn + 1)
        hurry(Menu.wanted(cards()))
        isRestored = true
        await fetchEverything()
        await getReady()
        await findMemory()
    }

    /// Looks for new photos, without making a show of it.
    private func lookAgain() {
        hasLooked = true; isLooking = true
        library.start(folders, withPhotos: withPhotos, quietly: true)
    }

    private func catchUp() async {
        let fresh = await library.newestFirst().filter { !broken.contains($0) }, isNews = fresh != everything
        everything = fresh
        gone = broken.count
        await fetchEverything()
        if isNews {
            menu.recount(everything)
            if scene == .wall, typed.isEmpty, case .everything = base { wall.arrange(everything, in: area, scale: scale, wanted: wanted) }
        }
        await getReady()
        await remember()
    }

    /// Chooses the highlights, and keeps everything for next time. The first time you see them right away.
    private func remember() async {
        while studied < toStudy || !pictures.isDone { try? await Task.sleep(for: .milliseconds(200)) }
        // The window may be small now, but next time it opens on the whole screen.
        let screen = NSScreen.main?.frame.size ?? size, room = CGSize(width: max(size.width, screen.width), height: max(size.height, screen.height))
        let photos = library.photos, isFirst = picked == nil, turn = turn, items = library.items, order = everything, pictures = pictures, most = Menu.room(room)
        let highlights = Highlights(order: order, items: items, memory: pictures.memory, themes: themes) { item in
            guard let image = Decode.image(item, short: Brain.side, photos: photos) else { return nil }
            return await Beauty.judge(image)
        }
        let next = await Task.detached(priority: isFirst ? .userInitiated : .utility) {
            let picked = await highlights.pick(most: most, turn: turn)
            pictures.save()
            Saved(items: order.map { items[$0] }.filter { $0.path != nil }, picked: picked, turn: turn).write()
            return picked
        }.value
        if !memories.isUp { await findMemory() }
        guard isFirst else { return }
        picked = next
        hurry(Menu.wanted(cards()))
        if scene == .menu { showMenu() }
    }

    /// Reads all the names, so it can find things by those too.
    private func getReady() async {
        while themes == nil, brain.isThere { try? await Task.sleep(for: .milliseconds(100)) }
        let order = everything, items = library.items, brain = brain, memory = pictures.memory, usual = themes?.usual ?? []
        search = await Task.detached { Search(order, in: items, brain: brain, memory: memory, usual: usual) }.value
    }

    /// So many photos. The frog needs to close its eyes for a moment.
    private func fallAsleep() {
        wanted = nil; typed = ""
        frog.alert.goal = 0
        frog.play(.trance)
        trance.begin(from: frog.ground, size: frog.size, screen: size)
        sounds.fallAsleep()
        go(.trance)
    }

    /// The frog moves to its perch below the wall.
    private func land() {
        label.place(perch, size: Style.perch.text, animated: !calm)
        if calm {
            frog.place(at: perch, size: Style.perch.frog)
            wall.arrange(everything, in: area, scale: scale, wanted: nil)
            wall.appear()
            go(.wall)
        } else {
            frog.hop(to: perch, size: Style.perch.frog, height: 130)
        }
        frog.alert.goal = 0
        wanted = nil; typed = ""; base = .everything
    }

    // MARK: The main menu

    /// The cards to choose from, with everything that's still there.
    private func cards() -> [Menu.Card] {
        let here = Set(everything).subtracting(broken)
        func find(_ keys: [Key]) -> [Int] { keys.compactMap(library.number).filter(here.contains) }
        let chosen = (picked?.cards ?? [Highlight(kind: .everything, name: "everything")]).map { h in
            Menu.Card(kind: h.kind, name: h.name, cover: find(h.cover), all: h.kind == .everything ? everything : find(h.all))
        }
        return chosen.filter { !$0.all.isEmpty && ($0.kind == .everything || !$0.cover.isEmpty) }
    }

    /// Something else on the wall, that you can come back to.
    func rebase(_ name: String, _ list: [Int]) { base = .album(name: name, list: list) }

    /// These are gone, so they aren't in any list anymore. Or they came back.
    func forget(_ gone: Set<Int>) { broken.formUnion(gone); self.gone = broken.count; everything.removeAll(where: gone.contains); menu.recount(everything); reindex() }
    func recall(_ all: [Int]) { broken.subtract(all); gone = broken.count; everything = all; menu.recount(all); reindex() }
    private func reindex() { Task { await getReady() } }

    /// The frog takes the photos back, and spits out the cards.
    func leave() {
        typed = ""; answers = nil; wanted = nil
        asking?.cancel()
        if calm || wall.isEmpty { wall.arrange([], in: area, scale: scale, wanted: nil); return showMenu() }
        frog.play(.inhale)
        sounds.inhale(0.62)
        frog.fat.response = 0.5; frog.fat.damping = 0.8; frog.fat.goal = 0.8
        wall.swallow(at: frog.mouth())
        go(.leave)
    }

    func showMenu() {
        typed = ""; answers = nil; wanted = nil; backAt = .infinity
        // Nothing is chosen until you move the pointer.
        isPointing = false
        frog.alert.goal = 0
        if !wall.isEmpty, scene == .talk { wall.arrange([], in: area, scale: scale, wanted: nil) }
        frog.play(.spit)
        menu.height = box.isThere ? 0.36 : 0.44
        menu.floor = box.isThere ? perch.y - 60 - Deck.size.height - 56 : perch.y - 60
        menu.resize(size)
        menu.open(cards(), from: frog.mouth(), after: 0.12)
        if box.isThere, !deck.isOpen { deck.open(at: deckPlace) }
        if !book.isOpen { book.open(at: bookPlace) }
        layCards(after: 0.3)
        if !hat.isOpen, !froggy.tricks.all.isEmpty { hat.open(at: hatPlace) }
        if !cog.isOpen { cog.open(at: cogPlace) }
        label.place(nest, size: Style.perch.text, animated: !calm)
        if case .card = seat { seat = .label }
        if case .cover = seat { seat = .label }
        if case .pin = seat { seat = .label }
        sounds.cards(menu.cards.count)
        go(.menu)
        say("Main menu")
    }

    private func place(of spot: Spot, resting: Bool = false) -> CGPoint {
        switch spot {
        case .label: resting ? label.goal : label.middle
        case .card(let n): resting ? menu.restingSeat(n) : menu.seat(n)
        case .cover(let n): songs.covers.indices.contains(n) ? resting ? songs.restingSeat(n) : songs.seat(n) : label.middle
        case .deck: resting ? deck.restingSeat : deck.seat()
        case .pin(let n): froggy.shelf.seat(n, resting: resting) ?? (resting ? label.goal : label.middle)
        }
    }

    /// The frog hops to whatever you point at. With music on, it would rather dance on the record player.
    private func roam() {
        let isOnFrog = pointer.map(frog.contains) ?? false
        if isPointing, grip == nil {
            if scene == .menu {
                var over = pointer.flatMap { p in deck.contains(p) || desk.button.contains(p) || froggy.shelf.card(at: p) != nil ? nil : menu.card(at: p) }
                if isOnFrog { if case .card(let n) = seat { over = n } else { over = nil } }
                if over != menu.selected { menu.select(over); if let over { sounds.select(over) } }
            } else {
                var over = pointer.flatMap(songs.cover)
                if isOnFrog { if case .cover(let n) = seat { over = n } else { over = nil } }
                if over != songs.selected { songs.select(over); if let over { sounds.select(over) } }
            }
        }
        if grip?.thing == .frog, grip?.isMoving == true { return }
        frog.ride(place(of: seat))
        // It has its hands full, until you want something else.
        if memories.isUp { if menu.selected != nil, now - memories.since > 1.5 { putAway() } else { return } }
        if frog.isTurning { return }
        var next = Spot.label
        // On a card you made too, unless its head would stick out of the screen.
        let mine: Card? = if case .pin(let n) = seat { froggy.shelf.card(n) } else { nil }
        let pin = scene != .menu ? nil : froggy.shelf.over?.card ?? (isOnFrog || froggy.shelf.held === mine ? mine : nil), isTight = mine.map { froggy.shelf.frame($0).minY <= 66 } ?? false
        if let pin, froggy.shelf.frame(pin).minY > 66 { next = .pin(pin.number) } else if scene == .menu, let n = menu.selected { next = .card(n) } else if scene == .songs, let n = songs.selected { next = .cover(n) } else if deck.isOpen, scene == .menu || backAt < .infinity {
            let isOnDeck = pointer.map(deck.contains) ?? false
            if box.isPlaying && !isSent || show != nil || isOnDeck && !isOnFrog || seat == .deck && isOnFrog { next = .deck }
        }
        if next != wish { wish = next; chosen = now }
        // It finishes its hop before it goes somewhere else, and only goes back when you've really left.
        guard since > 0.8, next != seat, show == nil, now - chosen > (next == .label && !isTight ? 0.7 : 0.07), (frog.time(in: .hop) ?? .infinity) > Frog.Beat.hop.touch + 30 else { return }
        goTo(next)
    }

    func goTo(_ spot: Spot) {
        guard spot != seat || spot == .label else { return }
        seat = spot; wish = spot
        let to = place(of: spot, resting: true), up = max(0, frog.ground.y - to.y), far = abs(to.x - frog.ground.x)
        guard far > 3 || abs(to.y - frog.ground.y) > 3 else { return }
        frog.hop(to: to, size: Style.perch.frog, height: 70 + min(90, far * 0.12) + up * 0.16)
    }

    /// The photos of a card are dealt onto the wall.
    func choose(_ n: Int) {
        let card = menu.cards[n], from = menu.frame(n)
        base = card.kind == .everything ? .everything : .album(name: card.name, list: card.all)
        menu.close(from: n)
        wall.arrange(card.all, in: area, scale: scale, wanted: nil)
        if calm { wall.appear() } else { wall.deal(from: from, over: 0.45) }
        sounds.choose(n, card.all.count)
        deck.close(); book.close(); hat.close(); cog.close()
        backToPerch()
        go(.wall)
        say("\(card.name), \(card.all.count) photos")
    }

    func backToPerch() {
        label.place(perch, size: Style.perch.text, animated: !calm)
        if seat != .label || frog.isPlaying(.hop) || abs(frog.ground.x - perch.x) > 4 || abs(frog.ground.y - perch.y) > 30 { frog.hop(to: perch, size: Style.perch.frog, height: 60) }
        seat = .label; wish = .label
    }

    /// Everything goes back to where it was in the beginning.
    func putBack() {
        guard desk.isChanged else { return }
        desk.pressButton()
        desk.reset()
        isSent = false
        menu.settle()
        deck.move(to: deckPlace)
        book.move(to: bookPlace)
        layCards(afresh: true)
        if hat.isOpen { hat.move(to: hatPlace) }
        cog.move(to: cogPlace)
        label.place(nest, size: Style.perch.text, animated: !calm)
        sounds.reset()
        say("Everything is back in its place")
    }

    /// For Froggy agent: what it looks like, found right here. Nil if the photos aren't ready.
    func photos(_ words: String) async -> [Int]? {
        wake()
        // It may still be reading all the names.
        for _ in 0..<60 where search == nil && Saved.isThere { try? await Task.sleep(for: .milliseconds(200)) }
        guard let search else { return nil }
        Growth.did(.searched)
        return await search(words).filter { !broken.contains($0) }
    }

    // For the frog outside: what's behind a number.
    func path(_ i: Int) -> String? { library.items[i].path }
    func when(_ i: Int) -> String { Date(timeIntervalSinceReferenceDate: library.items[i].date).formatted(.dateTime.day().month(.abbreviated).year()).lowercased() }
    func picture(_ i: Int) async -> CGImage? {
        guard library.items.indices.contains(i) else { return nil }
        let item = library.items[i], photos = library.photos
        return await Task.detached(priority: .userInitiated) { Decode.image(item, longest: 480, photos: photos) }.value
    }

    func best(_ i: Int) async -> CGImage? { await picture(i) }

    /// Photos that were found outside get the whole wall.
    func showAll(_ found: [Int], called name: String) {
        if preview.item != nil { shut() }
        enterTalk()
        paper.close()
        show(found, called: name)
    }

    /// You tapped its key, but it's already here.
    func greet() { if scene == .setup { return tapInSetup() }; if canListen, scene != .talk { frog.play(.croak); sounds.croak(); if scene == .menu { notice = ("i'm right here", now + 2) } } }

    var canListen: Bool { [.menu, .songs, .wall, .talk].contains(scene) && preview.item == nil || scene == .setup && setup.step == .talk && paper.isOpen }

    /// What you said, as if you typed it and pressed return.
    func hear(_ words: String) {
        guard canListen else { return }
        if scene == .setup { return heardInSetup(words) }
        if !typed.isEmpty, scene == .talk { typed += " " + words; return }
        let plain = words.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .,!?"))
        if scene == .talk || trickHint(words) != nil || !(box.isThere && Wish(plain) != nil) && Stage.isForFrog(words) { if scene != .talk { ponder(words, now: true) } else { askFrog(words) }; return }
        if scene == .menu { menu.close(); book.close(); hat.close(); cog.close(); if !(box.isThere && Wish(plain) != nil) { turnToPhotos() }; base = .nothing; go(.wall) }
        ask(plain, now: true)
    }

    /// The frog spits photos onto the wall, with a name for all of them.
    func show(_ list: [Int], called name: String) {
        typed = ""; answers = nil; wanted = nil
        base = .album(name: name.lowercased(), list: list)
        go(.wall)
        wall.arrange(list, in: area, scale: scale, wanted: nil)
        if calm { wall.appear() } else { frog.play(.spit); wall.burst(from: frog.mouth(), over: 0.35, height: size.height * 0.8) }
        sounds.found(); sounds.shuffle(list.count)
    }

    /// Draw the next frame, even if nothing moves.
    func redraw() { isStale = true }

    // MARK: Time

    /// Makes room for everything that was found.
    func grow() {
        let count = library.items.count
        guard count > looks.count else { return }
        looks += Array(repeating: Look(), count: count - looks.count)
        wall.grow(to: count)
        pictures.reserve(count)
    }

    /// Moves everything on by a moment. True if the screen has to be drawn again.
    func step(_ dt: Double) -> Bool {
        now += dt
        sounds.step(dt)
        library.update()
        grow()
        if isLooking, library.isDone { isLooking = false; Task { await catchUp() } }
        for r in pictures.finished() {
            if r.size == .small {
                guard r.isThere else { broken.insert(r.item); continue }
                looks[r.item] = Look(aspect: r.aspect, average: r.average, ink: r.ink)
                wall.show(r.item, aspect: r.aspect, average: r.average, isVideo: library.items[r.item].isVideo)
            } else {
                (r.size == .medium ? medium : large).arrived(r, now: now)
                isStale = true
            }
        }

        for s in pictures.studied() {
            studied += 1
            let word = isNew || scene == .trance ? s.print.flatMap { themes?.word(for: $0) } : nil
            if scene == .trance, trance.isHungry { trance.saw(s.item, word) }
            if word != nil || dreamt.count < 12 { dreamt.append((s.item, word)); if dreamt.count > 48 { dreamt.removeFirst() } }
        }
        // With few photos, or on a fast Mac, it has seen everything before it sleeps. Then it dreams about what it saw.
        if scene == .trance, studied >= toStudy, !dreamt.isEmpty, trance.isHungry {
            let next = dreamt.removeFirst()
            dreamt.append(next)
            if !trance.isAbout(next.item) { trance.saw(next.item, next.word) }
        }

        story(dt)
        dream(dt)
        if !wishes.isEmpty, [.menu, .songs, .wall, .talk].contains(scene), since > 0.5 || scene != .menu { let due = wishes.filter { $0.at <= now }; wishes.removeAll { $0.at <= now }; for w in due { w.what() } }
        frog.voice = heard?.voice ?? 0

        ride()
        let hasMusic = music(dt), hasMemory = stepMemory(dt), hasFroggy = froggyStep(dt) || hasMemory
        // The video under the pointer comes alive, on the wall and on the main menu.
        let pointed = scene == .menu ? menu.selected.flatMap { menu.cover($0) } : scene == .wall && preview.item == nil && !wall.isScrolling ? wall.pointer.flatMap(wall.item) : nil
        reel.point(at: calm ? nil : pointed.flatMap { library.items[$0].isVideo && (scene == .menu || (wall.frame(of: $0)?.width ?? 0) > 44) ? $0 : nil })
        let hasPlayed = reel.step(dt) { [unowned self] in library.items[$0] }
        let isOverFrog = pointer.map(frog.contains) ?? false
        if [.home, .menu, .wall, .talk, .setup].contains(scene) { frog.alert.goal = isOverFrog || menu.selected != nil ? 1 : 0 }
        frog.look(at: preview.item != nil && !isOverFrog ? CGPoint(x: size.width / 2, y: size.height * 0.3) : pointer)
        let onWall = scene == .wall && preview.item == nil && !isOverFrog
        wall.point(at: onWall ? pointer.flatMap { label.frame.contains($0) ? nil : $0 } : nil)
        wall.open = preview.away
        if let p = wall.pointer, let i = wall.item(at: p), i != watched { watched = i; hurry(around: i); sounds.tick(p.x / size.width, p.y / size.height) }
        // When you only see a part, that part goes first.
        if scene == .wall, now - looked > 0.2, wall.layout.reach > 0 || wall.order.count < everything.count {
            looked = now
            hurry(wall.missing(400).filter { !broken.contains($0) })
        }
        // Some videos turn out to be damaged, or to have only sound. There's nothing to see, so they go.
        if scene == .wall, broken.count > gone, preview.item == nil, now - swept > 1 {
            swept = now
            if pictures.isDone {
                gone = broken.count
                everything.removeAll(where: broken.contains)
                wall.arrange((typed.isEmpty ? shelf : wall.order).filter { !broken.contains($0) }, in: area, scale: scale, wanted: wanted)
            }
        }

        let wasMoving = wall.isMoving || flies.isBusy || trance.isBusy || label.isMoving || medium.isSharpening(now: now) || large.isSharpening(now: now)
        frog.step(dt)
        if seat == .label, !isRiding, ![.menu, .songs, .setup].contains(scene) { frog.follow(label.top.y) }
        let hasRippled = setup.pond.step(dt), hasBackdrop = backdrop.step(dt)
        let isTidy = desk.step(dt, isShown: scene == .menu)
        label.text = caption()
        let words = label.canvas.pixels
        label.step(dt)
        wall.step(dt)
        let hasTurned = menu.step(dt)
        flies.step(dt, frog: frog, screen: size)
        let isOpen = preview.step(dt) { [unowned self] in wall.frame(of: $0) }, hasStripMoved = preview.strip.step(dt, pointer: isCarried || isOverFrog ? nil : pointer)
        medium.order(from: library.items, pictures); large.order(from: library.items, pictures)

        let before = frogCanvas.pixels, pose = frog.pose()
        frog.art.draw(pose, into: &frogCanvas)
        isLively = wasMoving || hasMemory || frog.isTurning || Console.now != nil || preview.isDeveloping || wall.isMoving || flies.isBusy || label.isMoving || menu.isMoving || froggy.shelf.isMoving || isOpen || preview.isPlaying || reel.isPlaying || hasStripMoved || isTidy || grip != nil || songs.isOpen || deck.isMoving || show != nil || frog.isAloft || frog.isPlaying(.hop) || setup.pond.isLively || ![.home, .menu, .songs, .talk, .wall, .nothing, .setup].contains(scene)
        defer { isStale = false }
        return isStale || isLively || hasRippled || hasTurned || hasPlayed || hasMusic || hasFroggy || hasBackdrop || words != label.canvas.pixels || before != frogCanvas.pixels
    }

    /// The frog floats, and the photos ripple around it.
    private func dream(_ dt: Double) {
        guard trance.isBusy || wall.dream.depth > 0 else { return }
        trance.step(calm ? 0 : dt)
        if trance.isUp, !calm { frog.float(at: trance.place, size: trance.size) }
        if scene == .trance { wall.dream.depth = seg(since, 0.5, 2.6, .easeInOut) }
        wall.dream.time += dt
        if trance.isOn { wall.dream.middle = CGPoint(x: frog.ground.x, y: frog.ground.y - 8 * frog.size) }
    }

    /// While a video is open, the frog hops along its time line. Or it dangles from your pointer.
    private func ride() {
        let strip = preview.strip
        if let last = scrubbed, now - last > 0.14 { scrubbed = nil; preview.letGo() }
        guard preview.item != nil, strip.isOpen, let time = preview.time else {
            // Back to its label.
            if isRiding, preview.item == nil || !strip.isOpen { isRiding = false; if isCarried { grip = nil }; frog.leap = 0; frog.rest = 1; frog.hop(to: perch, size: Style.perch.frog, height: 46) }
            return
        }
        if isCarried, let pointer { return frog.float(at: CGPoint(x: clamp(pointer.x, strip.frame.minX + 12, strip.frame.maxX - 12), y: strip.frame.minY - 12), size: Style.perch.frog) }
        let walk = strip.walk(time), isFlying = (frog.time(in: .hop) ?? .infinity) < Frog.Beat.hop.touch
        if !isRiding {
            isRiding = true
            return frog.hop(to: walk.at, size: Style.perch.frog, height: 60)
        }
        guard !isFlying else { return }
        // The video starts again, or you went somewhere else. That takes a real jump.
        if abs(walk.at.x - frog.ground.x) > 90, scrubbed == nil { frog.leap = 0; frog.rest = 1; return frog.hop(to: walk.at, size: Style.perch.frog, height: 60 + min(110, abs(walk.at.x - frog.ground.x) * 0.12)) }
        frog.place(at: walk.at, size: Style.perch.frog)
        (frog.leap, frog.rest) = calm ? (0, 1) : (walk.leap, walk.rest)
    }

    private func caption() -> Label.Text {
        if let heard { return .hearing(heard.words, heard.bars) }
        switch scene {
        case .enter: return .words("")
        case .setup: return setupCaption()
        case .home: return .words(notice.map { now < $0.until ? $0.text : "find my photos" } ?? "find my photos")
        case .nothing: return .words("no photos here")
        case .hunt, .inhale, .hold: return .count(library.found, "")
        // It never gets there before the dream does.
        case .trance: return .count(min(studied, Int(Double(toStudy) * clamp(since / Stage.dream))), "of " + number(toStudy))
        case .wake: return since < 1.9 ? .count(toStudy, "of " + number(toStudy)) : .words("ask me anything")
        case .arrive: return .words(since < 0.5 ? "" : greeting)
        case .menu:
            if let grip, grip.isMoving { switch grip.thing { case .frog, .label: return .words("put me anywhere"); case .card, .deck, .book, .hat, .cog, .pin: return .words("put it anywhere"); default: break } }
            if box.isBusy, !box.isAllowed { return .words("macos wants your ok") }
            if let tip = deckTip ?? froggyTip { return .words(tip) }
            if let notice, now < notice.until { return .words(notice.text) }
            if let g = Console.now { return .words(g.isOver ? "again?" : "go go go!") }
            if memories.isUp { return .words(memories.name) }
            if let line = dinner.line ?? updateLine ?? focus.line { return .words(line) }
            if let newsLine { return .words(newsLine) }
            if let n = jobs.working, let j = jobs.job(n), menu.selected == nil { return .words(jobs.doing.words.isEmpty ? "working on: \(j.name)" : "\(j.name): \(jobs.doing.words.prefix(34))") }
            return .words(menu.selected == nil ? tip : "ask me anything")
        case .songs: return typed.isEmpty ? .words(notice.map { now < $0.until ? $0.text : "good choice" } ?? "good choice") : .asked(typed, hint)
        case .talk:
            if !typed.isEmpty { return .asked(typed.count > 64 ? "..." + typed.suffix(60) : typed, hint) }
            if let notice, now < notice.until { return .words(notice.text) }
            if let g = Console.now { return .words(g.isOver ? "again?" : "go go go!") }
            if let c = talk.card, c.isKept, paper.isOpen, paper.isEmpty, !froggy.isBusy { return .words(c.canRenew || !c.isAllDone ? "tell me what to change" : "all done!") }
            if paper.isOpen, paper.kind != .talk { return .words(paper.has("swap-me") ? "do you want it?" : paper.kind == .book ? "my notebook" : paper.kind == .settings ? (paper.hasMore ? "scroll for the rest" : "make me yours") : paper.kind == .tricks ? (froggy.tricks.all.isEmpty ? "show me something" : "what shall i do?") : paper.hasMore ? "scroll to read it all" : "nice to meet you") }
            return .words(!froggy.requests.isEmpty || dinner.isAsking || talk.wants != nil ? "yes or no?" : froggy.isBusy ? "esc to stop me" : newsLine ?? "ask me anything")
        case .leave: return .words("yum")
        case .burst: return .count(everything.count, everything.count == 1 ? "photo" : "photos")
        case .wall:
            if let i = preview.item {
                if let line = studioLine(pointer.map(frog.contains) ?? false) { return line }
                return .words(short(name(i)), note: note(i))
            }
            if !typed.isEmpty { return .typed(typed, answers) }
            if let notice, now < notice.until { return .words(notice.text) }
            if dinner.isOn { return dinnerLine(pointer.flatMap { frog.contains($0) || label.frame.contains($0) ? nil : wall.pointer.flatMap(wall.item) }) }
            if pointer.map(frog.contains) ?? false { return .words("main menu") }
            if let i = wall.pointer.flatMap(wall.item) { return .words(day(i), note: length(i)) }
            if case .album(let name, let list) = base { return .words(name, note: number(list.count)) }
            return brain.isThere ? .words("ask me anything", note: number(everything.count)) : .count(everything.count, everything.count == 1 ? "photo" : "photos")
        }
    }

    private var greeting: String {
        let name = Setup.name.lowercased(), hello = switch Calendar.current.component(.hour, from: .now) { case 5..<12: "good morning"; case 12..<18: "good afternoon"; case 18..<23: "good evening"; default: "still awake" }
        return hello + (name.isEmpty ? "" : ", " + name) + (hello == "still awake" ? "?" : "")
    }

    /// On the main menu it gives you ideas, all of them things that are really there.
    private var tip: String {
        let tips = picked?.tips ?? [], n = Int(max(0, since - 3) / 4.5)
        guard brain.isThere else { return "find a photo" }
        if n % 6 == 2 { return !froggy.notebook.hasYes ? "let me get to know you" : ["what's new in my downloads?", "make me a tiny game?", "what's the weather?", "what do you know about me?", "make me a card to count my coffees?", "what did i work on last week?", "tidy up my desktop?", Stage.teachTip, "what's on today?", "make me a game?", "clean up my photos?", "focus with me?"][(froggy.tricks.all.isEmpty && n < 6 ? 7 : n / 6 + turn) % 12] }
        if box.isThere, n % 4 == 1 { return ["play a song?", "play one more time?", "play something slow?"][(n / 4 + turn) % 3] }
        return n % 2 == 0 || tips.isEmpty ? "ask me anything" : "\(tips[(n / 2 + turn * 3) % tips.count])?"
    }

    static let teachTip = "teach me a trick?"

    private func number(_ n: Int) -> String { n.formatted(.number.locale(Locale(identifier: "en"))) }

    /// What VoiceOver says about a photo.
    func spoken(_ i: Int) -> String { (library.items[i].isVideo ? "Video, " : "Photo, ") + name(i) + ", " + day(i) }
    /// Called when there's something worth saying out loud.
    var say: (String) -> Void = { _ in }
    private var sharing: (URL, CGRect) -> Void = { _, _ in }
    /// The frog in every app does the work that needs a mouse.
    var lend: ((JSON) async -> Wire.Answer)?
    /// And it's the one that watches along when you show it something.
    var watch: ((String) -> Void)?

    func name(_ i: Int) -> String {
        let item = library.items[i]
        if !item.name.isEmpty { return item.name.lowercased() }
        if let names, names.item == i { return names.text }
        // Photos keeps its names somewhere else, and looking one up takes a moment.
        guard case .asset(let n) = item.place else { return "" }
        let text = library.photos.name(n).lowercased()
        names = (i, text)
        return text
    }

    private func short(_ s: String) -> String { s.count > 34 ? s.prefix(18) + "..." + s.suffix(13) : s }

    /// How long a video lasts, if the brain has looked at it.
    private func length(_ i: Int) -> String {
        guard library.items[i].isVideo else { return "" }
        if let lengths, lengths.item == i { return lengths.text }
        let seconds = pictures.memory.seconds(library.items[i].key)
        lengths = (i, seconds > 0 ? clockText(max(1, seconds)) : "")
        return lengths!.text
    }

    private func note(_ i: Int) -> String {
        if let notice, now < notice.until { return notice.text }
        if let t = preview.time { return clockText(t.now) + " / " + clockText(t.all) }
        return day(i) + (library.items[i].frames > 1 ? "  \(library.items[i].frames) frames" : "")
    }

    private func clockText(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    private func day(_ i: Int) -> String {
        if let dates, dates.item == i { return dates.text }
        let text = Date(timeIntervalSinceReferenceDate: library.items[i].date).formatted(.dateTime.day().month(.wide).year()).lowercased()
        dates = (i, text)
        return text
    }

    // MARK: What you do

    func move(to p: CGPoint?) { pointer = p; isPointing = true }

    var isOverSomething: Bool {
        guard let pointer else { return false }
        if grip != nil || ((scene == .menu || scene == .songs) && (thing(at: pointer) != nil || songs.cover(at: pointer) != nil)) { return true }
        if scene == .setup, setup.pond.pad(at: pointer).map({ $0 < setup.at }) ?? false, paper.hit(pointer) == nil { return true }
        if scene == .talk || scene == .setup { switch paper.hit(pointer) { case .button, .thing, .row, .cap: return true; case .note: return paper.isOnCross(pointer); case .card(let n, let hit): return paper.card(n).isLive(hit); default: return scene == .setup && frog.contains(pointer) } }
        return frog.contains(pointer) || (preview.item != nil && preview.strip.contains(pointer)) || (scene == .home && label.frame.contains(pointer)) || (preview.item != nil && label.frame.contains(pointer))
    }

    /// Something you can pick up, or a button.
    private func thing(at p: CGPoint) -> Grip.Thing? {
        switch scene {
        case .wall: return preview.item != nil && preview.time != nil && (preview.strip.contains(p) || (isRiding && frog.contains(p))) ? .strip : nil
        case .menu, .songs:
            if scene == .menu {
                if frog.contains(p) { return .frog }
                if desk.isChanged, desk.button.contains(p) { return .reset }
                if label.frame.contains(p) { return .label }
                if let c = froggy.shelf.card(at: p) { return .pin(c.number) }
                if book.contains(p) { return .book }
                if hat.contains(p) { return .hat }
                if cog.contains(p) { return .cog }
            }
            if let part = deck.part(at: p) { return [.words, .body].contains(part) ? .deck : .part(part) }
            return scene == .menu ? menu.card(at: p).map { .card($0) } : nil
        default: return nil
        }
    }

    /// You press the button of the mouse. True if there's something there to hold.
    func press(at p: CGPoint) -> Bool {
        if grip != nil { release() }
        pointer = p
        quitGame(at: p, onDesk: scene == .menu)
        guard let thing = thing(at: p) else { return false }
        let middle: CGPoint = switch thing { case .card(let n): CGPoint(x: menu.frame(n).midX, y: menu.frame(n).midY); case .deck: deck.place; case .frog: frog.ground; case .label: label.middle; case .book: book.place; case .hat: hat.place; case .cog: cog.place; case .pin(let n): froggy.shelf.card(n).map(froggy.shelf.place) ?? p; default: p }
        grip = Grip(thing: thing, start: p, offset: CGSize(width: middle.x - p.x, height: middle.y - p.y), angle: deck.turn(p))
        if case .pin(let n) = thing, let c = froggy.shelf.card(n) { froggy.shelf.holding = froggy.shelf.hit(c, p) }
        switch thing {
        // These do something right away.
        case .strip: passed = -1; preview.grab(); sounds.pick(); grip?.isMoving = true; drag(to: p)
        case .part(.bar), .part(.volume): if !box.isDenied { grip?.isMoving = true; drag(to: p) }
        default: break
        }
        return true
    }

    func drag(to p: CGPoint) {
        guard var g = grip else { return }
        let last = pointer ?? p
        if !g.isMoving {
            guard hypot(p.x - g.start.x, p.y - g.start.y) > 4 else { return }
            g.isMoving = true
            grip = g
            isPointing = true
            pickUp(g.thing)
        }
        pointer = p
        let goal = CGPoint(x: p.x + g.offset.width, y: p.y + g.offset.height), song = box.song?.seconds ?? 0
        switch g.thing {
        case .strip:
            guard let all = preview.time?.all else { return }
            frog.sway.speed -= (p.x - last.x) * 9
            scrub(to: preview.strip.part(at: p.x), all)
        case .card(let n): menu.carry(to: desk.align(goal, size: CGSize(width: menu.side, height: menu.side), with: menu.others(n) + deckBox + froggy.shelf.others(nil)))
        case .deck: deck.move(to: desk.align(goal, size: Deck.size, with: menu.others(nil) + froggy.shelf.others(nil)), quickly: true)
        case .frog:
            frog.sway.speed -= (p.x - last.x) * 9
            frog.float(at: goal, size: Style.perch.frog)
        case .label: label.place(goal, size: Style.perch.text, animated: true, quickly: true)
        case .book: book.move(to: desk.align(goal, size: Book.size, with: menu.others(nil) + froggy.shelf.others(nil)), quickly: true)
        case .hat: hat.move(to: desk.align(goal, size: TopHat.size, with: menu.others(nil) + froggy.shelf.others(nil)), quickly: true)
        case .cog: cog.move(to: desk.align(goal, size: Cog.size, with: menu.others(nil) + froggy.shelf.others(nil)), quickly: true)
        case .pin: if let c = froggy.shelf.held { froggy.shelf.carry(to: desk.align(goal, size: c.size, with: menu.others(nil) + deckBox + froggy.shelf.others(c))) }
        case .part(.record):
            let a = deck.turn(p)
            var d = a - g.angle
            if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
            grip?.angle = a
            deck.rub(by: d)
            // Once around is ten seconds of music.
            if song > 0 { box.hold(clamp(box.position + d / (2 * .pi) * 10, 0, song - 1)) }
            sounds.scratch(d * 60)
        case .part(.bar): if song > 0 { box.hold(deck.along(p) * (song - 1)) }; let k = Int(deck.along(p) * 40); if k != passed { passed = k; sounds.pass(deck.along(p)) }
        case .part(.volume): let v = (deck.loudness(p) * 100).rounded(); if v != box.volume { box.holdVolume(v); sounds.loudness(v) }
        case .part, .reset: break
        }
    }

    private var deckBox: [CGRect] { deck.isOpen ? [CGRect(x: deck.place.x - Deck.size.width / 2, y: deck.place.y - Deck.size.height / 2, width: Deck.size.width, height: Deck.size.height)] : [] }

    private func pickUp(_ thing: Grip.Thing) {
        switch thing {
        case .pin(let n): if let c = froggy.shelf.card(n) { froggy.shelf.grab(c); sounds.pick() }
        case .card(let n): menu.select(n); menu.grab(n); sounds.pick()
        case .deck: deck.lift(true); sounds.pick()
        case .frog: seat = .label; wish = .label; frog.stop(.hop); frog.alert.goal = 1; sounds.pick()
        case .label, .book, .hat, .cog: sounds.pick()
        default: break
        }
    }

    func release() {
        guard let g = grip else { return }
        grip = nil
        desk.letGo()
        froggy.shelf.holding = nil
        // It never moved, so you just clicked.
        guard g.isMoving else { return click(at: g.start) }
        switch g.thing {
        case .strip:
            preview.letGo()
            frog.rest = 0
            sounds.land()
        case .card: if let n = menu.held { let f = menu.goal(n); menu.drop(at: f); sounds.put() }
        case .deck: desk.put("music", at: deck.place); deck.move(to: deckPlace); deck.lift(false); deck.knock(50); sounds.put()
        case .pin: froggy.shelf.drop(); sounds.put()
        case .book: desk.put("book", at: book.place); book.move(to: bookPlace); book.knock(60); sounds.put()
        case .hat: desk.put("hat", at: hat.place); hat.move(to: hatPlace); hat.knock(60); sounds.put()
        case .cog: desk.put("cog", at: cog.place); cog.move(to: cogPlace); cog.knock(60); sounds.put()
        case .frog, .label:
            let at = g.thing == .frog ? frog.ground : label.goal
            desk.put("frog", at: CGPoint(x: at.x, y: at.y - 16))
            label.place(nest, size: Style.perch.text, animated: !calm)
            if g.thing == .frog { isSent = true; frog.hop(to: nest, size: Style.perch.frog, height: 16) }
            sounds.put()
        case .part(.record), .part(.bar):
            if box.song != nil { box.tell(.seek(box.position)) }
            box.hold(nil)
        case .part(.volume): let v = box.volume; box.holdVolume(nil); box.tell(.volume(v))
        case .part, .reset: break
        }
    }

    private func scrub(to part: Double, _ all: Double) {
        preview.seek(to: part * all)
        let moment = Int(part * 40)
        if moment != passed { passed = moment; sounds.pass(part) }
    }

    /// Five seconds on, or back.
    private func skip(_ seconds: Double) {
        guard let t = preview.time else { return }
        preview.seek(to: clamp(t.now + seconds, 0, t.all))
        sounds.turn(seconds > 0 ? 1 : -1)
    }

    private func playOrPause() {
        preview.togglePlay()
        sounds.play(preview.isPlaying)
    }

    func click(at p: CGPoint) {
        pointer = p
        quitGame(at: p, onDesk: scene == .menu)
        if scene == .menu, memoryFrame.contains(p) || memories.isUp && (frog.contains(p) || label.frame.contains(p)) { return openMemory() }
        switch scene {
        case .enter, .home, .nothing:
            if frog.contains(p) || label.frame.contains(p) { hunt() }
        case .songs where songs.cover(at: p) != nil: pick(songs.cover(at: p)!)
        case .menu, .songs:
            switch thing(at: p) {
            case .frog where updater.news != nil, .label where updater.news != nil: askUpdate()
            case .frog where focus.isOn, .label where focus.isOn: pokeFocus()
            case .frog where newsLine != nil, .label where newsLine != nil: showNews()
            case .frog: if case .card(let n) = seat { choose(n) } else { frog.play(.croak); sounds.croak() }
            case .label: if case .words("let me get to know you", _) = label.text { showTerms() } else if case .words(Stage.teachTip, _) = label.text { showTricks() } else if box.isThere { ask("play ") }
            case .book: showBook()
            case .hat: showTricks()
            case .cog: showSettings()
            case .pin(let n): if let c = froggy.shelf.card(n) { if let hit = froggy.shelf.hit(c, p), c.isLive(hit) { press(c, hit) } else if c.isFolded, !froggy.shelf.wrapped.contains(c.number) { press(c, .fold) } else { openCard(c) } }
            case .reset: putBack()
            case .deck: press(.words)
            case .part(let part): press(part)
            case .card(let n): choose(n)
            case .strip, nil: if scene == .songs, backAt == .infinity { typed = ""; asking?.cancel(); leaveToMenu() }
            }
        case .talk: clickPaper(p)
        case .setup: clickSetup(p)
        case .wall:
            if preview.item != nil {
                if !preview.isMovie, frog.contains(p) { pixelate() } else if isDeveloped, label.frame.contains(p) { keepPrint() } else if label.frame.contains(p) { reveal() } else if preview.isMovie, preview.contains(p) || preview.strip.frame.insetBy(dx: -20, dy: -60).contains(p) { playOrPause() } else { shut() }
            } else if dinner.isOn, frog.contains(p) || label.frame.contains(p) {
                askToEat()
            } else if dinner.isOn, let i = wall.item(at: p) {
                spare(i)
            } else if frog.contains(p) {
                leave()
            } else if label.frame.contains(p) {
                showEverything()
            } else if let i = wall.item(at: p) {
                open(i)
            }
        default: break
        }
    }

    func open(_ i: Int) {
        guard let tile = wall.frame(of: i) else { return }
        frog.hop(height: 14)
        preview.open(i, from: tile, playing: reel.take(i))
        sounds.open(looks[i].ink)
        Growth.did(.opened)
        say(spoken(i))
        for n in [1, -1] { if let next = neighbour(of: i, n) { preview.load(next) } }
    }

    /// Back to its tile.
    func shut() {
        guard let i = preview.item else { return }
        preview.close()
        sounds.close(looks[i].ink)
    }

    private func neighbour(of i: Int, _ step: Int) -> Int? { wall.slot(of: i).flatMap { wall.order.indices.contains($0 + step) ? wall.order[$0 + step] : nil } }

    private func turn(_ step: Int) {
        guard let i = preview.item, let next = neighbour(of: i, step) else { frog.play(.no); return }
        preview.turn(to: next, direction: Double(step))
        sounds.turn(step)
        say(spoken(next))
        if let slot = wall.slot(of: next) { wall.scroll(to: slot) }
        if let after = neighbour(of: next, step) { preview.load(after) }
    }

    func scroll(_ dx: Double, _ dy: Double, ended: Bool, momentum: Bool) {
        if scene == .talk || scene == .setup { return paper.scroll(by: dy) }
        guard scene == .wall else { return }
        if preview.item != nil {
            if preview.isZoomed { return preview.pan(dx, dy) }
            // Two fingers sideways: you slide through the video.
            guard let t = preview.time, preview.strip.isOpen, abs(dx) > abs(dy) else { return }
            if scrubbed == nil { preview.grab() }
            scrubbed = now
            scrub(to: clamp(t.now / t.all - dx / preview.strip.frame.width), t.all)
        } else { wall.scroll(by: dy, ended: ended, momentum: momentum) }
    }

    func pinch(_ factor: Double, at p: CGPoint, ended: Bool) {
        guard scene == .wall else { return }
        if preview.item != nil { preview.pinch(factor, at: p); return }
        wall.pinch(factor, at: p)
        if ended { resizeTiles(to: nil, around: p) }
    }

    /// Bigger or smaller tiles. Whatever is at `p` stays there.
    private func resizeTiles(to side: Double?, around p: CGPoint) {
        guard !wall.isEmpty else { return }
        let keep = wall.layout.slot(at: CGPoint(x: clamp(p.x, area.minX + 2, area.maxX - 2), y: p.y + wall.scroll)) ?? 0
        let size = side ?? wall.endPinch(), smallest = Layout(count: wall.order.count, area: area, wanted: nil, scale: scale).side
        wanted = size <= smallest * 1.03 ? nil : min(size, Style.largestTile)
        sounds.shuffle(24)
        wall.arrange(wall.order, in: area, scale: scale, wanted: wanted, keep: (keep, p.y))
    }

    func bigger(_ factor: Double) {
        guard scene == .wall, preview.item == nil else { return }
        resizeTiles(to: wall.layout.side * factor, around: wall.pointer ?? CGPoint(x: area.midX, y: area.midY))
    }

    func showEverything() {
        guard scene == .wall else { return }
        shut()
        wanted = nil
        ask("")
    }

    /// Looks for what you're typing. While you type fast it waits for a breather. `now` is for when you press return.
    func ask(_ text: String, now: Bool = false) {
        if text.count < typed.count { sounds.erase() } else if !now { sounds.type() }
        // One of its tricks? That goes before everything else.
        if trickHint(text) != nil { return ponder(text, now: now) }
        // Is it about music?
        if box.isThere, let wish = Wish(text) { if scene == .talk { go(.wall) }; return tune(wish, text, now: now) }
        // Or a question for the frog?
        if Stage.isForFrog(text) { return ponder(text, now: now) }
        if scene == .talk { go(.wall); base = .nothing }
        typed = text
        asking?.cancel()
        if scene == .songs {
            if text.isEmpty { return leaveToMenu() }
            leaveSongs()
            backToPerch()
            base = .nothing
            go(.wall)
        }
        if text.isEmpty {
            answers = nil
            if case .nothing = base { return leave() }
            return wall.arrange(shelf, in: area, scale: scale, wanted: wanted)
        }
        asking = Task {
            // "pla" could still become "play".
            if !now { try? await Task.sleep(for: .milliseconds(isMaybeMusic(text) || Stage.isMaybeForFrog(text) ? 900 : 140)) }
            if !Task.isCancelled, scene == .wall, deck.isOpen { turnToPhotos() }
            // Right after it opens it's still reading all the names. Then the answer comes a moment later.
            while search == nil, !Task.isCancelled, typed == text { try? await Task.sleep(for: .milliseconds(80)) }
            guard !Task.isCancelled, let answer = await search?(text), !Task.isCancelled, typed == text else { return }
            if text.count > 3, !answer.isEmpty { Growth.did(.searched) }
            let good = answer.filter { !broken.contains($0) }, isFirst = wall.isEmpty
            answers = good.count
            wall.arrange(good, in: area, scale: scale, wanted: nil)
            // Asked on the main menu, there's nothing on the wall yet. Then the frog spits the answer out.
            if isFirst, !good.isEmpty, !calm { frog.play(.spit); wall.burst(from: frog.mouth(), over: 0.35, height: size.height * 0.8) }
            if good.isEmpty { frog.play(.no) } else { sounds.found(); sounds.shuffle(good.count) }
            say("\(answer.count) photos")
        }
    }

    /// These could become an order for the music, so the record player stays until it's clear.
    private func isMaybeMusic(_ text: String) -> Bool { box.isThere && ["play ", "pause", "stop", "next", "skip", "previous", "louder", "softer", "volume ", "shuffle", "what's playing", "song ", "put on ", "listen to "].contains { $0.hasPrefix(text) } }

    /// It's about photos, so the music makes room.
    private func turnToPhotos() { deck.close(); book.close(); hat.close(); cog.close(); backToPerch() }

    private func leaveToMenu() {
        leaveSongsQuietly()
        showMenu()
    }

    func leaveSongsQuietly() { isLooking4Songs = false; frog.stop(.listen); foundFor = nil; songs.close() }

    /// You let go of a key. Only games care.
    func keyUp(_ code: UInt16, _ text: String) { Console.now?.up(code, text) }

    /// True if the key meant something.
    func key(_ code: UInt16, _ text: String, shift: Bool = false, again: Bool = false) -> Bool {
        if let g = Console.now { _ = g.down(code, text, again: again); return true }
        switch (code, scene) {
        case (36, .home), (49, .home), (76, .home), (36, .enter), (49, .enter): hunt()
        case (123, .menu), (124, .menu):
            guard !menu.cards.isEmpty else { return false }
            isPointing = false; chosen = 0
            defer { if let n = menu.selected { sounds.select(n) } }
            menu.select(menu.selected.map { ($0 + (code == 124 ? 1 : -1) + menu.cards.count) % menu.cards.count } ?? (code == 124 ? 0 : menu.cards.count - 1))
            if let n = menu.selected { say("\(menu.cards[n].name), \(menu.cards[n].all.count) photos") }
        case (36, .menu), (76, .menu), (49, .menu): if let n = menu.selected { choose(n) } else if code == 49, box.isThere { press(.play) }
        case (123, .songs), (124, .songs):
            guard !songs.covers.isEmpty, songs.isOpen else { return true }
            isPointing = false
            let n = songs.covers.count, way = code == 124 ? 1 : -1, next: Int
            if let last = songs.selected { next = (last + way + n) % n } else { next = way == 1 ? 0 : n - 1 }
            songs.select(next); sounds.select(next)
            say("\(songs.covers[next].song.title) by \(songs.covers[next].song.artist)")
        case (53, .songs): typed = ""; asking?.cancel(); leaveToMenu()
        case (51, .songs): if !typed.isEmpty { ask(String(typed.dropLast())) }
        case (36, .songs), (76, .songs): if !typed.isEmpty { ask(typed, now: true) }
        case (_, .songs):
            guard isLetter(text), backAt == .infinity else { return true }
            ask(typed + text.lowercased())
        case (_, .talk): return talkKey(code, text, isLetter(text))
        case (_, .setup): return setupKey(code, text, isLetter(text))
        case (_, .menu):
            guard isLetter(text), text != " " else { return false }
            menu.close(); book.close(); hat.close(); cog.close()
            if !isMaybeMusic(text.lowercased()) { turnToPhotos() }
            base = .nothing
            pointer = nil
            go(.wall)
            ask(text.lowercased())
        case (_, .wall) where preview.item != nil:
            switch code {
            case 123 where shift && preview.isMovie: skip(-5)
            case 124 where shift && preview.isMovie: skip(5)
            case 123, 126: turn(-1)
            case 124, 125: turn(1)
            case 49 where preview.isMovie: playOrPause()
            case _ where preview.isMovie && text == "m":
                preview.isMuted.toggle()
                notice = (preview.isMuted ? "sound off" : "sound on", now + 1.4)
            case _ where preview.isMovie && (text == "," || text == "."): preview.nudge(text == "." ? 1 : -1)
            case _ where text == "p" && !preview.isMovie: pixelate()
            case 53, 49, 36, 76, 51: shut()
            default: return false
            }
        case (53, .wall): if typed.isEmpty, wanted == nil { leave() } else { showEverything() }
        case (51, .wall): if typed.isEmpty { return false }; pointer = nil; ask(String(typed.dropLast()))
        case (48, .wall) where !typed.isEmpty && box.isThere: ask("play " + typed)
        // Nothing here looks like that. Maybe the frog knows. With shift, it's always for the frog.
        case (36, .wall) where !typed.isEmpty && (wall.isEmpty || shift): askFrog(typed)
        case (36, .wall), (76, .wall): if let i = wall.pointer.flatMap(wall.item) ?? wall.order.first { open(i) }
        case (123...126, .wall): walk([123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)][code]!)
        case (_, .wall):
            guard isLetter(text), !(typed.isEmpty && text == " ") else { return false }
            // A mouse that happens to lie on a photo shouldn't win from what you typed. It counts again once it moves.
            pointer = nil
            ask(typed + text.lowercased())
        default: return false
        }
        return true
    }

    private func isLetter(_ text: String) -> Bool { text.unicodeScalars.first.map { $0.value >= 32 && $0.value != 127 && !(0xF700...0xF8FF).contains($0.value) } ?? false }

    /// The photos behind the question.
    private var shelf: [Int] { switch base { case .everything: everything; case .album(_, let list): list; case .nothing: [] } }

    /// The arrow keys move from tile to tile.
    private func walk(_ way: (x: Int, y: Int)) {
        guard !wall.isEmpty else { return }
        let old = pointer.flatMap { wall.layout.slot(at: CGPoint(x: $0.x, y: $0.y + wall.scroll)) }
        let slot = old.map { max(0, min(wall.order.count - 1, $0 + way.x + way.y * wall.layout.columns)) } ?? 0
        wall.scroll(to: slot)
        let c = wall.layout.center(slot)
        pointer = CGPoint(x: c.x, y: c.y - wall.scroll)
        say(spoken(wall.order[slot]))
    }

    // MARK: What you can ask for

    /// The window knows how to do this.
    var onShare: (URL, CGRect) -> Void { get { sharing } set { sharing = newValue } }
    func share(_ file: URL, _ from: CGRect) { onShare(file, from) }

    func tidyPhotos() { lookForDoubles() }
    func showMemory() { if memories.isThere { openMemory() } else { Task { await findMemory(); openMemory() } } }
    func openBooth() { if preview.item != nil { pixelate() } else { if scene == .talk { leaveTalk() }; mention("open a photo, and then click me", for: 6) } }

    /// The photo that is open, or the one under the pointer.
    var current: Item? { (preview.item ?? wall.pointer.flatMap(wall.item)).map { library.items[$0] } }

    func reveal() { if let path = current?.path { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) } }

    // MARK: Drawing

    func draw(into target: MTLTexture, then finish: (MTLCommandBuffer) -> Void) {
        renderer.draw(into: target, size: size, scale: scale, room: library.items.count + 6000, then: finish) { pen in
            // The pond of the first time has a sky of its own.
            if !preview.coversWall, scene != .setup, !setup.pond.isThere { backdrop.draw(pen, pictures) }
            if !preview.coversWall {
                pen.quads(pictures) { out in wall.write(to: out, size: size, sharp: sharp) }
                if scene == .wall, let i = reel.item, let r = wall.frame(of: i) { reel.draw(pen, in: r, aspect: looks[i].aspect, corner: Style.step(r.width)) }
            }
            preview.drawColor(pen)
            preview.drawPhotos(pen) { i, frame, detail in
                pen.quads(pictures) { out in
                    var q = Quad(x: Float(frame.midX), y: Float(frame.midY), width: Float(frame.width), height: Float(frame.height), color: Color.packed(Style.inks[looks[i].ink]), average: looks[i].average)
                    q.aspect = preview.aspect(i); q.corner = Float(Style.step(min(frame.width, frame.height) * 0.55))
                    if wall.hasPicture(i) {
                        q.detail = detail; q.cell = UInt32(i)
                        (q.sharp, q.sharpness) = sharp(i, Float(min(frame.width, frame.height) * scale))
                    }
                    out[0] = q
                    return 1
                }
            }
            if let t = preview.time { preview.strip.draw(pen, pictures, part: t.now / t.all) } else { preview.strip.draw(pen, pictures, part: 0) }
            if menu.isBusy {
                pen.quads(pictures) { menu.write(to: $0, scale: scale, sharp: sharp) }
                if scene == .menu, menu.held == nil { drawReel(pen) }
                menu.drawNames(pen)
            }
            drawMusic(pen)
            if menu.held != nil {
                pen.quads(pictures) { menu.write(to: $0, scale: scale, onlyHeld: true, sharp: sharp) }
                drawReel(pen)
            }
            setup.pond.draw(pen, pictures)
            // A card that goes home flies in front of the paper it was on.
            if !paper.isOpen { paper.draw(pen, pictures) }
            froggy.shelf.draw(pen)
            book.draw(pen)
            hat.draw(pen)
            cog.draw(pen)
            desk.draw(pen, pictures)
            if paper.isOpen { paper.draw(pen, pictures) }
            pen.canvas(label.canvas, id: 0, at: label.top, pixel: label.size)
            pen.quads(pictures) { flies.write(to: $0, frog: frog, inFront: false) }
            pen.quads(pictures) { trance.write(to: $0, inFront: false) }
            pen.quads(pictures) { notes.write(to: $0) }
            drawMemory(pen)
            pen.canvas(frogCanvas, id: 1, at: frog.screen(.zero, frog.pose()), pixel: frog.size)
            drawLimbs(pen)
            pen.quads(pictures) { flies.write(to: $0, frog: frog, inFront: true) }
            pen.quads(pictures) { trance.write(to: $0, inFront: true) }
            trance.drawWords(pen)
        }
    }

    /// A photo with a white edge, right above its hands.
    private func drawMemory(_ pen: Renderer.Pen) {
        let f = memoryFrame
        guard f.width > 4 else { return }
        let i = memories.cover, k = memories.up.value, r = CGRect(x: f.minX + 8 * k, y: f.minY + 8 * k, width: f.width - 16 * k, height: f.height - 26 * k)
        pen.quads(pictures) { out in
            out[0] = Quad(x: Float(f.midX), y: Float(f.midY), width: Float(f.width), height: Float(f.height), color: Color.packed(Style.paper))
            var q = Quad(x: Float(r.midX), y: Float(r.midY), width: Float(r.width), height: Float(r.height), color: Color.packed(Style.inks[looks[i].ink]), average: looks[i].average)
            q.aspect = looks[i].aspect
            if wall.hasPicture(i) { q.detail = 1; q.cell = UInt32(i); (q.sharp, q.sharpness) = sharp(i, Float(max(r.width, r.height) * scale)) }
            out[1] = q
            return 2
        }
    }

    private func drawReel(_ pen: Renderer.Pen) {
        guard let i = reel.item, let n = menu.selected else { return }
        let r = menu.frame(n)
        reel.draw(pen, in: r, aspect: looks[i].aspect, corner: Style.step(r.width))
    }

    private func sharp(_ i: Int, _ pixels: Float) -> (picture: UInt32, sharpness: Float) {
        let big = pixels > 290 ? large.find(i, pixels, now: now) : nil
        return big ?? medium.find(i, pixels, now: now) ?? (0, 0)
    }
}

import AppKit
import EventKit

/// Your calendar, for the card with your day on it. It only looks when there's a card like that, or when you ask for it, and
/// macOS asks you first. Phota keeps nothing of it.
final class Agenda {
    static let shared = Agenda()

    struct Event: Equatable {
        var title: String, start: Date, end: Date, isAllDay = false, color: UInt32 = 0x3D9BE9, place = "", link = "", isFree = false
        func isOn(_ now: Date) -> Bool { start <= now && end > now }
    }

    private let store = EKEventStore()
    private(set) var events: [Event] = [], read = Date.distantPast
    /// Goes up when something changed, so a card knows it has to look again.
    private(set) var edition = 0
    private var isAsking = false, told: Set<String> = [], timer: Timer?
    /// Something starts in a few minutes.
    var onSoon: (Event, Int) -> Void = { _, _ in }

    private init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
    }

    #if DEBUG
    /// A test has a day of its own. It never looks at your real one.
    private static let pretend: [Event]? = {
        let o = UserDefaults.standard
        guard o.string(forKey: "events") != nil || o.string(forKey: "home") != nil || o.string(forKey: "film") != nil else { return nil }
        guard let d = o.string(forKey: "events").flatMap(FileManager.default.contents), let j = try? JSONDecoder().decode(JSON.self, from: d) else { return [] }
        // In minutes from now, or from midnight.
        let day = Calendar.current.startOfDay(for: .now)
        return j.list.map { e in
            let from = e["at"].number.map { day.addingTimeInterval($0 * 60) } ?? Date.now.addingTimeInterval((e["in"].number ?? 0) * 60)
            return Event(title: e["title"].text ?? "", start: from, end: from.addingTimeInterval((e["minutes"].number ?? 60) * 60), isAllDay: e["day"].isTrue, color: UInt32(e["color"].text ?? "", radix: 16) ?? 0x3D9BE9, place: e["place"].text ?? "", link: e["link"].text ?? "")
        }
    }()
    #else
    private static let pretend: [Event]? = nil
    #endif

    /// Nil as long as you haven't been asked.
    var isAllowed: Bool? {
        if Agenda.pretend != nil { return true }
        return switch EKEventStore.authorizationStatus(for: .event) { case .fullAccess: true; case .notDetermined: nil; default: false }
    }

    /// macOS asks you, once.
    @discardableResult
    func ask() async -> Bool {
        if let isAllowed { return isAllowed }
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        let isFine = (try? await store.requestFullAccessToEvents()) ?? false
        look()
        return isFine
    }

    /// Today and tomorrow, for the card.
    func look() {
        edition += 1; read = .now
        guard isAllowed == true else { events = []; return }
        let day = Calendar.current.startOfDay(for: .now)
        events = between(day, day.addingTimeInterval(2 * 86400))
    }
    func freshen() { if read.timeIntervalSinceNow < -300 || !Calendar.current.isDateInToday(read) { look() } }

    func between(_ from: Date, _ to: Date) -> [Event] {
        if let all = Agenda.pretend { return all.filter { $0.end > from && $0.start < to }.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) } }
        guard isAllowed == true else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil)).filter { e in
            e.status != .canceled && !(e.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
        }.map { e in
            let c = e.calendar.cgColor?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [0.24, 0.6, 0.9]
            func part(_ n: Int) -> UInt32 { UInt32((max(0, min(1, c.count > n ? c[n] : c[0])) * 255).rounded()) }
            return Event(title: e.title ?? "", start: e.startDate, end: e.endDate, isAllDay: e.isAllDay, color: part(0) << 16 | part(1) << 8 | part(2), place: (e.location ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? "",
                         link: Agenda.link(in: [e.url?.absoluteString, e.location, e.notes].compactMap { $0 }.joined(separator: "\n")), isFree: e.availability == .free)
        }.sorted { ($0.isAllDay ? 0 : 1, $0.start) < ($1.isAllDay ? 0 : 1, $1.start) }
    }

    /// The link to a video call, if there's one in it. Any other link stays where it is.
    static func link(in text: String) -> String {
        Manners.links(in: text).first { l in
            guard let u = URL(string: l), u.scheme == "https", let host = u.host()?.lowercased() else { return false }
            return ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "facetime.apple.com", "around.co", "gather.town", "meet.jit.si"].contains { host == $0 || host.hasSuffix("." + $0) }
        } ?? ""
    }

    /// Puts something in your calendar. Only after you said yes.
    func add(_ title: String, _ start: Date, _ end: Date, isAllDay: Bool, place: String, notes: String) -> Bool {
        if Agenda.pretend != nil { return true }
        guard isAllowed == true, let calendar = store.defaultCalendarForNewEvents else { return false }
        let e = EKEvent(eventStore: store)
        e.title = title; e.startDate = start; e.endDate = end; e.isAllDay = isAllDay; e.calendar = calendar
        if !place.isEmpty { e.location = place }; if !notes.isEmpty { e.notes = notes }
        guard (try? store.save(e, span: .thisEvent, commit: true)) != nil else { return false }
        look()
        return true
    }

    // MARK: Before it starts

    /// `isWanted` is whether there's a card with your day on the main menu. Without one, it keeps quiet.
    func watch(_ isWanted: Bool) {
        guard isWanted else { timer?.invalidate(); timer = nil; return }
        guard timer == nil else { return }
        look()
        Task { try? await Task.sleep(for: .seconds(2.5)); warn() }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.warn() } }
    }

    func warn(_ now: Date = .now) {
        freshen()
        for e in events where !e.isAllDay && !e.isFree {
            let left = e.start.timeIntervalSince(now), id = "\(e.title)|\(e.start.timeIntervalSince1970)"
            guard left > 20, left <= 5 * 60 + 5, told.insert(id).inserted else { continue }
            onSoon(e, max(1, Int((left / 60).rounded())))
        }
    }

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened).lowercased().replacingOccurrences(of: "\u{202F}", with: " ") }
}

/// What the frog can do with it.
extension Host {
    private func mayRead() async -> Wire.Answer? {
        guard await Agenda.shared.ask() else { return .no("macOS doesn't let Phota see the calendar. They can switch it on in System Settings, Privacy & Security, Calendars, and then ask again.") }
        return nil
    }

    func seeCalendar(_ input: JSON) async -> Wire.Answer {
        if let no = await mayRead() { return no }
        let c = Calendar.current, from = Fill.date(input["from"].text ?? "").map(c.startOfDay) ?? c.startOfDay(for: .now), days = max(1, min(31, Int(input["days"].number ?? 1)))
        let all = Agenda.shared.between(from, c.date(byAdding: .day, value: days, to: from) ?? from.addingTimeInterval(86400 * Double(days)))
        guard !all.isEmpty else { return .said("Nothing in their calendar in those \(days) days.") }
        return .said(all.prefix(80).map { e in "\(e.start.formatted(.dateTime.weekday().day().month())) " + (e.isAllDay ? "all day" : "\(Agenda.time(e.start)) to \(Agenda.time(e.end))") + ": \(e.title)" + (e.place.isEmpty ? "" : ", at \(e.place)") + (e.link.isEmpty ? "" : ", call: \(e.link)") }.joined(separator: "\n"))
    }

    func addToCalendar(_ input: JSON) async -> Wire.Answer {
        let title = (input["title"].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines), words = input["start"].text ?? ""
        guard !title.isEmpty else { return .no("It needs a title.") }
        guard let start = Fill.date(words) else { return .no("Start is a date like 2027-03-14T18:30, or 2027-03-14 for a whole day.") }
        if let no = await mayRead() { return no }
        let isAllDay = !words.contains("T") && !words.contains(":"), minutes = max(5, min(60 * 24 * 14, input["minutes"].number ?? (isAllDay ? 1440 : 60))), end = start.addingTimeInterval(isAllDay ? max(0, minutes - 1440) * 60 : minutes * 60)
        let day = start.formatted(.dateTime.weekday(.wide).day().month(.wide)).lowercased(), when = isAllDay ? day : "\(day), \(Agenda.time(start)) to \(Agenda.time(end))", place = input["place"].text ?? "", notes = input["notes"].text ?? ""
        let busy = isAllDay ? [] : Agenda.shared.between(start, end).filter { !$0.isAllDay && !$0.isFree }
        guard await froggy.ask4("shall i put this in your calendar?", title, ([when, place, notes].filter { !$0.isEmpty } + busy.prefix(3).map { "at the same time: \($0.title.lowercased())" }).joined(separator: "\n")) else { return .no("The user said no.") }
        guard Agenda.shared.add(title, start, end, isAllDay: isAllDay, place: place, notes: notes) else { return .no("The calendar didn't take it.") }
        return .said("It's in their calendar: \(title), \(when).")
    }
}

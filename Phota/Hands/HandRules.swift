import CoreGraphics
import Foundation

/// What the frog's hands are about to do.
nonisolated struct HandStep: Sendable {
    /// What it does: click, setValue, text, key, launch and so on. "look" is the first time it sees a window.
    var op = ""
    /// The app, its name, and its window.
    var app = "", called = "", title = ""
    /// The control: what kind it is, and what it says.
    var role = "", name = "", option = ""
    /// It hides what you type, it has more than one line, there's nothing in it yet.
    var isSecret = false, isLong = false, isEmpty = false
    var keys = "", path = "", button = ""
    /// Where it is on the screen, from the top left of your first one.
    var box: CGRect?, at: CGPoint?

    init() {}
    init(_ m: JSON) {
        op = m["op"].text ?? ""
        app = m["app"].text ?? ""; called = m["called"].text ?? ""; title = m["title"].text ?? ""
        role = m["role"].text ?? ""; name = (m["name"].text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " "); option = m["option"].text ?? ""
        isSecret = m["secret"].isTrue; isLong = m["many"].isTrue; isEmpty = m["empty"].isTrue
        keys = m["keys"].text ?? ""; path = m["path"].text ?? ""; button = m["button"].text ?? ""
        let b = m["box"].list.compactMap(\.number), p = m["at"].list.compactMap(\.number)
        if b.count == 4 { box = CGRect(x: b[0], y: b[1], width: b[2], height: b[3]) }
        if p.count == 2 { at = CGPoint(x: p[0], y: p[1]) }
    }
}

/// What the hands may just do, what they ask first, and what they never touch. Every step comes past here right before it
/// happens, with the real name of the real button, whatever Claude had in mind.
nonisolated enum HandRules {
    enum Verdict: Equatable {
        case go
        /// `key` is what your yes is for. For the whole talk, or only this once.
        case ask(title: String, words: String, key: String, isForTalk: Bool)
        case no(String)
    }

    /// Nobody but you comes here.
    private static let vaults: Set<String> = ["com.apple.passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.lastpass.lastpassmacdesktop", "com.dashlane.dashlanephonefinal", "org.keepassxc.keepassxc", "me.proton.pass.electron", "com.apple.wallet"]
    private static let vaultNames: Set<String> = ["passwords", "wachtwoorden", "keychain access", "sleutelhangertoegang", "1password", "bitwarden", "lastpass", "dashlane", "keepassxc", "proton pass"]
    /// In a terminal, a line of text can do anything. For commands it has walls of its own.
    private static let consoles: Set<String> = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty", "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "com.apple.scripteditor2", "com.apple.automator"]
    private static let consoleNames: Set<String> = ["terminal", "iterm", "iterm2", "warp", "ghostty", "kitty", "alacritty", "wezterm", "hyper", "script editor", "scripteditor", "automator"]
    /// Where your letters, your people and your pictures are. The terms say it only looks there if you ask.
    private static let private_: [String: [String]] = [
        "com.apple.mail": ["mail", "inbox", "bericht"], "com.microsoft.outlook": ["outlook", "mail", "inbox"], "com.readdle.smartemail-mac": ["spark", "mail"], "com.apple.mobilesms": ["message", "imessage", "sms", "text", "bericht", "berichten"],
        "net.whatsapp.whatsapp": ["whatsapp", "app", "bericht", "message"], "ru.keepcoder.telegram": ["telegram", "bericht", "message"], "org.telegram.desktop": ["telegram", "bericht", "message"], "org.whispersystems.signal-desktop": ["signal", "bericht", "message"],
        "com.tinyspeck.slackmacgap": ["slack", "bericht", "message"], "com.hnc.discord": ["discord", "bericht", "message"], "com.microsoft.teams2": ["teams", "bericht", "message"], "com.apple.addressbook": ["contact"], "com.apple.photos": ["photos", "foto"], "com.apple.facetime": ["facetime", "call", "bel"],
    ]
    private static let chats: Set<String> = ["com.apple.mobilesms", "net.whatsapp.whatsapp", "ru.keepcoder.telegram", "org.telegram.desktop", "org.whispersystems.signal-desktop", "com.tinyspeck.slackmacgap", "com.hnc.discord", "com.microsoft.teams2", "com.anthropic.claudefordesktop", "com.openai.chat"]
    private static let browsers = ["com.apple.safari", "com.google.chrome", "com.microsoft.edgemac", "com.brave.browser", "org.mozilla.firefox", "company.thebrowser", "com.vivaldi", "com.operasoftware", "org.chromium", "com.duckduckgo", "app.zen-browser"]
    /// Pages where return is only a new line.
    private static let writers = ["google docs", "google sheets", "google slides", "google documenten", "google spreadsheets", "notion", "word", "excel", "powerpoint", "overleaf", "figma", "codepen", "jupyter", "colab"]

    /// Where nobody looks along: passwords, and terminals.
    static func isVault(_ app: String) -> Bool { vaults.contains(app.lowercased()) }
    static func isConsole(_ app: String) -> Bool { consoles.contains(app.lowercased()) }
    /// A box for a password, a code or a card number, by its name.
    static func isCode(_ name: String) -> Bool { has(codes, name) }

    static func isBrowser(_ app: String) -> Bool { let a = app.lowercased(); return browsers.contains { a.hasPrefix($0) } }

    /// What a button would do that you can't easily take back, as a pattern for how its name starts.
    private static let heavy: [String] = [
        // Sending and putting things out there.
        "send", "e?mail (it|this|now)", "submit", "publish", "post", "tweet", "share( now| to| with)?", "reply all", "broadcast", "verzend(en)?", "verstuur", "versturen", "stuur", "indienen", "plaatsen", "publice(er|ren)", "delen", "senden", "absenden", "envoyer", "enviar", "publier", "publicar",
        // Money.
        "buy", "purchase", "pay", "order now", "order and pay", "order$", "(place|confirm|complete|submit) (my |your |the |an? )?(order|purchase|payment|booking|bid)", "checkout", "check out", "(proceed|continue|go) to (checkout|payment)", "subscribe", "start (my |your |free )*(trial|subscription)", "upgrade", "donate", "tip", "transfer", "withdraw", "deposit", "bid", "trade", "sell", "book", "reserve", "rent",
        "koop", "kopen", "nu kopen", "betaal", "betalen", "afrekenen", "bestel", "bestellen", "bestelling plaatsen", "abonne(er|ren)", "done(er|ren)", "overboeken", "overmaken", "boek", "boeken", "reserve(er|ren)", "huren", "bieden", "verkopen", "kaufen", "bezahlen", "acheter", "payer", "comprar", "pagar",
        // Throwing away.
        "delete", "remove", "erase", "clear (all|history|data|everything)", "empty", "move to (trash|bin|the trash|the bin)", "trash", "bin", "discard", "don.?t save", "destroy", "purge", "wipe", "reset", "uninstall", "unsubscribe", "unfriend", "unfollow", "block", "report", "leave (group|team|channel|server)", "close (my |your )?account", "deactivate", "disable", "revoke", "cancel (my |your |the )?(order|subscription|booking|membership|plan|reservation|account)", "replace", "overwrite", "revert",
        "verwijder(en)?", "wis(sen)?", "leeg", "legen", "prullenmand", "verplaats naar (de )?prullenmand", "bewaar niet", "niet bewaren", "niet opslaan", "vervang(en)?", "uitschrijven", "blokkeer", "blokkeren", "rapporteer", "opzeggen", "annule(er|ren) (bestelling|abonnement|boeking|reservering)", "löschen", "supprimer", "eliminar", "borrar",
        // Promises.
        "accept", "i accept", "agree", "i agree", "confirm", "authori[sz]e", "allow", "approve", "grant", "sign( and| now| here| document|$)", "sign up", "create (an? |my |your )?(new )?account", "register", "join", "enroll", "apply( now| for|$)", "install", "accepte(er|ren)", "akkoord", "ik ga akkoord", "bevestig(en)?", "sta toe", "toestaan", "goedkeuren", "onderteken(en)?", "registre(er|ren)", "account (aan)?maken", "aanmelden", "lid worden", "installe(er|ren)", "sollicite(er|ren)",
        // Other people, and the Mac itself.
        "call", "(audio|video|start|join) (call|meeting)", "facetime", "invite", "bel", "bellen", "videogesprek", "uitnodigen", "restart", "shut down", "log out", "sign out", "erase all", "format", "eject all", "herstart", "zet uit", "log uit", "uitloggen", "turn (on|off)",
    ]
    private static let heavyStart = try! NSRegularExpression(pattern: #"^(yes,? |ja,? |ok,? )?("# + heavy.joined(separator: "|") + #")(?![\p{L}\p{N}])"#, options: .caseInsensitive)
    /// "save and send" counts as well.
    private static let heavyLater = try! NSRegularExpression(pattern: #"(?:\band\b|&|\ben\b|\bund\b|\bet\b|\by\b|\+)\s*("# + heavy.prefix(90).joined(separator: "|") + #")(?![\p{L}\p{N}])"#, options: .caseInsensitive)
    /// In Dutch and German the verb comes last: "account verwijderen", "jetzt kaufen".
    private static let heavyEnd = try! NSRegularExpression(pattern: #"\s(verwijderen|wissen|legen|verzenden|versturen|plaatsen|betalen|kopen|bestellen|boeken|reserveren|huren|opzeggen|beëindigen|delen|publiceren|bevestigen|accepteren|goedkeuren|toestaan|ondertekenen|installeren|blokkeren|vervangen|overmaken|afrekenen|löschen|kaufen|bezahlen|buchen|senden|absenden|abschicken|kündigen|bestätigen|akzeptieren|zustimmen)$"#, options: .caseInsensitive)
    /// They sound heavy, and they aren't.
    private static let light = try! NSRegularExpression(pattern: #"cookie|^(accept|allow|agree to|accepteer|akkoord met) (all|alle|alles)$|^alle?s? (accepteren|toestaan|akzeptieren)$|^(filters?|zoekopdracht|zoekveld|invoer|opmaak) wissen$|^(order|sort|bin|book) by|^(order|post|send|book|call) (history|details|feedback|overview|log|office|mark)|^report (a )?(bug|abuse)?$|^share (a )?link$|^clear (search|filters?|input|field)|^reset (filters?|zoom|search|view)|^remove (filters?|formatting)|^block (quote|element)|^post(al)? ?code|^empty (state|cart is)|^format"#, options: .caseInsensitive)

    private static func has(_ r: NSRegularExpression, _ s: String) -> Bool { r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }

    /// Whether pressing something with this name is a thing you'd want to decide yourself.
    static func isHeavy(_ name: String, _ role: String) -> Bool {
        // Icons in front of a word, and signs behind it, don't change what it does.
        let n = name.trimmingCharacters(in: CharacterSet.letters.inverted).lowercased()
        guard !n.isEmpty else { return name.contains("🗑") }
        // A long line in a list, like the subject of a mail, isn't a button.
        let words = n.split(separator: " ").count
        if ["ListItem", "TreeItem", "Text", "Edit", "Image", "Group", ""].contains(role), words > 3 { return false }
        guard words <= 12, !has(light, n) else { return false }
        return has(heavyStart, n) || has(heavyLater, n) || words <= 5 && has(heavyEnd, n)
    }

    private static let codes = try! NSRegularExpression(pattern: #"password|passcode|passphrase|wachtwoord|passwort|mot de passe|contraseña|\bpin\b|pincode|\bcvc\b|\bcvv\b|security code|beveiligingscode|card ?number|kaartnummer|creditcard|credit card number|verification code|verificatiecode|one.?time|\botp\b|2fa|authenticat|recovery (code|phrase)|seed phrase|\bbsn\b|social security"#, options: .caseInsensitive)
    private static let search = try! NSRegularExpression(pattern: #"search|zoek|find|filter|address|adres|url|location|suche|recherche|buscar|go to|spotlight|query|vind"#, options: .caseInsensitive)
    private static let letters = try! NSRegularExpression(pattern: #"message|bericht|reply|antwoord|comment|reactie|reageer|chat|say something|write a|schrijf|type a|post|tweet|what'?s (on your mind|happening)|ask |prompt|nachricht|feedback|review"#, options: .caseInsensitive)

    private static let writes: Set<String> = ["setValue", "text", "pasteText"], presses: Set<String> = ["click", "activate", "selectItem", "setValue", "text", "pasteText", "key", "drag", "filePick", "reflex", "moveRel"]

    /// `words` is what you asked in this talk, and `front` is the app you were in when you called.
    static func judge(_ s: HandStep, words: String, front: String?) -> Verdict {
        let app = s.app.lowercased(), called = (s.called.isEmpty ? s.name : s.called).lowercased(), asked = words.lowercased(), place = s.called.isEmpty ? "this app" : s.called
        let base = called.hasSuffix(".app") ? String(called.dropLast(4)) : called

        // MARK: Places
        if app == "app.phota.mac" { return .no("That's Phota, your own home. You have other tools for that: use those.") }
        if vaults.contains(app) || s.op == "launch" && vaultNames.contains(base) { return .no("That's where the passwords are. You never go there. The user has to do that part.") }
        if consoles.contains(app) && presses.contains(s.op) || s.op == "launch" && consoleNames.contains(base) { return .no("You don't use a terminal with your hands. Use Bash: it has its own walls, and asks when it has to.") }
        if presses.contains(s.op), s.name.lowercased().contains("terminal"), s.role == "Edit" { return .no("That's a terminal. Use Bash instead: it has its own walls, and asks when it has to.") }
        if let words = private_[app], front?.lowercased() != called, !words.contains(where: { asked.contains($0) }) {
            return .ask(title: "may i look in \(place.lowercased())?", words: "you didn't mention it, and it's private", key: "in " + app, isForTalk: true)
        }
        if s.op == "look" { return .go }

        // MARK: Secrets
        if writes.contains(s.op), s.isSecret || has(codes, s.name) { return .no("That's for a password, a code or a card number. You never fill those in. Ask the user to do that part, and wait until they say it's done.") }

        // MARK: Files
        if s.op == "filePick" { return .ask(title: "may i put this file in \(place.lowercased())?", words: (s.path as NSString).lastPathComponent, key: "file " + s.path, isForTalk: false) }
        if s.op == "drag", app == "com.apple.finder" { return .ask(title: "may i move this?", words: s.name.isEmpty ? "in the finder" : s.name, key: "drag " + s.name, isForTalk: false) }

        // MARK: Keys
        if s.op == "key" { return judge(keys: s, app, place) }

        // MARK: Buttons
        if s.op == "reflex" || s.op == "click" && s.role.isEmpty && s.name.isEmpty {
            return .ask(title: "may i click by eye?", words: "i can't read the buttons in \(place.lowercased()), only see them", key: "eye " + app, isForTalk: true)
        }
        guard ["click", "activate", "selectItem"].contains(s.op) else { return .go }
        if s.button == "right" { return .go }
        // Changing how your Mac works is always up to you. Going through the pages isn't changing.
        if app == "com.apple.systempreferences", !["ListItem", "TreeItem", "Text", "TabItem", "Hyperlink", "MenuItem"].contains(s.role), !["back", "forward", "terug", "vooruit"].contains(s.name.lowercased()) {
            return .ask(title: "may i change this in system settings?", words: s.name.isEmpty ? s.title : s.name + (s.option.isEmpty ? "" : ": " + s.option), key: "press " + app + " " + s.name + s.option, isForTalk: false)
        }
        let name = s.op == "selectItem" ? s.option : s.name
        if isHeavy(name, s.role) || s.op != "selectItem" && isHeavy(s.name, s.role) {
            return .ask(title: "shall i press \"\(name.count > 40 ? name.prefix(38) + "..." : name)\"?", words: where_(s), key: "press " + app + " " + name.lowercased(), isForTalk: false)
        }
        return .go
    }

    /// The app, and the window in it.
    static func where_(_ s: HandStep) -> String {
        let t = s.title.count > 60 ? s.title.prefix(58) + "..." : s.title
        return "in " + (s.called.isEmpty ? "this app" : s.called) + (t.isEmpty || t.lowercased() == s.called.lowercased() ? "" : ", " + t)
    }

    private static func judge(keys s: HandStep, _ app: String, _ place: String) -> Verdict {
        var parts = s.keys.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.popLast() else { return .go }
        let m = Set(parts.map { ["command": "cmd", "meta": "cmd", "control": "ctrl", "option": "alt", "opt": "alt"][$0] ?? $0 }), isTyping = s.role == "Edit" || s.isLong
        func ask(_ title: String) -> Verdict { .ask(title: title, words: where_(s), key: "key \(app) \(s.keys.lowercased())", isForTalk: false) }
        if ["enter", "return"].contains(key) {
            if m.contains("cmd") || m.contains("ctrl") { return ask("shall i send it?") }
            if m.contains("shift") || m.contains("alt") || has(search, s.name) { return .go }
            if chats.contains(app) { return s.isEmpty && isTyping ? .go : ask("shall i send it?") }
            // On a page, return in a box for messages sends it. In a document it's a new line.
            if isBrowser(app), isTyping, !writers.contains(where: { s.title.lowercased().contains($0) }), s.isLong || has(letters, s.name) { return ask("shall i send it?") }
            return .go
        }
        if ["backspace", "delete", "back"].contains(key) {
            if m.contains("cmd"), m.contains("shift") || m.contains("alt") { return ask("shall i delete it for good?") }
            return isTyping ? .go : ask("shall i delete it?")
        }
        if app == "com.apple.mail", key == "d", m == ["cmd", "shift"] { return ask("shall i send it?") }
        if key == "q", m.contains("cmd"), m.count > 1 { return .no("That would log the user out or lock the Mac. Leave that to them.") }
        return .go
    }

    // MARK: Pages

    private static let engines = ["google.", "duckduckgo.com", "bing.com", "youtube.com", "wikipedia.org", "maps.apple.com", "ecosia.org", "startpage.com", "brave.com"]
    /// It may go to a page that you or a search gave it, to the front door of a site, and to a search. A long link of its
    /// own making could carry something along that you didn't mean to tell anyone.
    static func mayVisit(_ link: String, isKnown: Bool) -> Bool {
        guard let u = URL(string: link), let host = u.host()?.lowercased(), ["http", "https"].contains(u.scheme?.lowercased() ?? "") else { return false }
        if isKnown { return true }
        guard u.user() == nil else { return false }
        if engines.contains(where: { ("." + host).contains("." + $0) }) { return link.count < 300 }
        return u.query() == nil && u.fragment() == nil && u.path().count <= 60
    }

    /// Everything the hands can do. Anything else isn't passed on.
    static let steps: Set<String> = ["open", "navigate", "click", "fill", "fillForm", "select", "toggle", "type", "paste", "key", "scroll", "hover", "filePick", "wait", "waitFor", "assert", "pageText", "findVisual", "reflex", "scrollIntoView"]
}

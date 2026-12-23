import AppKit

/// The frog brings you its own updates: in a parcel, and only if you want it.
extension Host {
    /// What it says about it, on its label.
    var updateLine: String? {
        switch updater.state {
        case .fetching(_, let part): "getting the new me: \(Int(part * 100))%"
        case .unpacking: "unpacking myself"
        case .swapped: "back in a second!"
        case .ready where updater.news != nil: "there's a new me! click"
        default: nil
        }
    }

    /// "Update yourself", or the menu, or a click on the parcel.
    func askUpdate() {
        switch updater.state {
        case .fetching, .unpacking, .swapped, .looking: return mention("i'm on it", for: 2)
        case .ready(let r): return showUpdate(r)
        default: break
        }
        guard Updater.isFromGitHub else { return mention("you built me yourself, so there's nothing to get", for: 5) }
        mention("looking for a new me", for: 20)
        updater.look { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(let r?): self.mention("", for: 0); self.showUpdate(r)
            case .success(nil): self.frog.play(.wake); self.mention("i'm the newest there is: \(Updater.version)", for: 5)
            case .failure(let t): self.frog.play(.no); self.mention(t.words, for: 5)
            }
        }
    }

    func showUpdate(_ r: Updater.Release) {
        enterTalk()
        sounds.paper(true)
        paper.open(.terms, from: paperSpot, [.title("there's a new me"), .small("phota \(r.version). you have \(Updater.version)"), .gap(4), .text(Updater.plain(r.words)), .gap(3),
                                             .small("i get it from github, check that it's really me, and start again. everything stays where it is.")],
                   foot: .init(buttons: [.init(id: "swap-me", title: "yes, swap me", isMain: true), .init(id: "not-yet", title: "not now")]))
        say("There's a new Phota, \(r.version). Do you want it?")
    }

    func press(update id: String) -> Bool {
        switch id {
        case "swap-me":
            sounds.answer(true)
            leaveTalk()
            updater.swap { [weak self] in
                guard let self else { return Updater.startAgain() }
                self.sounds.tada(); self.frog.play(.wake)
                if !self.frog.isAloft { self.frog.hop(height: 60) }
                Task { try? await Task.sleep(for: .seconds(1.6)); Updater.startAgain() }
            }
        case "not-yet": sounds.answer(false); updater.wait(); leaveTalk()
        default: return false
        }
        return true
    }

    var updater: Updater { froggy.updater }

    /// It moved along, or it went wrong.
    func updateChanged() {
        if case .failed(let words) = updater.state { frog.play(.no); mention(words, for: 8); updater.recover() }
    }
}

extension Updater {
    /// The words on GitHub, for on its paper: without links, headings and how to install it.
    static func plain(_ words: String) -> String {
        var out: [String] = []
        for l in words.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if l.hasPrefix("---") || l.lowercased().contains("to open it the first time") { break }
            var l = l.replacing(#/!\[[^\]]*\]\([^)]*\)/#, with: "").replacing(#/\[([^\]]*)\]\([^)]*\)/#) { String($0.output.1) }
            if let m = l.prefixMatch(of: #/#+ */#) { l = "**" + l[m.range.upperBound...] + "**" }
            out.append(l)
        }
        return String(out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1600))
    }
}

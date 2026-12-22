#if DEBUG
import Foundation

/// For films: it sees what the film says you do, like "see click|Safari|AXButton|Export|756,300".
final class PretendEyes: Watching {
    static weak var now: PretendEyes?
    var onSight: (Sight) -> Void = { _ in }, onPrivate: (Bool) -> Void = { _ in }
    private var time = 0.0
    func start() { PretendEyes.now = self }
    func stop() async { PretendEyes.now = nil }

    func see(_ line: String) {
        let p = line.replacingOccurrences(of: "_", with: " ").split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard let kind = Sight.Kind(rawValue: p[0]) else { return }
        time += 3
        func part(_ n: Int) -> String { p.count > n ? p[n] : "" }
        let at = part(4).split(separator: ",").compactMap { Double($0) }
        var s = Sight(kind: kind, app: part(1), role: part(2), name: part(3), value: part(5), at: at.count == 2 ? CGPoint(x: at[0], y: at[1]) : nil, time: time)
        if kind == .page { s.page = s.name; s.name = "" }
        onSight(s)
    }
    func hide(_ isHidden: Bool) { onPrivate(isHidden) }
}
#endif

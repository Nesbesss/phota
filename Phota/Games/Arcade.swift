import Foundation
import JavaScriptCore

/// The box a game runs in. It's this same program, started once more just for the game, and before it reads a single line of
/// it, it gives up everything: no files, no internet, no other programs. All it can do is draw letters and hand them over.
enum Arcade {
    @_silgen_name("sandbox_init") nonisolated private static func closeDoors(_ profile: UnsafePointer<CChar>, _ flags: UInt64, _ trouble: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32

    /// Lines come in: first the game, and then for every step which keys are down. Pictures go out.
    static func run() -> Never {
        guard let first = readLine(strippingNewline: true), let j = try? JSONDecoder().decode(JSON.self, from: Data(first.utf8)), let box = JSContext() else { exit(2) }
        // Without Phota there's nobody to play for, not even in the middle of a loop that never ends.
        Thread.detachNewThread { while getppid() > 1 { usleep(400_000) }; _exit(0) }
        let w = Int(j["w"].number ?? 0), h = Int(j["h"].number ?? 0)
        guard (8...240).contains(w), (8...160).contains(h) else { exit(2) }
        var trouble: String?
        box.exceptionHandler = { _, e in
            guard trouble == nil else { return }
            let line = e?.objectForKeyedSubscript("line")?.toInt32() ?? 0
            trouble = (e?.toString() ?? "something went wrong") + (line > 0 ? " (line \(line))" : "")
        }
        // Warm it up first: after this it can't even read its own dictionaries anymore.
        _ = box.evaluateScript("new Date().toLocaleString(); 'x'.localeCompare('y'); (1.5).toLocaleString(); /a/u.test('a')")
        trouble = nil
        guard closeDoors("(version 1)(deny default)", 0, nil) == 0 else { say(2, "the box doesn't close"); exit(3) }

        box.evaluateScript("var __w = \(w), __h = \(h), __font = \(j["font"].line);")
        box.evaluateScript(j["box"].text ?? "")
        // On one line with the start of the game, so the line numbers are the ones of whoever wrote it.
        box.evaluateScript("var __game = (function () { " + (j["code"].text ?? "") + "\n;return { start: typeof start === 'function' ? start : null, step: typeof step === 'function' ? step : null }; })();", withSourceURL: URL(string: "game.js"))
        if trouble == nil, box.evaluateScript("!!(__game && __game.step)")?.toBool() != true { trouble = "there's no function step() in it" }
        if trouble == nil { box.evaluateScript("__begin()") }
        guard trouble == nil else { say(1, trouble!); exit(0) }

        let step = box.objectForKeyedSubscript("__step"), look = box.evaluateScript("(() => [__score, __beeps, __over === null ? 0 : 1])"), dots = box.evaluateScript("__p")
        while let line = readLine(strippingNewline: true) {
            let keys = line.split(separator: " ").compactMap { Int32($0) }
            guard keys.count == 2 else { continue }
            autoreleasepool {
                _ = step?.call(withArguments: [keys[0], keys[1]])
                guard trouble == nil else { return }
                let state = look?.call(withArguments: [])?.toArray() as? [NSNumber] ?? []
                guard state.count == 3, let at = JSObjectGetTypedArrayBytesPtr(box.jsGlobalContextRef, dots?.jsValueRef, nil) else { trouble = "it lost its screen"; return }
                var out = Data([0, UInt8(truncatingIfNeeded: state[1].intValue), UInt8(state[2].intValue), 0])
                withUnsafeBytes(of: Int32(clamping: state[0].intValue).littleEndian) { out.append(contentsOf: $0) }
                out.append(at.assumingMemoryBound(to: UInt8.self), count: w * h)
                send(out)
            }
            if let trouble { say(1, trouble); exit(0) }
        }
        exit(0)
    }

    /// Something went wrong, in words.
    private static func say(_ kind: UInt8, _ words: String) { send(Data([kind, 0, 0, 0, 0, 0, 0, 0]) + Data(words.prefix(400).utf8)) }
    private static func send(_ d: Data) {
        withUnsafeBytes(of: UInt32(d.count).littleEndian) { _ = fwrite($0.baseAddress!, 1, 4, stdout) }
        d.withUnsafeBytes { _ = fwrite($0.baseAddress!, 1, d.count, stdout) }
        fflush(stdout)
    }
}

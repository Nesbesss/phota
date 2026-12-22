import AppKit
import ApplicationServices

typealias Map = [String: Any]

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

struct Failure: Error { let message: String; init(_ m: String) { message = m } }
struct Cancelled: Error {}

/// Monotonic milliseconds.
func nowMs() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

extension Dictionary where Key == String, Value == Any {
    func str(_ k: String) throws -> String {
        guard let s = self[k] as? String, !s.isEmpty else { throw Failure("Expected a string: \(k)") }
        return s
    }
    func str(_ k: String, _ fallback: String) -> String { self[k] as? String ?? fallback }
    func flag(_ k: String) -> Bool { (self[k] as? NSNumber)?.boolValue ?? false }
    func has(_ k: String) -> Bool { self[k] != nil }
    func num(_ k: String) throws -> Int {
        guard let n = self[k] as? NSNumber else { throw Failure("Expected an integer: \(k)") }
        return n.intValue
    }
    func num(_ k: String, _ fallback: Int) -> Int { (self[k] as? NSNumber)?.intValue ?? fallback }
}

func box(_ r: CGRect) -> Map {
    ["x": Int(r.minX.rounded(.down)), "y": Int(r.minY.rounded(.down)),
     "w": Int(r.width.rounded(.up)), "h": Int(r.height.rounded(.up))]
}

/// One session per process. The worker thread runs batches, the main thread
/// owns the overlay and the Esc tap, so Stop works while a batch is running.
enum Session {
    static let marker: Int64 = 0x4E41_5353
    private static let lock = NSCondition()
    private static var _reason: String?
    private static var batchActive = false
    static var dispatchAt = -1.0
    static var dispatchSeq = 0
    static var attempted = false
    static var fatal: String?

    static var reason: String? { lock.lock(); defer { lock.unlock() }; return _reason }

    static func stop(_ why: String) {
        lock.lock()
        if _reason == nil { _reason = why }
        lock.broadcast()
        let busy = batchActive
        lock.unlock()
        // Give a running batch a moment to release a held button or key.
        let grace = busy ? 0.45 : 0
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) { exitNow() }
    }

    static var busy: Bool { lock.lock(); defer { lock.unlock() }; return batchActive }
    static func setBatch(_ on: Bool) { lock.lock(); batchActive = on; lock.unlock() }

    static func check() throws { if reason != nil { throw Cancelled() } }

    /// Cancellable sleep.
    static func pause(_ ms: Double) throws {
        let until = Date(timeIntervalSinceNow: ms / 1000)
        lock.lock()
        while _reason == nil, lock.wait(until: until) {}
        lock.unlock()
        try check()
    }

    static func noteDispatch() {
        attempted = true
        dispatchSeq = Dirty.sequence
        dispatchAt = nowMs()
    }

    private static let outLock = NSLock()
    static func send(_ value: Map) {
        guard let data = try? JSONSerialization.data(withJSONObject: value) else {
            sendRaw(Data(#"{"error":"Could not encode the result.","completed":0}"#.utf8)); return
        }
        sendRaw(data)
    }
    private static func sendRaw(_ data: Data) {
        outLock.lock(); defer { outLock.unlock() }
        var line = data; line.append(10)
        line.withUnsafeBytes { p in
            var off = 0
            while off < p.count {
                let n = write(1, p.baseAddress! + off, p.count - off)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return }
                off += n
            }
        }
    }

    /// Held for the whole session, so only one owns the desktop.
    static var lockFile: Int32 = -1
    private static let once = NSLock()
    static func exitNow() {
        guard once.try() else { return }
        Input.releaseHeld()
        Apps.restoreAccessibility()
        var out: Map = ["stopped": reason ?? "closed"]
        if let f = fatal { out["error"] = f }
        // Input has ended, so the next session may start while the island folds away.
        // A batch that is still stuck in a call keeps the desktop until this process is gone.
        if !busy, lockFile >= 0 { close(lockFile); lockFile = -1 }
        send(out)
        let why = reason
        DispatchQueue.main.async { Overlay.hide(why) { exit(0) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.2) { exit(0) }
    }
}

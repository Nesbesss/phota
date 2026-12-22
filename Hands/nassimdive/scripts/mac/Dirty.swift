import AppKit
import ApplicationServices

/// Counts accessibility notifications per app, so a settle can wait for the
/// app's own reaction instead of sleeping for a fixed time.
enum Dirty {
    private static let lock = NSLock()
    private static var seq = 0
    private static var last: [pid_t: (seq: Int, at: Double)] = [:]
    private static var observers: [pid_t: AXObserver] = [:]
    private static var loop: CFRunLoop?

    static func start() {
        let ready = DispatchSemaphore(value: 0)
        let t = Thread {
            loop = CFRunLoopGetCurrent()
            let port = NSMachPort()
            RunLoop.current.add(port, forMode: .default)
            ready.signal()
            while true { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
        t.name = "nassimdive events"
        t.qualityOfService = .userInteractive
        t.start()
        ready.wait()
    }

    static var sequence: Int { lock.lock(); defer { lock.unlock() }; return seq }
    static func snapshot(_ pid: pid_t) -> (seq: Int, at: Double) {
        lock.lock(); defer { lock.unlock() }
        return last[pid] ?? (0, -1e12)
    }
    fileprivate static func note(_ pid: pid_t) {
        lock.lock(); seq += 1; last[pid] = (seq, nowMs()); lock.unlock()
    }

    static func observe(_ pid: pid_t, _ app: AXUIElement) {
        guard observers[pid] == nil, let loop else { return }
        var made: AXObserver?
        guard AXObserverCreate(pid, { _, el, _, _ in
            var p: pid_t = 0
            if AXUIElementGetPid(el, &p) == .success { Dirty.note(p) }
        }, &made) == .success, let ob = made else { return }
        for n in [kAXValueChangedNotification, kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification,
                  kAXLayoutChangedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification, kAXTitleChangedNotification,
                  kAXSelectedChildrenChangedNotification, kAXSelectedRowsChangedNotification, kAXRowCountChangedNotification,
                  kAXMenuOpenedNotification, kAXMenuClosedNotification, kAXWindowCreatedNotification, kAXSheetCreatedNotification,
                  kAXSelectedTextChangedNotification, kAXResizedNotification, kAXMovedNotification,
                  "AXLoadComplete", "AXLiveRegionChanged", "AXLiveRegionCreated", "AXExpandedChanged", "AXInvalidStatusChanged"] {
            AXObserverAddNotification(ob, app, n as CFString, nil)
        }
        CFRunLoopAddSource(loop, AXObserverGetRunLoopSource(ob), .defaultMode)
        CFRunLoopWakeUp(loop)
        observers[pid] = ob
    }
}

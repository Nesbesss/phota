import AppKit
import CoreServices

/// Talks to a music app that is already on your Mac, the way AppleScript does. No account, no password, no internet:
/// one app asks another one to press play.
nonisolated struct Remote: Sendable {
    enum App: String, Sendable, CaseIterable {
        case spotify = "com.spotify.client", music = "com.apple.Music"
        var name: String { self == .spotify ? "Spotify" : "Music" }
        /// Its commands are written with these four letters.
        fileprivate var suite: String { self == .spotify ? "spfy" : "hook" }
    }

    struct Failure: Error { let code: Int }

    let app: App

    var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.rawValue) != nil }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: app.rawValue).isEmpty }

    // MARK: Permission

    enum Access { case allowed, denied, unknown, closed }

    /// macOS asks you once if Phota may do this. With `ask`, this waits for your answer.
    func access(ask: Bool) -> Access {
        let target = NSAppleEventDescriptor(bundleIdentifier: app.rawValue)
        switch Int(AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)) {
        case 0: return .allowed
        case Int(errAEEventNotPermitted): return .denied
        case Int(procNotFound): return .closed
        default: return .unknown
        }
    }

    // MARK: Asking and telling

    /// A property of the app, or of something in it: `get("pTrk", "pnam")` is the name of the current track.
    func get(_ path: String...) throws -> NSAppleEventDescriptor { try send("core", "getd", [(keyDirectObject, Remote.property(path))]) }

    func set(_ property: String, to value: NSAppleEventDescriptor) throws {
        _ = try send("core", "setd", [(keyDirectObject, Remote.property([property])), (keyAEData, value)])
    }

    /// One of its own commands, like "Next".
    func tell(_ command: String, _ what: NSAppleEventDescriptor? = nil) throws { _ = try send(app.suite, command, what.map { [(keyDirectObject, $0)] } ?? []) }

    private func send(_ suite: String, _ command: String, _ values: [(AEKeyword, NSAppleEventDescriptor)]) throws -> NSAppleEventDescriptor {
        let event = Remote.event(suite, command, values, to: NSAppleEventDescriptor(bundleIdentifier: app.rawValue))
        do {
            let answer = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 3)
            if let code = answer.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, code != 0 { throw Failure(code: Int(code)) }
            return answer.paramDescriptor(forKeyword: keyDirectObject) ?? .null()
        } catch let error as NSError where !(error is Failure) { throw Failure(code: error.code) }
    }

    static func event(_ suite: String, _ command: String, _ values: [(AEKeyword, NSAppleEventDescriptor)], to target: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(command), targetDescriptor: target, returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        for (key, value) in values { event.setParam(value, forKeyword: key) }
        return event
    }

    /// "The name of the current track", in the shape that apps understand.
    static func property(_ path: [String]) -> NSAppleEventDescriptor {
        path.reduce(.null()) { from, name in
            let p = NSAppleEventDescriptor.record()
            p.setDescriptor(NSAppleEventDescriptor(typeCode: code("prop")), forKeyword: AEKeyword(keyAEDesiredClass))
            p.setDescriptor(NSAppleEventDescriptor(enumCode: code("prop")), forKeyword: AEKeyword(keyAEKeyForm))
            p.setDescriptor(NSAppleEventDescriptor(typeCode: code(name)), forKeyword: AEKeyword(keyAEKeyData))
            p.setDescriptor(from, forKeyword: AEKeyword(keyAEContainer))
            return p.coerce(toDescriptorType: DescType(typeObjectSpecifier)) ?? p
        }
    }

    static func code(_ s: String) -> FourCharCode { s.padding(toLength: 4, withPad: " ", startingAt: 0).utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}

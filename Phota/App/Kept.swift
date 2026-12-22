import Foundation

/// The small things the app remembers: where you put things, which key is the frog's, if you've met.
enum Kept {
    static let store: UserDefaults = {
        #if DEBUG
        // Tests have a memory of their own, so they never touch yours.
        let real = UserDefaults.standard
        if let cache = real.string(forKey: "cache") ?? real.string(forKey: "home") ?? real.string(forKey: "film") {
            let name = "phota.test." + URL(filePath: cache).lastPathComponent
            if let other = UserDefaults(suiteName: name) {
                if !real.bool(forKey: "keep") { other.removePersistentDomain(forName: name) }
                other.register(defaults: ["met": real.bool(forKey: "met")])
                return other
            }
        }
        #endif
        return .standard
    }()
}

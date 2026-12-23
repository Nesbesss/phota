import AppKit
import ImageIO
import UniformTypeIdentifiers

/// What you chose about how it all looks: the colour of the frog, what it wears, and what's behind everything.
struct Looks: Equatable {
    enum Skin: String, CaseIterable {
        case green, blue, pink, golden, albino
        /// Its skin, the darker side of it, its belly and its throat. Nothing for the frog as it was drawn.
        var paint: (skin: UInt32, dark: UInt32, belly: UInt32, throat: UInt32)? {
            switch self {
            case .green: nil
            case .blue: (0x3D9BE9, 0x2562A8, 0xD6F0FA, 0x8FD9F2)
            case .pink: (0xFF8FA3, 0xCF4F78, 0xFFE6DF, 0xFFC4CE)
            case .golden: (0xFFC23C, 0xB87414, 0xFFF3CF, 0xFFE38A)
            case .albino: (0xF2D9D3, 0xC79C9A, 0xFFF7F0, 0xFFB9B9)
            }
        }
    }

    enum Outfit: String, CaseIterable {
        case nothing, tophat = "top hat", helmet, detective, nightcap, shades, phones = "headphones", glasses
        /// The part of frog.svg. Shades and headphones have a place of their own.
        var hat: String? { switch self { case .tophat: "tophat"; case .helmet: "helmet"; case .detective: "detective"; case .nightcap: "nightcap"; case .glasses: "spectacles"; default: nil } }
    }

    enum Age: String, CaseIterable { case growing = "as i grow", tadpole, little = "little frog", grown = "grown up" }

    enum Scene: String, CaseIterable { case plain, sunset, pond, snow, space, day = "time of day", photo = "a photo" }

    var skin = Skin.green, outfit = Outfit.nothing, scene = Scene.plain, age = Age.growing
    /// Goes up with every new photo, so it gets painted again.
    var photo = 0

    /// How it looks right now. Whoever draws something compares it with what they drew last.
    static var now: Looks = {
        let s = Kept.store
        return Looks(skin: s.string(forKey: "look.skin").flatMap(Skin.init) ?? .green, outfit: s.string(forKey: "look.outfit").flatMap(Outfit.init) ?? .nothing, scene: s.string(forKey: "look.scene").flatMap(Scene.init) ?? .plain, age: s.string(forKey: "look.age").flatMap(Age.init) ?? .growing)
    }() {
        didSet {
            Kept.store.set(now.skin.rawValue, forKey: "look.skin")
            Kept.store.set(now.outfit.rawValue, forKey: "look.outfit")
            Kept.store.set(now.scene.rawValue, forKey: "look.scene")
            Kept.store.set(now.age.rawValue, forKey: "look.age")
        }
    }

    // MARK: Your own photo

    /// A small copy, so it's still there when you move or erase the photo itself.
    static let copy: URL = {
        var folder = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Phota", directoryHint: .isDirectory)
        #if DEBUG
        if let other = UserDefaults.standard.string(forKey: "cache") { folder = URL(filePath: other, directoryHint: .isDirectory) }
        #endif
        return folder.appending(path: "background.png")
    }()

    /// False if it can't be read.
    static func keep(_ photo: URL) -> Bool {
        let small: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1024]
        guard let source = CGImageSourceCreateWithURL(photo as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, small as CFDictionary) else { return false }
        try? FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let out = CGImageDestinationCreateWithURL(copy as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out)
    }

    /// Asks for a photo. Nothing happens if you change your mind.
    static func choosePhoto(then done: @escaping (Bool) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Pick a photo for the background"
        panel.prompt = "Use This"
        panel.level = .modalPanel
        NSApp.activate()
        panel.begin { answer in
            guard answer == .OK, let url = panel.url else { return }
            done(keep(url))
        }
    }
}

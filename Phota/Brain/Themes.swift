import Accelerate
import Foundation
import Vision

/// The things the frog knows a word for. It mumbles them while it dreams, and they become the highlights of the main menu.
nonisolated struct Theme: Sendable {
    var name: String
    /// What it looks like, for the brain.
    var look: String
    /// How nice it is to see again: 1 for memories, 0 for paperwork.
    var joy: Float

    static let all: [Theme] = [
        // People
        .init(name: "friends", look: "a group of friends together", joy: 1), .init(name: "portraits", look: "a portrait of a person", joy: 0.9), .init(name: "selfies", look: "a selfie", joy: 0.9),
        .init(name: "babies", look: "a baby", joy: 1), .init(name: "kids", look: "children playing", joy: 1), .init(name: "weddings", look: "a wedding", joy: 1),
        .init(name: "parties", look: "people at a party", joy: 1), .init(name: "concerts", look: "a concert with stage lights", joy: 1), .init(name: "sports", look: "people playing sports", joy: 0.9),
        // Animals
        .init(name: "dogs", look: "a dog", joy: 1), .init(name: "cats", look: "a cat", joy: 1), .init(name: "birds", look: "a bird", joy: 0.9), .init(name: "horses", look: "a horse", joy: 0.9),
        .init(name: "frogs", look: "a frog", joy: 1), .init(name: "fish", look: "fish under water", joy: 0.9), .init(name: "farm animals", look: "cows and sheep in a field", joy: 0.9), .init(name: "wild animals", look: "a wild animal", joy: 0.9), .init(name: "insects", look: "an insect", joy: 0.7),
        // Places
        .init(name: "the sea", look: "the sea and a beach", joy: 1), .init(name: "mountains", look: "mountains", joy: 1), .init(name: "forests", look: "a forest", joy: 1), .init(name: "lakes", look: "a lake or a river", joy: 0.9),
        .init(name: "sunsets", look: "a sunset", joy: 1), .init(name: "snow", look: "snow in winter", joy: 1), .init(name: "city lights", look: "a city at night", joy: 1), .init(name: "streets", look: "a city street", joy: 0.8),
        .init(name: "buildings", look: "the architecture of a building", joy: 0.7), .init(name: "gardens", look: "a garden", joy: 0.8), .init(name: "interiors", look: "the interior of a living room", joy: 0.6), .init(name: "the sky", look: "clouds in the sky", joy: 0.9),
        .init(name: "space", look: "planets and stars in space", joy: 0.8), .init(name: "swimming", look: "a swimming pool", joy: 0.9), .init(name: "from the air", look: "a landscape seen from the air", joy: 0.9),
        // Food
        .init(name: "food", look: "a plate of food", joy: 0.9), .init(name: "cakes", look: "a cake", joy: 1), .init(name: "coffee", look: "a cup of coffee", joy: 0.8), .init(name: "drinks", look: "a glass with a drink", joy: 0.7), .init(name: "fruit", look: "fruit", joy: 0.7), .init(name: "pizza", look: "a pizza", joy: 0.9),
        // Things
        .init(name: "flowers", look: "flowers", joy: 0.9), .init(name: "cars", look: "a car", joy: 0.8), .init(name: "bikes", look: "a bicycle", joy: 0.8), .init(name: "motorbikes", look: "a motorcycle", joy: 0.8), .init(name: "planes", look: "an airplane", joy: 0.8),
        .init(name: "trains", look: "a train", joy: 0.8), .init(name: "boats", look: "a boat", joy: 0.9), .init(name: "shoes", look: "a pair of shoes", joy: 0.5), .init(name: "clothes", look: "fashion, clothes on a model", joy: 0.5), .init(name: "toys", look: "a toy", joy: 0.7),
        .init(name: "music", look: "a musical instrument", joy: 0.8), .init(name: "books", look: "a book", joy: 0.4), .init(name: "gadgets", look: "an electronic device, a product photo", joy: 0.4), .init(name: "fire", look: "fire and flames", joy: 0.7), .init(name: "robots", look: "a robot", joy: 0.7),
        // Made by someone
        .init(name: "drawings", look: "a drawing", joy: 0.7), .init(name: "paintings", look: "a painting", joy: 0.7), .init(name: "posters", look: "a poster with typography", joy: 0.5), .init(name: "3d renders", look: "a 3d render of an object", joy: 0.6), .init(name: "characters", look: "a cartoon character", joy: 0.7),
        .init(name: "pixel art", look: "pixel art", joy: 0.8), .init(name: "games", look: "a screenshot of a video game", joy: 0.6), .init(name: "memes", look: "a funny meme with text", joy: 0.6), .init(name: "colours", look: "an abstract colourful gradient", joy: 0.4), .init(name: "patterns", look: "a seamless pattern or texture", joy: 0.2),
        // Paperwork
        .init(name: "logos", look: "a logo", joy: 0.1), .init(name: "icons", look: "a small icon", joy: 0), .init(name: "apps", look: "a screenshot of a phone app", joy: 0.1), .init(name: "websites", look: "a screenshot of a website", joy: 0.1), .init(name: "code", look: "a screenshot of programming code", joy: 0),
        .init(name: "chats", look: "a screenshot of text messages", joy: 0), .init(name: "maps", look: "a map", joy: 0.1), .init(name: "charts", look: "a chart with numbers", joy: 0), .init(name: "papers", look: "a document with text", joy: 0), .init(name: "receipts", look: "a receipt", joy: 0),
    ]
}

/// Knows what every theme looks like to the brain.
nonisolated final class Themes: Sendable {
    let looks: [[Float]]
    /// The average of all themes. See `Search`.
    let usual: [Float]

    /// Has to read a few dozen sentences, which takes about half a second.
    init?(_ brain: Brain) async {
        var looks: [[Float]] = []
        for t in Theme.all { guard let v = await brain.read(t.look) else { return nil }; looks.append(v) }
        let usual = looks.dropFirst().reduce(looks[0]) { vDSP.add($0, $1) }.map { $0 / Float(looks.count) }
        self.usual = usual
        self.looks = looks.map { vDSP.add(multiplication: (usual, -0.5), $0) }
    }

    /// The word that fits a photo best, or nil if none really does.
    func word(for print: Print) -> Int? {
        let numbers = print.numbers.map { Float($0) * print.step }
        let best = looks.indices.map { ($0, vDSP.dot(looks[$0], numbers)) }.max { $0.1 < $1.1 }!
        return best.1 > 0.065 ? best.0 : nil
    }
}

/// Apple's own idea of what makes a photo beautiful, from -1 to 1. Things like receipts and screenshots get -1.
nonisolated enum Beauty {
    static func judge(_ image: CGImage) async -> Float? {
        guard let r = try? await CalculateImageAestheticsScoresRequest().perform(on: image) else { return nil }
        return r.isUtility ? -1 : r.overallScore
    }
}

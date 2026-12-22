import CoreGraphics
import Foundation
import Metal
import simd

/// The photos on a card, one after the other. They stay on this Mac: the frog only knows the words you gave it.
final class Slides {
    private var now: (texture: any MTLTexture, aspect: Double, since: Double)?, before: (any MTLTexture, Double)?
    private var time = 0.0, isLoading = false, item = -1
    private static let rest = 6.0

    /// True if there's something new to see.
    func step(_ dt: Double, _ card: Card, calm: Bool, load: @escaping (Int) async -> (any MTLTexture, Double)?) -> Bool {
        time += dt
        if card.photos.isEmpty { now = nil; before = nil; item = -1; return false }
        let isDue = now.map { time - $0.since > Slides.rest && card.photos.count > 1 } ?? true
        if isDue, !isLoading {
            isLoading = true
            if now != nil { card.shown = (card.shown + 1) % card.photos.count }
            let i = card.photos[card.shown % card.photos.count]
            Task {
                let new = await load(i)
                isLoading = false
                if let new { before = now.map { ($0.texture, $0.aspect) }; now = (new.0, new.1, time); item = i } else if card.photos.count > 1 { card.photos.removeAll { $0 == i }; card.shown = 0 } else { now?.since = time }
            }
        }
        return now.map { time - $0.since < 0.6 } ?? false
    }

    /// In a frame on the card. It comes out of big pixels, like everywhere else.
    func draw(_ pen: Renderer.Pen, in r: CGRect, clip: CGRect? = nil, calm: Bool) {
        guard let now, r.width > 4, r.height > 4 else { return }
        let seen = clip.map { r.intersection($0) } ?? r
        guard !seen.isNull, seen.height > 2 else { return }
        var crop = Photo.middle(Float(now.aspect), shape: Float(r.width / r.height))
        crop.y += crop.w * Float((seen.minY - r.minY) / r.height); crop.w *= Float(seen.height / r.height)
        var p = Photo(center: SIMD2(Float(seen.midX), Float(seen.midY)), size: SIMD2(Float(seen.width), Float(seen.height)))
        p.crop = crop
        let k = calm ? 1 : clamp((time - now.since) / 0.5)
        p.blocks = k >= 1 ? 0 : Float(exp2(2 + (k * 5).rounded(.down)))
        pen.photo(p, now.texture)
    }
}

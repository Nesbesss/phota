import Accelerate
import CoreGraphics
import CoreML
import CoreVideo
import Foundation

/// What a picture or a sentence is about, as 768 small numbers. When two of these point the same way they're about the
/// same thing, so "a dog on the beach" ends up right next to your photo of one.
nonisolated struct Print: Sendable {
    static let count = 768
    var numbers: [Int8]
    /// What one step of a number is worth.
    var step: Float

    init(_ v: [Float]) {
        let most = max(vDSP.maximumMagnitude(v), 1e-9)
        step = most / 127
        numbers = v.map { Int8(($0 / most * 127).rounded()) }
    }

    init(numbers: [Int8], step: Float) { self.numbers = numbers; self.step = step }

    /// The average of several, for a video.
    init(of all: [Print]) {
        var sum = [Float](repeating: 0, count: Print.count)
        for p in all { for i in sum.indices { sum[i] += Float(p.numbers[i]) * p.step } }
        self.init(vDSP.divide(sum, max(1e-9, vDSP.sumOfSquares(sum).squareRoot())))
    }
}

/// The part that understands pictures and questions. It's a small open model (SigLIP 2, by Google) that comes with the app:
/// it runs on the Neural Engine of this Mac, and nothing you own ever leaves it.
nonisolated final class Brain: @unchecked Sendable {
    /// Pictures are looked at in a square of this many pixels.
    static let side = 256
    private static let color = CGColorSpace(name: CGColorSpace.sRGB)!

    private let words: Words?
    // Core ML answers several threads at once, as long as they wait for it.
    private let eye: Task<Sent<MLModel>?, Never>, ear: Task<Sent<MLModel>?, Never>

    init(bundle: Bundle = .main) {
        words = bundle.url(forResource: "Words", withExtension: "bin").flatMap(Words.init)
        func load(_ name: String, _ units: MLComputeUnits) -> Task<Sent<MLModel>?, Never> {
            let url = bundle.url(forResource: name, withExtension: "mlmodelc")
            return Task.detached(priority: .userInitiated) {
                guard let url else { return nil }
                let how = MLModelConfiguration()
                how.computeUnits = units
                return (try? await MLModel.load(contentsOf: url, configuration: how)).map(Sent.init)
            }
        }
        #if arch(arm64)
        eye = load("Eye", .cpuAndNeuralEngine)
        #else
        eye = load("Eye", .all)
        #endif
        // One question at a time is nothing for the processor, and it's ready much sooner.
        ear = load("Ear", .cpuOnly)
    }

    /// False if the app came without its model. Then you can still find photos by name and date.
    var isThere: Bool { words != nil && Bundle.main.url(forResource: "Eye", withExtension: "mlmodelc") != nil }

    /// Waits until it's ready to look. The very first time, macOS needs a few seconds to prepare the model.
    func isAwake() async -> Bool { await eye.value != nil }

    // MARK: Looking

    /// Looks at a picture. Call it from a thread of your own: it waits for the answer.
    func look(at image: CGImage) -> Print? {
        guard let picture = Brain.square(image) else { return nil }
        final class Box: @unchecked Sendable { var print: Print? }
        let box = Box(), done = DispatchSemaphore(value: 0), sent = Sent(value: picture)
        Task.detached(priority: .userInitiated) { [self] in
            box.print = await look(sent)
            done.signal()
        }
        done.wait()
        return box.print
    }

    @concurrent private func look(_ picture: Sent<CVPixelBuffer>) async -> Print? {
        guard let model = await eye.value?.value, let input = try? MLDictionaryFeatureProvider(dictionary: ["picture": MLFeatureValue(pixelBuffer: picture.value)]) else { return nil }
        return (try? await model.prediction(from: input)).flatMap(Brain.numbers).map(Print.init)
    }

    /// The whole picture pressed into a square, which is how the model learned to look. See-through parts become white.
    private static func square(_ image: CGImage) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &made)
        guard let made else { return nil }
        CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(made), width: side, height: side, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(made), space: color,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: side, height: side)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(all)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: all)
        return made
    }

    // MARK: Listening

    /// What a sentence is about. Nil if the app came without its model.
    @concurrent func read(_ sentence: String) async -> [Float]? {
        guard let words, let model = await ear.value?.value else { return nil }
        let meaning = words.meaning(words.pieces(sentence))
        guard let input = try? MLMultiArray(shape: [1, Words.size as NSNumber, 1, Words.length as NSNumber], dataType: .float16) else { return nil }
        let across = input.strides[1].intValue, along = input.strides[3].intValue
        input.withUnsafeMutableBufferPointer(ofType: Float16.self) { p, _ in
            for w in 0..<Words.length { for k in 0..<Words.size { p[k * across + w * along] = Float16(meaning[w * Words.size + k]) } }
        }
        guard let feed = try? MLDictionaryFeatureProvider(dictionary: ["words": MLFeatureValue(multiArray: input)]) else { return nil }
        return (try? await model.prediction(from: feed)).flatMap(Brain.numbers)
    }

    private static func numbers(_ answer: MLFeatureProvider) -> [Float]? {
        answer.featureValue(for: "print")?.multiArrayValue.map { a in a.withUnsafeBufferPointer(ofType: Float16.self) { $0.map(Float.init) } }
    }
}

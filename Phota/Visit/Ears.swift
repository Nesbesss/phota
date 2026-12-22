import AppKit
@preconcurrency import AVFoundation
import Speech

/// Turns your voice into words, right here on this Mac. It hears nothing until you hold the key, and it stops when you
/// let go. Nothing you say is kept, and nothing goes to the internet.
///
/// If your Mac knows more than one language, it listens in two of them at once, and takes the one that makes sense.
final class Ears {
    enum Trouble: Error { case tooOld, denied, noMicrophone, noLanguage }

    /// What it thinks you've said so far, and how loud you are, 0 to 1.
    private(set) var guess = ""
    var level: Double { source?.level ?? 0 }
    private(set) var isOn = false
    /// It's getting a language it doesn't have yet. That only happens once.
    private(set) var isFetching = false

    private var source: (any Microphone)?, listening: Listening?, turn = 0

    /// Whether macOS lets it hear you. Nil if it hasn't asked you yet.
    static var isAllowed: Bool? {
        #if DEBUG
        if let answer = UserDefaults.standard.string(forKey: "ears") { return answer != "no" }
        #endif
        return switch AVCaptureDevice.authorizationStatus(for: .audio) { case .authorized: true; case .notDetermined: nil; default: false }
    }
    static func ask() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func start() async throws {
        guard #available(macOS 26, *) else { throw Trouble.tooOld }
        guard Ears.isAllowed == true else { throw Trouble.denied }
        cancel()
        isOn = true; turn += 1
        let mine = turn
        do {
            // The microphone goes on right away. What you say before the rest is ready waits in line.
            let (sound, line) = AsyncStream<Chunk>.makeStream()
            let source = try Ears.microphone { line.yield($0) } done: { line.finish() }
            self.source = source
            source.start()
            let l = Hearing { [weak self] in self?.guess = $0 } fetching: { [weak self] in self?.isFetching = $0 }
            listening = l
            try await l.start(sound)
            // You let go already?
            guard mine == turn else { return l.cancel() }
        } catch {
            if mine == turn { cancel() }
            throw error
        }
    }

    /// You're done. It takes a moment to be sure about the last words.
    func stop() async -> String {
        guard isOn else { return "" }
        isOn = false
        source?.stop()
        // The last word still has to come out of the microphone.
        let words = await listening?.finish() ?? ""
        source = nil; listening = nil; guess = ""
        return words
    }

    func cancel() {
        turn += 1
        isOn = false; guess = ""; isFetching = false
        source?.stop(); listening?.cancel()
        source = nil; listening = nil
    }

    private static func microphone(_ heard: @escaping @Sendable (Chunk) -> Void, done: @escaping @Sendable () -> Void) throws -> any Microphone {
        #if DEBUG
        // Tests listen to a recording.
        if let path = UserDefaults.standard.string(forKey: "ears") { return try Recording(path, heard, done) }
        #endif
        return try RealMicrophone(heard, done)
    }
}

/// A bit of sound: 16000 numbers a second.
nonisolated struct Chunk: Sendable { var samples: [Int16]; static let rate = 16000.0 }

nonisolated private protocol Microphone: AnyObject, Sendable {
    var level: Double { get }
    func start()
    func stop()
}

/// How loud it is right now. It jumps up and falls slowly, like the needle on a tape deck.
nonisolated private final class Loudness: @unchecked Sendable {
    private let lock = NSLock(); private var value = 0.0
    var now: Double { lock.withLock { value } }
    func hear(_ samples: [Int16]) {
        guard !samples.isEmpty else { return }
        let power = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count), db = 10 * log10(max(power, 1) / (32768 * 32768))
        let k = min(1, max(0, (db + 50) / 42))
        lock.withLock { value = max(k, value * 0.86) }
    }
}

/// The microphone of your Mac.
nonisolated private final class RealMicrophone: NSObject, Microphone, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession(), queue = DispatchQueue(label: "ears", qos: .userInteractive), loudness = Loudness()
    private let heard: @Sendable (Chunk) -> Void, done: @Sendable () -> Void
    var level: Double { loudness.now }

    init(_ heard: @escaping @Sendable (Chunk) -> Void, _ done: @escaping @Sendable () -> Void) throws {
        self.heard = heard; self.done = done
        super.init()
        guard let device = RealMicrophone.best, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { throw Ears.Trouble.noMicrophone }
        session.addInput(input)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: Chunk.rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw Ears.Trouble.noMicrophone }
        session.addOutput(output)
    }

    /// The one you chose in System Settings. But wireless headphones sound awful once their microphone is on, so then
    /// it takes the one in the Mac, if there is one.
    private static var best: AVCaptureDevice? {
        let usual = AVCaptureDevice.default(for: .audio), wireless: Set<Int32> = [Int32(bitPattern: kAudioDeviceTransportTypeBluetooth), Int32(bitPattern: kAudioDeviceTransportTypeBluetoothLE)]
        guard let usual, wireless.contains(usual.transportType) else { return usual }
        return AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) } ?? usual
    }

    func start() { queue.async { [session] in session.startRunning() } }
    /// A tiny bit later, so the end of your last word is still on it.
    func stop() { queue.asyncAfter(deadline: .now() + 0.12) { [session, done] in session.stopRunning(); done() } }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return }
        let bytes = CMBlockBufferGetDataLength(block)
        var samples = [Int16](repeating: 0, count: bytes / 2)
        guard samples.withUnsafeMutableBytes({ CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes / 2 * 2, destination: $0.baseAddress!) }) == noErr else { return }
        loudness.hear(samples)
        heard(Chunk(samples: samples))
    }
}

#if DEBUG
/// A recording, played as fast as someone talks.
nonisolated private final class Recording: Microphone, @unchecked Sendable {
    private let samples: [Int16], heard: @Sendable (Chunk) -> Void, done: @Sendable () -> Void, loudness = Loudness(), queue = DispatchQueue(label: "recording")
    private var isOver = false
    var level: Double { loudness.now }

    init(_ path: String, _ heard: @escaping @Sendable (Chunk) -> Void, _ done: @escaping @Sendable () -> Void) throws {
        self.heard = heard; self.done = done
        let file = try AVAudioFile(forReading: URL(filePath: path)), format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Chunk.rate, channels: 1, interleaved: true)!
        let all = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!, out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(file.length) / file.processingFormat.sampleRate * Chunk.rate) + 100)!
        try file.read(into: all)
        nonisolated(unsafe) var isGiven = false
        AVAudioConverter(from: file.processingFormat, to: format)!.convert(to: out, error: nil) { _, status in status.pointee = isGiven ? .endOfStream : .haveData; defer { isGiven = true }; return isGiven ? nil : all }
        samples = Array(UnsafeBufferPointer(start: out.int16ChannelData![0], count: Int(out.frameLength)))
    }

    func start() { play(0) }
    private func play(_ at: Int) {
        queue.asyncAfter(deadline: .now() + 0.02) { [self] in
            guard !isOver else { return }
            let part = Array(samples[min(at, samples.count)..<min(at + 320, samples.count)]) + (at + 320 > samples.count ? [Int16](repeating: 0, count: 320) : [])
            loudness.hear(part); heard(Chunk(samples: part))
            play(at + 320)
        }
    }
    func stop() { queue.asyncAfter(deadline: .now() + 0.12) { [self] in isOver = true; done() } }
}
#endif

// MARK: Understanding

private protocol Listening: AnyObject {
    func start(_ sound: AsyncStream<Chunk>) async throws
    func finish() async -> String
    func cancel()
}

@available(macOS 26, *)
private final class Hearing: Listening {
    /// What it hears in one language.
    private final class Side {
        let language: String
        private(set) var sure = "", maybe = ""
        /// How sure it is of what it's done with, and how many letters that is.
        private(set) var trust = 0.0, letters = 0.0
        /// Letters in words that really exist in this language. Nonsense has few of those.
        private var good = (sure: 0, maybe: 0)
        init(_ language: String) { self.language = language }

        var all: String { sure + maybe }
        var sense: Int { good.sure + good.maybe }
        var score: Double { letters > 0 ? trust / letters : 0 }

        func hear(_ text: AttributedString, isSure: Bool) {
            let words = String(text.characters)
            guard isSure else { if words != maybe { maybe = words; good.maybe = Side.real(words, language) }; return }
            sure += words; good.sure += Side.real(words, language)
            maybe = ""; good.maybe = 0
            for r in text.runs { if let k = r.transcriptionConfidence { let n = Double(text[r.range].characters.count); trust += k * n; letters += n } }
        }

        private static func real(_ words: String, _ language: String) -> Int {
            let text = words as NSString
            var at = 0, wrong = 0
            while at < text.length {
                let r = NSSpellChecker.shared.checkSpelling(of: words, startingAt: at, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
                guard r.length > 0, r.location >= at, r.location < text.length else { break }
                wrong += r.length; at = r.location + r.length
            }
            return words.count(where: \.isLetter) - wrong
        }
    }

    private var sides: [Side] = [], analyzer: SpeechAnalyzer?, readers: [Task<Void, Never>] = [], feeder: Task<Void, Never>?
    private let onGuess: (String) -> Void, fetching: (Bool) -> Void

    init(_ onGuess: @escaping (String) -> Void, fetching: @escaping (Bool) -> Void) { self.onGuess = onGuess; self.fetching = fetching }

    /// The languages you have in System Settings, at most two. Dutch only exists in the older engine, and the newer one
    /// knows more about commas.
    private static func languages() async -> [(name: String, locale: Locale, isNew: Bool)] {
        let new = await SpeechTranscriber.supportedLocales, old = await DictationTranscriber.supportedLocales
        func pick(_ wish: Locale, _ all: [Locale]) -> Locale? {
            let same = all.filter { $0.language.languageCode == wish.language.languageCode }, code = wish.language.languageCode?.identifier ?? ""
            // "Dutch, in America" is fine as a setting, but nobody recorded that. Then it's the Dutch from the Netherlands.
            let home = ["en": "US", "nl": "NL", "de": "DE", "fr": "FR", "es": "ES", "pt": "BR", "it": "IT", "zh": "CN"][code]
            return same.first { $0.region == wish.region } ?? same.first { $0.region?.identifier == home } ?? same.first
        }
        var out: [(String, Locale, Bool)] = []
        for id in Locale.preferredLanguages {
            let wish = Locale(identifier: id), name = wish.language.languageCode?.identifier ?? ""
            guard out.count < 2, !out.contains(where: { $0.0 == name }) else { continue }
            if let l = pick(wish, new) { out.append((name, l, true)) } else if let l = pick(wish, old) { out.append((name, l, false)) }
        }
        return out
    }

    func start(_ sound: AsyncStream<Chunk>) async throws {
        var modules: [any SpeechModule] = []
        for l in await Hearing.languages() {
            let side = Side(l.name)
            sides.append(side)
            if l.isNew {
                let t = SpeechTranscriber(locale: l.locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.transcriptionConfidence])
                modules.append(t)
                readers.append(Task { [weak self] in do { for try await r in t.results { side.hear(r.text, isSure: r.isFinal); self?.tell() } } catch {} })
            } else {
                let t = DictationTranscriber(locale: l.locale, contentHints: [.shortForm], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.transcriptionConfidence])
                modules.append(t)
                readers.append(Task { [weak self] in do { for try await r in t.results { side.hear(r.text, isSure: r.isFinal); self?.tell() } } catch {} })
            }
        }
        guard !modules.isEmpty else { throw Ears.Trouble.noLanguage }
        // Apple keeps the languages, for all apps together. If one isn't there yet, it's fetched once.
        if await AssetInventory.status(forModules: modules) != .installed, let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
            fetching(true)
            defer { fetching(false) }
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules) else { throw Ears.Trouble.noLanguage }
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering)), context = AnalysisContext()
        context.contextualStrings[.general] = ["Froggy", "Phota"]
        try? await analyzer.setContext(context)
        self.analyzer = analyzer
        let (inputs, line) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: inputs)
        feeder = Task.detached(priority: .userInitiated) {
            for await chunk in sound { if let b = Hearing.buffer(chunk, format) { line.yield(AnalyzerInput(buffer: b)) } }
            line.finish()
        }
    }

    private nonisolated static func buffer(_ chunk: Chunk, _ format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let mine = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Chunk.rate, channels: 1, interleaved: true)!
        guard !chunk.samples.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: mine, frameCapacity: AVAudioFrameCount(chunk.samples.count)) else { return nil }
        b.frameLength = b.frameCapacity
        chunk.samples.withUnsafeBufferPointer { b.int16ChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
        if format == mine { return b }
        guard let c = AVAudioConverter(from: mine, to: format), let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(chunk.samples.count) * format.sampleRate / Chunk.rate) + 16) else { return nil }
        nonisolated(unsafe) var isGiven = false
        c.convert(to: out, error: nil) { _, status in status.pointee = isGiven ? .noDataNow : .haveData; defer { isGiven = true }; return isGiven ? nil : b }
        return out
    }

    /// The language that makes the most sense. Until that's clear, it's your first one.
    private var best: Side? {
        guard let first = sides.first else { return nil }
        guard let other = sides.dropFirst().first, !other.all.isEmpty else { return first }
        if first.all.isEmpty { return other }
        // At the end it says how sure it is. Until then, the most words that exist win.
        if first.letters > 12, other.letters > 12, abs(first.score - other.score) > 0.1 { return other.score > first.score ? other : first }
        return other.sense > first.sense ? other : first
    }

    private func tell() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "scores") { print((best?.language ?? "-") + "  " + sides.map { "\($0.language) \(String(format: "%.2f", $0.score)) \($0.sense) \($0.all.suffix(36))" }.joined(separator: "  |  ")) }
        #endif
        // A word or two can be anything in any language. Better to wait a moment than to show nonsense.
        if let b = best, b.sense >= (sides.count > 1 ? 14 : 1) || b.score > 0.5 { onGuess(b.all) }
    }

    func finish() async -> String {
        await feeder?.value
        guard let analyzer else { return "" }
        // It gets a few seconds for the last words. After that, its best guess is good enough.
        let limit = Task { try await Task.sleep(for: .seconds(4)); await analyzer.cancelAndFinishNow() }
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        for r in readers { await r.value }
        limit.cancel()
        guard let b = best else { return "" }
        return Tidy.clean(b.all, b.language)
    }

    func cancel() {
        feeder?.cancel()
        for r in readers { r.cancel() }
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }
}

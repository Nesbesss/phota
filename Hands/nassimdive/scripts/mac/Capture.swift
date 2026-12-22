import AppKit
import CryptoKit
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

struct Frame {
    let id: Int
    let window: Int          // 0 for a display area
    let source: CGRect       // screen points
    let width: Int, height: Int
    let image: CGImage       // full resolution, unscaled
    let owner: CGRect        // window bounds at capture time
    let digest: Data
}

final class Pixels {
    let w: Int, h: Int
    var data: [UInt32]
    init(_ w: Int, _ h: Int) { self.w = w; self.h = h; data = [UInt32](repeating: 0, count: w * h) }
    convenience init(_ image: CGImage, _ w: Int, _ h: Int) {
        self.init(w, h)
        data.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }
}

struct Blob {
    var count = 0, x = 0, y = 0, box = CGRect.zero
    func near(_ o: Blob) -> Bool { let r = max(4, min(box.width, box.height) / 4); return abs(CGFloat(x - o.x)) <= r && abs(CGFloat(y - o.y)) <= r }
}

/// Finds the largest solid area of one colour. Ported from Reflex.cs.
struct ColorRule {
    var rgb: UInt32 = 0, tol = 32, min = 400
    static let names: [String: UInt32] = ["blue": 0x0000ff, "red": 0xff0000, "green": 0x008000, "yellow": 0xffff00, "cyan": 0x00ffff, "orange": 0xffa500, "purple": 0x800080, "white": 0xffffff]

    static func parse(_ s: String) throws -> UInt32 {
        if let n = names[s.lowercased()] { return n }
        guard s.count == 7, s.hasPrefix("#"), let v = UInt32(s.dropFirst(), radix: 16) else { throw Failure("Expected a named color or #RRGGBB.") }
        return v
    }
    @inline(__always) func matches(_ c: UInt32) -> Bool {
        abs(Int(c & 255) - Int(rgb & 255)) <= tol && abs(Int(c >> 8 & 255) - Int(rgb >> 8 & 255)) <= tol && abs(Int(c >> 16 & 255) - Int(rgb >> 16 & 255)) <= tol
    }

    /// Returns the best area and a comparable rival, in pixel coordinates.
    func find(_ px: Pixels, _ r: CGRect, seed: Int? = nil) -> (best: Blob?, rival: Blob?) {
        let w = px.w, x0 = Swift.max(0, Int(r.minX)), y0 = Swift.max(0, Int(r.minY)), x1 = Swift.min(w, Int(r.maxX)), y1 = Swift.min(px.h, Int(r.maxY))
        guard x1 > x0, y1 > y0 else { return (nil, nil) }
        let visited = rgb ^ 0x808080
        var best = Blob(), rival = Blob(), queue = [Int32](); queue.reserveCapacity(4096)
        px.data.withUnsafeMutableBufferPointer { d in
            func flood(_ start: Int) {
                queue.removeAll(keepingCapacity: true)
                queue.append(Int32(start)); d[start] = visited
                var j = 0, l = w, rr = 0, t = px.h, b = 0, sx = 0, sy = 0
                while j < queue.count {
                    let k = Int(queue[j]); j += 1
                    let y = k / w, x = k - y * w
                    l = Swift.min(l, x); rr = Swift.max(rr, x); t = Swift.min(t, y); b = Swift.max(b, y); sx += x; sy += y
                    if x > x0, matches(d[k - 1]) { d[k - 1] = visited; queue.append(Int32(k - 1)) }
                    if x < x1 - 1, matches(d[k + 1]) { d[k + 1] = visited; queue.append(Int32(k + 1)) }
                    if y > y0, matches(d[k - w]) { d[k - w] = visited; queue.append(Int32(k - w)) }
                    if y < y1 - 1, matches(d[k + w]) { d[k + w] = visited; queue.append(Int32(k + w)) }
                }
                let n = queue.count
                if seed == nil && n < min || n <= rival.count { return }
                var blob = Blob(count: n, x: sx / n, y: sy / n, box: CGRect(x: l, y: t, width: rr - l + 1, height: b - t + 1))
                if n != (rr - l + 1) * (b - t + 1) {
                    // Click a real pixel of a hollow or concave shape.
                    var dist = Int.max, bx = blob.x, by = blob.y
                    for q in queue { let y = Int(q) / w, x = Int(q) - y * w, e = abs(x - blob.x) + abs(y - blob.y); if e < dist { dist = e; bx = x; by = y; if e == 0 { break } } }
                    blob.x = bx; blob.y = by
                }
                if n > best.count { rival = best; best = blob } else { rival = blob }
            }
            if let seed { if matches(d[seed]) { flood(seed) }; return }
            let step = Swift.max(1, Swift.min(4, Int(Double(min).squareRoot()) / 2))
            var y = y0
            while y < y1 {
                var i = y * w + x0; let e = y * w + x1
                while i < e { if matches(d[i]) { flood(i) }; i += step }
                y += step
            }
        }
        return (best.count == 0 ? nil : best, rival.count * 2 >= best.count && rival.count > 0 ? rival : nil)
    }
}

/// Delivers a window's pixels as they change.
final class Stream: NSObject, SCStreamOutput, SCStreamDelegate {
    private let lock = NSCondition()
    private var buffer: CVPixelBuffer?
    private var version = 0
    private var stream: SCStream?
    var failed = false

    init(_ w: SCWindow, width: Int, height: Int) throws {
        super.init()
        let c = Capture.config(width, height)
        c.minimumFrameInterval = CMTime(value: 1, timescale: 120)
        c.queueDepth = 4
        let s = SCStream(filter: SCContentFilter(desktopIndependentWindow: w), configuration: c, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: DispatchQueue(label: "nassimdive.frames", qos: .userInteractive))
        stream = s
        _ = try Capture.wait { try await s.startCapture() }
    }
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let p = CMSampleBufferGetImageBuffer(b) else { return }
        lock.lock(); buffer = p; version += 1; lock.broadcast(); lock.unlock()
    }
    func stream(_ s: SCStream, didStopWithError e: Error) { lock.lock(); failed = true; lock.broadcast(); lock.unlock() }
    /// Wait for a frame newer than `after`, or return nil after `ms`.
    func next(after: Int, ms: Double) -> (Int, CVPixelBuffer)? {
        lock.lock(); defer { lock.unlock() }
        let until = Date(timeIntervalSinceNow: ms / 1000)
        while version <= after, !failed { if !lock.wait(until: until) { break } }
        guard let buffer, version > after else { return nil }
        return (version, buffer)
    }
    func stop() { if let s = stream { stream = nil; Task { try? await s.stopCapture() } } }

    static func copy(_ b: CVPixelBuffer, into px: Pixels) {
        CVPixelBufferLockBaseAddress(b, .readOnly); defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return }
        let stride = CVPixelBufferGetBytesPerRow(b), w = min(px.w, CVPixelBufferGetWidth(b)), h = min(px.h, CVPixelBufferGetHeight(b))
        px.data.withUnsafeMutableBytes { d in for y in 0..<h { memcpy(d.baseAddress! + y * px.w * 4, base + y * stride, w * 4) } }
    }
}

enum Capture {
    private(set) static var last: Frame?
    private static var nextFrame = 1
    private static var icons: [String: (patch: Pixels, dx: Int, dy: Int)] = [:]

    private final class Box<T>: @unchecked Sendable { var value: Result<T, Error>? }
    static func wait<T>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
        let done = DispatchSemaphore(value: 0), out = Box<T>()
        Task.detached(priority: .userInitiated) {
            do { out.value = .success(try await work()) } catch { out.value = .failure(error) }
            done.signal()
        }
        if done.wait(timeout: .now() + 6) == .timedOut { throw Failure("Screen capture did not answer. Check Screen Recording permission.") }
        do { return try out.value!.get() } catch let e as Failure { throw e } catch { throw Failure("Screen capture failed: \(error.localizedDescription)") }
    }

    static func config(_ w: Int, _ h: Int) -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.width = max(1, w); c.height = max(1, h)
        c.showsCursor = false
        c.ignoreShadowsSingleWindow = true
        c.pixelFormat = kCVPixelFormatType_32BGRA
        c.colorSpaceName = CGColorSpace.sRGB
        return c
    }

    private static let contentLock = NSLock()
    private static var content: (SCShareableContent, Double)?
    private static func shareable(_ maxAge: Double) throws -> SCShareableContent {
        contentLock.lock(); let kept = content; contentLock.unlock()
        if let c = kept, nowMs() - c.1 < maxAge { return c.0 }
        let c = try wait { try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) }
        contentLock.lock(); content = (c, nowMs()); contentLock.unlock()
        return c
    }

    /// A capture of one window that started before it was needed.
    private static let warmQueue = DispatchQueue(label: "nassimdive.warm", qos: .userInitiated)
    private static var warmed: (stream: Stream, window: Int, width: Int, height: Int)?
    static func warm(_ w: Win) {
        guard let r = try? Apps.bounds(w) else { return }
        let id = w.id, pw = Int(r.width), ph = Int(r.height)
        warmQueue.async {
            warmed?.stream.stop(); warmed = nil
            if let sc = try? scWindow(id), let s = try? Stream(sc, width: pw, height: ph) { warmed = (s, id, pw, ph) }
        }
    }
    /// The early capture if it still fits the window, or a new one.
    private static func liveStream(_ id: Int, _ pw: Int, _ ph: Int) throws -> Stream {
        let early = warmQueue.sync { () -> (stream: Stream, window: Int, width: Int, height: Int)? in defer { warmed = nil }; return warmed }
        if let early {
            if early.window == id, early.width == pw, early.height == ph, !early.stream.failed { return early.stream }
            early.stream.stop()
        }
        return try Stream(scWindow(id), width: pw, height: ph)
    }
    static func scWindow(_ id: Int) throws -> SCWindow {
        for age in [30000.0, 0] { if let w = try shareable(age).windows.first(where: { Int($0.windowID) == id }) { return w } }
        throw Failure("Window unavailable. Refresh windows.")
    }
    static func scale(_ r: CGRect) -> CGFloat {
        guard let main = NSScreen.screens.first else { return 2 }
        let c = CGPoint(x: r.midX, y: main.frame.height - r.midY)
        return (NSScreen.screens.first { $0.frame.contains(c) } ?? main).backingScaleFactor
    }

    static func windowImage(_ w: Win) throws -> (CGImage, CGRect) {
        let r = try Apps.bounds(w), s = scale(r), sc = try scWindow(w.id)
        let c = config(Int(r.width * s), Int(r.height * s))
        let image = try wait { try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: sc), configuration: c) }
        return (image, r)
    }
    /// A screen area without our own overlay.
    static func areaImage(_ r: CGRect) throws -> CGImage {
        let all = try shareable(2000)
        guard let d = all.displays.first(where: { $0.frame.contains(CGPoint(x: r.midX, y: r.midY)) }) ?? all.displays.first else { throw Failure("No display to capture.") }
        let mine = all.applications.filter { $0.processID == getpid() }, s = scale(r)
        let c = config(Int(r.width * s), Int(r.height * s))
        c.sourceRect = CGRect(x: r.minX - d.frame.minX, y: r.minY - d.frame.minY, width: r.width, height: r.height)
        return try wait { try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingApplications: mine, exceptingWindows: []), configuration: c) }
    }

    // MARK: frames

    static func requireFrame(_ a: Map) throws -> Frame {
        guard let f = last, f.id == a.num("frame", a.num("sourceFrame", -1)) else { throw Failure("Stale screenshot. Inspect a fresh window shot before using a frame.") }
        if f.window != 0 {
            if a.has("window"), a.num("window", 0) != f.window { throw Failure("The frame belongs to another window.") }
            if try Apps.bounds(Apps.window(f.window)) != f.owner { throw Failure("The window moved after this image. Inspect a fresh shot.") }
        }
        return f
    }
    /// A region can only have been read off a picture. If the caller did not say which
    /// one, it was the last picture of this window, as long as the window has not moved.
    static func regionFrame(_ a: Map, _ w: Win) throws -> Frame? {
        if a.has("frame") { return try requireFrame(a) }
        guard a.has("region"), let f = last, f.window == w.id, try Apps.bounds(w) == f.owner else { return nil }
        return f
    }
    /// Image pixels to screen points. Without a frame, x and y are already points.
    static func translate(_ a: Map, _ kx: String, _ ky: String, _ w: Win?) throws -> CGPoint {
        let x = CGFloat(try a.num(kx)), y = CGFloat(try a.num(ky))
        guard a.has("frame") else { return CGPoint(x: x, y: y) }
        let f = try requireFrame(a)
        guard x >= 0, y >= 0, Int(x) < f.width, Int(y) < f.height else { throw Failure("Point outside the image.") }
        return CGPoint(x: (f.source.minX + (x + 0.5) * f.source.width / CGFloat(f.width)).rounded(.down), y: (f.source.minY + (y + 0.5) * f.source.height / CGFloat(f.height)).rounded(.down))
    }
    static func toFrame(_ r: CGRect, _ f: Frame) -> CGRect {
        let sx = CGFloat(f.width) / f.source.width, sy = CGFloat(f.height) / f.source.height
        return CGRect(x: (r.minX - f.source.minX) * sx, y: (r.minY - f.source.minY) * sy, width: r.width * sx, height: r.height * sy)
    }
    private static func publish(_ image: CGImage, _ source: CGRect, _ w: Win?, _ size: (Int, Int), _ digest: Data) throws -> Frame {
        let f = Frame(id: nextFrame, window: w?.id ?? 0, source: source, width: size.0, height: size.1, image: image, owner: try w.map(Apps.bounds) ?? source, digest: digest)
        nextFrame += 1; last = f
        return f
    }
    private static func crop(_ image: CGImage, _ whole: CGRect, _ part: CGRect) throws -> CGImage {
        if part == whole { return image }
        let sx = CGFloat(image.width) / whole.width, sy = CGFloat(image.height) / whole.height
        guard let c = image.cropping(to: CGRect(x: (part.minX - whole.minX) * sx, y: (part.minY - whole.minY) * sy, width: part.width * sx, height: part.height * sy).integral) else { throw Failure("Empty capture area.") }
        return c
    }

    /// Resolve what a shot or OCR request covers.
    private static func area(_ a: Map, changed: Bool) throws -> (CGImage, CGRect, Win?) {
        if a.has("frame") {
            let f = try requireFrame(a), w = f.window == 0 ? nil : try Apps.window(f.window)
            var part = f.source
            if a.has("w") {
                let sx = f.source.width / CGFloat(f.width), sy = f.source.height / CGFloat(f.height)
                part = CGRect(x: f.source.minX + CGFloat(try a.num("x")) * sx, y: f.source.minY + CGFloat(try a.num("y")) * sy, width: CGFloat(try a.num("w")) * sx, height: CGFloat(try a.num("h")) * sy).intersection(f.source)
                guard !part.isNull, part.width >= 1, part.height >= 1 else { throw Failure("Empty capture area.") }
            }
            if a.str("op", "") == "ocr" && !changed { return (try crop(f.image, f.source, part), part, w) }
            if let w { let (i, r) = try windowImage(w); return (try crop(i, r, part), part, w) }
            return (try areaImage(part), part, nil)
        }
        if a.has("w") {
            let r = CGRect(x: try a.num("x"), y: try a.num("y"), width: try a.num("w"), height: try a.num("h"))
            return (try areaImage(r), r, nil)
        }
        if a.has("window") {
            let w = try Apps.window(a), (i, r) = try windowImage(w)
            if a.has("control") {
                let (_, n) = try Scan.observed(a, w)
                guard let f = n.frame else { throw Failure("Control has no visible bounds.") }
                let p = CGFloat(a.num("pad", 0)), part = f.insetBy(dx: -p, dy: -p).intersection(r)
                guard !part.isNull, part.width >= 1 else { throw Failure("Control changed or left the screen. Refresh ui.") }
                return (try crop(i, r, part), part, w)
            }
            return (i, r, w)
        }
        let all = Displays.list(), i = a.num("display", 1)
        guard i >= 1, i <= all.count else { throw Failure("Unknown display.") }
        return (try areaImage(all[i - 1].bounds), all[i - 1].bounds, nil)
    }

    static func resized(_ image: CGImage, _ w: Int, _ h: Int, _ draw: ((CGContext) -> Void)? = nil) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        draw?(c)
        return c.makeImage()!
    }

    static func shot(_ a: Map, changed: Bool, _ results: inout [Any]) throws -> Map {
        let (image, r, w) = try area(a, changed: changed)
        let limit = CGFloat(a.num("max", a.has("frame") && !a.has("w") ? max(last!.width, last!.height) : 1440))
        let k = min(1, limit / max(r.width, r.height)), pw = max(1, Int((r.width * k).rounded())), ph = max(1, Int((r.height * k).rounded()))
        let small = resized(image, pw, ph) { c in
            if a.flag("grid") { grid(c, pw, ph) }
            if a.flag("marks"), let w { marks(c, w, r, k, ph) }
        }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { throw Failure("Could not encode the image.") }
        CGImageDestinationAddImage(dest, small, [kCGImageDestinationLossyCompressionQuality: Double(a.num("quality", 85)) / 100] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw Failure("Could not encode the image.") }
        let digest = Data(SHA256.hash(data: data as Data))
        if a.has("frame"), !a.has("w"), let l = last, l.digest == digest { return ["frame": l.id, "window": l.window, "bounds": box(r), "width": pw, "height": ph, "unchanged": true] }
        let f = try publish(image, r, w, (pw, ph), digest)
        if a.flag("png") {
            let path = NSTemporaryDirectory() + "nassimdive-shot-\(UUID().uuidString.prefix(8)).png"
            guard let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Failure("Could not save the PNG.") }
            CGImageDestinationAddImage(d, image, nil)
            guard CGImageDestinationFinalize(d) else { throw Failure("Could not save the PNG.") }
            results.append(["png": path])
        }
        if a.flag("copyToClipboard") {
            Session.noteDispatch()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: r.size)])
            results.append(["clipboardCopied": true])
        }
        return ["frame": f.id, "window": f.window, "bounds": box(r), "width": pw, "height": ph, "data": (data as Data).base64EncodedString()]
    }

    private static func label(_ c: CGContext, _ s: String, _ p: CGPoint) {
        let t = NSAttributedString(string: s, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .bold), .foregroundColor: NSColor.white])
        let l = CTLineCreateWithAttributedString(t), w = CTLineGetTypographicBounds(l, nil, nil, nil)
        c.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.75)); c.fill(CGRect(x: p.x, y: p.y, width: w + 4, height: 13))
        c.textPosition = CGPoint(x: p.x + 2, y: p.y + 3); CTLineDraw(l, c)
    }
    private static func grid(_ c: CGContext, _ w: Int, _ h: Int) {
        c.setStrokeColor(CGColor(red: 1, green: 0, blue: 0.4, alpha: 0.35)); c.setLineWidth(1)
        for x in stride(from: 100, to: w, by: 100) { c.move(to: CGPoint(x: x, y: 0)); c.addLine(to: CGPoint(x: x, y: h)) }
        for y in stride(from: 100, to: h, by: 100) { c.move(to: CGPoint(x: 0, y: h - y)); c.addLine(to: CGPoint(x: w, y: h - y)) }
        c.strokePath()
        for x in stride(from: 100, to: w, by: 100) { label(c, "\(x)", CGPoint(x: x + 1, y: h - 13)) }
        for y in stride(from: 100, to: h, by: 100) { label(c, "\(y)", CGPoint(x: 0, y: h - y - 6)) }
    }
    private static func marks(_ c: CGContext, _ w: Win, _ r: CGRect, _ k: CGFloat, _ h: Int) {
        c.setStrokeColor(CGColor(red: 0, green: 0.7, blue: 1, alpha: 0.9)); c.setLineWidth(1)
        for i in Scan.controls.values.filter({ $0.window == w.id && $0.type != "Text" && $0.type != "Document" && $0.type != "Window" }).sorted(by: { $0.id < $1.id }).prefix(80) {
            guard let f = AX.frame(i.el)?.intersection(i.clip), !f.isNull, f.width > 2 else { continue }
            let b = CGRect(x: (f.minX - r.minX) * k, y: CGFloat(h) - (f.maxY - r.minY) * k, width: f.width * k, height: f.height * k)
            c.stroke(b); label(c, "\(i.id)", CGPoint(x: b.minX, y: b.maxY - 13))
        }
    }

    // MARK: text

    struct Line { let text: String; let box: CGRect; let raw: VNRecognizedText }
    private static func recognize(_ image: CGImage, _ r: CGRect, language: String = "auto") throws -> [Line] {
        let q = VNRecognizeTextRequest()
        q.recognitionLevel = .accurate
        q.usesLanguageCorrection = false
        if language != "auto" { q.recognitionLanguages = [language] }
        do { try VNImageRequestHandler(cgImage: image).perform([q]) } catch { throw Failure("Text recognition failed: \(error.localizedDescription)") }
        try Session.check()
        return (q.results ?? []).compactMap { o in o.topCandidates(1).first.map { Line(text: $0.string, box: place(o.boundingBox, r), raw: $0) } }
    }
    private static func place(_ b: CGRect, _ r: CGRect) -> CGRect { CGRect(x: r.minX + b.minX * r.width, y: r.minY + (1 - b.maxY) * r.height, width: b.width * r.width, height: b.height * r.height) }

    static func ocr(_ a: Map, changed: Bool) throws -> Map {
        let (image, r, _) = try area(a, changed: changed)
        guard r.width >= 16, r.height >= 16 else { throw Failure("OCR region too small. Search at least 16 by 16 pixels.") }
        let match = a.str("title", ""), limit = a.num("limit", 60)
        let hits = try recognize(image, r, language: a.str("language", "auto")).filter { match.isEmpty || $0.text.range(of: match, options: .caseInsensitive) != nil }
        return ["language": a.str("language", "auto"), "bounds": box(r), "partial": hits.count > limit,
                "lines": hits.prefix(limit).map { l -> Map in ["text": l.text, "x": Int(l.box.midX), "y": Int(l.box.midY), "bounds": box(l.box)] }]
    }

    struct Spot { let r: CGRect; let p: CGPoint; var text: String?; var area = 0 }
    static func findVisual(_ a: Map) throws -> Map {
        let w = try Apps.window(a), seen = try regionFrame(a, w)
        var f: Frame
        if a.has("frame") { f = try requireFrame(a) } else {
            let (i, r) = try windowImage(w), k = min(1, 1440 / max(r.width, r.height))
            f = try publish(i, r, w, (Int((r.width * k).rounded()), Int((r.height * k).rounded())), Data())
        }
        var part = f.source
        if let g = a["region"] as? [Int], g.count == 4 {
            let sx = seen.map { $0.source.width / CGFloat($0.width) } ?? 1, sy = seen.map { $0.source.height / CGFloat($0.height) } ?? 1
            let from = seen?.source ?? f.source
            part = CGRect(x: from.minX + CGFloat(g[0]) * sx, y: from.minY + CGFloat(g[1]) * sy, width: CGFloat(g[2]) * sx, height: CGFloat(g[3]) * sy).intersection(f.source)
            guard !part.isNull, part.width >= 1, part.height >= 1 else { throw Failure("Empty search region.") }
        }
        let unique = a.flag("unique"), blob = a.has("color")
        var spots: [Spot] = []
        if a.has("text") {
            guard part.width >= 16, part.height >= 16 else { throw Failure("OCR region too small. Search at least 16 by 16 pixels.") }
            let want = try a.str("text").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            var exact: [Spot] = [], loose: [Spot] = []
            for l in try recognize(crop(f.image, f.source, part), part) {
                var from = l.text.startIndex
                while let hit = l.text.range(of: want, options: .caseInsensitive, range: from..<l.text.endIndex) {
                    // Widen to whole words, so "Save" inside "Saved" is reported as "Saved".
                    var lo = hit.lowerBound, hi = hit.upperBound
                    while lo > l.text.startIndex, !l.text[l.text.index(before: lo)].isWhitespace { lo = l.text.index(before: lo) }
                    while hi < l.text.endIndex, !l.text[hi].isWhitespace { hi = l.text.index(after: hi) }
                    let b = (try? l.raw.boundingBox(for: lo..<hi)).flatMap { $0 }.map { place($0.boundingBox, part) } ?? l.box
                    let s = Spot(r: b, p: CGPoint(x: b.midX, y: b.midY), text: String(l.text[lo..<hi]))
                    if s.text!.compare(want, options: .caseInsensitive) == .orderedSame { exact.append(s) } else { loose.append(s) }
                    from = hi
                }
            }
            spots = exact + loose
        } else if blob {
            let px = Pixels(f.image, Int(f.source.width), Int(f.source.height))
            let rule = ColorRule(rgb: try ColorRule.parse(a.str("color")), tol: a.num("tol", 32), min: a.num("minArea", 400))
            let (b, r) = rule.find(px, part.offsetBy(dx: -f.source.minX, dy: -f.source.minY))
            spots = [b, r].compactMap { $0 }.map { Spot(r: $0.box.offsetBy(dx: f.source.minX, dy: f.source.minY), p: CGPoint(x: f.source.minX + CGFloat($0.x), y: f.source.minY + CGFloat($0.y)), area: $0.count) }
        } else {
            guard let icon = icons[a.str("icon", "")] else { throw Failure("Unknown icon. Save it with remember first.") }
            spots = match(icon, Pixels(f.image, Int(f.source.width), Int(f.source.height)), part.offsetBy(dx: -f.source.minX, dy: -f.source.minY)).map {
                Spot(r: CGRect(x: f.source.minX + $0.x, y: f.source.minY + $0.y, width: CGFloat(icon.patch.w), height: CGFloat(icon.patch.h)), p: CGPoint(x: f.source.minX + $0.x + CGFloat(icon.dx), y: f.source.minY + $0.y + CGFloat(icon.dy))) }
        }
        func row(_ s: Spot) -> Map {
            let p = toFrame(CGRect(origin: s.p, size: .zero), f), r = toFrame(s.r, f)
            var m: Map = ["x": min(f.width - 1, max(0, Int(p.minX))), "y": min(f.height - 1, max(0, Int(p.minY))), "w": max(1, Int(r.width.rounded())), "h": max(1, Int(r.height.rounded()))]
            if let t = s.text { m["text"] = t }
            if s.area > 0 { m["area"] = s.area }
            return m
        }
        let several = spots.count > 1, found = !spots.isEmpty && !(unique && several)
        var out: Map = ["found": found, "source": a.has("text") ? "ocr" : blob ? "blob" : "icon", "frame": f.id, "width": f.width, "height": f.height]
        if found { row(spots[0]).forEach { out[$0.key] = $0.value } }
        if !blob { out["matches"] = spots.count }
        if blob || !found { out["ambiguous"] = several }
        if !found, several { out["candidates"] = spots.prefix(6).map(row) }
        return out
    }

    static func remember(_ a: Map) throws -> Map {
        let name = try a.str("target")
        guard a.has("frame") else { throw Failure("On macOS, remember saves an icon from frame, x and y.") }
        let f = try requireFrame(a), p = try translate(a, "x", "y", nil), px = Pixels(f.image, Int(f.source.width), Int(f.source.height))
        let cx = Int(p.x - f.source.minX), cy = Int(p.y - f.source.minY), half = 12
        let x = max(0, min(px.w - 24, cx - half)), y = max(0, min(px.h - 24, cy - half))
        guard px.w >= 24, px.h >= 24 else { throw Failure("Window too small for an icon.") }
        let patch = Pixels(24, 24)
        for j in 0..<24 { for i in 0..<24 { patch.data[j * 24 + i] = px.data[(y + j) * px.w + x + i] } }
        if Set(patch.data).count < 4 { throw Failure("This patch is too plain to find again. Choose a point on the icon.") }
        icons[name] = (patch, cx - x, cy - y)
        return ["target": name, "saved": true]
    }
    private static func match(_ icon: (patch: Pixels, dx: Int, dy: Int), _ px: Pixels, _ r: CGRect) -> [CGPoint] {
        let q = icon.patch, n = q.w * q.h, probes = stride(from: 0, to: n, by: 37).map { $0 }
        var hits: [(Int, CGPoint)] = []
        func diff(_ a: UInt32, _ b: UInt32) -> Int { abs(Int(a & 255) - Int(b & 255)) + abs(Int(a >> 8 & 255) - Int(b >> 8 & 255)) + abs(Int(a >> 16 & 255) - Int(b >> 16 & 255)) }
        let x1 = min(px.w, Int(r.maxX)) - q.w, y1 = min(px.h, Int(r.maxY)) - q.h
        guard x1 >= Int(r.minX), y1 >= Int(r.minY) else { return [] }
        px.data.withUnsafeBufferPointer { d in q.data.withUnsafeBufferPointer { p in
            for y in Int(max(0, r.minY))...y1 { for x in Int(max(0, r.minX))...x1 {
                var s = 0
                for k in probes { s += diff(d[(y + k / q.w) * px.w + x + k % q.w], p[k]); if s > 60 * probes.count { break } }
                if s > 45 * probes.count { continue }
                var t = 0
                for k in 0..<n { t += diff(d[(y + k / q.w) * px.w + x + k % q.w], p[k]) }
                if t < 30 * n { hits.append((t, CGPoint(x: x, y: y))) }
            } }
        } }
        var out: [CGPoint] = []
        for h in hits.sorted(by: { $0.0 < $1.0 }) where !out.contains(where: { abs($0.x - h.1.x) < 12 && abs($0.y - h.1.y) < 12 }) { out.append(h.1); if out.count == 6 { break } }
        return out
    }

    // MARK: watch

    static func watch(_ a: Map, _ results: inout [Any]) throws -> Map? {
        guard let base = last, a.num("frame", base.id) == base.id else { throw Failure("Stale screenshot. Inspect a fresh window shot before using a frame.") }
        guard base.window != 0 else { throw Failure("Watch needs a window frame.") }
        let w = try Apps.window(base.window), start = nowMs(), ms = Double(a.num("ms", 2000)), settle = Double(a.num("settle", 0)), output = a.str("output", "shot")
        let pw = Int(base.source.width), ph = Int(base.source.height), old = Pixels(base.image, pw, ph)
        var regions: [CGRect] = [], since = 0.0, previous: [CGRect]?
        repeat {
            let (i, r) = try windowImage(w)
            guard r == base.owner else { throw Failure("The window moved while watching. Inspect a fresh shot.") }
            regions = diff(old, Pixels(try crop(i, r, base.source), pw, ph))
            if !regions.isEmpty { if regions != previous { since = nowMs() }; if nowMs() - since >= settle { break } }
            previous = regions
            try Session.pause(15)
        } while nowMs() - start < ms
        let waited = Int(nowMs() - start)
        if regions.isEmpty { results.append(["changed": false, "waitedMs": waited] as Map); return nil }
        if output == "none" { results.append(["changed": true, "waitedMs": waited] as Map); return nil }
        if output == "regions" { results.append(["changed": true, "waitedMs": waited, "regions": regions.map { box(toFrame($0.offsetBy(dx: base.source.minX, dy: base.source.minY), base)) }] as Map); return nil }
        let u = regions.reduce(regions[0]) { $0.union($1) }.offsetBy(dx: base.source.minX, dy: base.source.minY).insetBy(dx: -8, dy: -8).intersection(base.source)
        if output == "ocr" {
            var m = try ocr(["op": "ocr", "x": Int(u.minX), "y": Int(u.minY), "w": max(16, Int(u.width)), "h": max(16, Int(u.height)), "title": a.str("title", ""), "limit": a.num("limit", 60)], changed: true)
            m["changed"] = true; m["waitedMs"] = waited; results.append(m); return nil
        }
        results.append(["changed": true, "waitedMs": waited] as Map)
        return try shot(["op": "shot", "window": w.id, "max": a.num("max", 1440)], changed: true, &results)
    }
    /// Changed areas on a 16 pt grid, merged into rectangles.
    private static func diff(_ a: Pixels, _ b: Pixels) -> [CGRect] {
        let g = 16, cols = (a.w + g - 1) / g, rows = (a.h + g - 1) / g
        var on = [Bool](repeating: false, count: cols * rows)
        for y in 0..<a.h { for x in stride(from: y & 1, to: a.w, by: 2) {
            let i = y * a.w + x, p = a.data[i], q = b.data[i]
            if p != q, abs(Int(p >> 8 & 255) - Int(q >> 8 & 255)) + abs(Int(p & 255) - Int(q & 255)) + abs(Int(p >> 16 & 255) - Int(q >> 16 & 255)) > 24 { on[y / g * cols + x / g] = true }
        } }
        var out: [CGRect] = []
        for s in 0..<on.count where on[s] {
            var stack = [s], r = CGRect.null
            on[s] = false
            while let k = stack.popLast() {
                let x = k % cols, y = k / cols
                r = r.union(CGRect(x: x * g, y: y * g, width: g, height: g))
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { let nx = x + dx, ny = y + dy; if nx >= 0, ny >= 0, nx < cols, ny < rows, on[ny * cols + nx] { on[ny * cols + nx] = false; stack.append(ny * cols + nx) } }
            }
            out.append(r); if out.count == 40 { break }
        }
        return out
    }

    // MARK: reflex

    static func reflex(_ a: Map, _ response: inout Map) throws -> Map {
        let start = nowMs(), framed = a.has("frame"), f = framed ? try requireFrame(a) : nil
        guard framed || a.has("color") else { throw Failure("Provide color or a frame seed.") }
        let w = try Apps.window(a.has("window") ? a.num("window") : f!.window)
        try Actions.active(w)
        let r = try Apps.bounds(w), pw = Int(r.width), ph = Int(r.height)
        var scan = CGRect(x: 0, y: 0, width: pw, height: ph)
        if let g = a["region"] as? [Int], g.count == 4 {
            let f = try regionFrame(a, w)
            let sx = f.map { $0.source.width / CGFloat($0.width) } ?? 1, sy = f.map { $0.source.height / CGFloat($0.height) } ?? 1
            let ox = f.map { $0.source.minX - r.minX } ?? 0, oy = f.map { $0.source.minY - r.minY } ?? 0
            scan = scan.intersection(CGRect(x: ox + CGFloat(g[0]) * sx, y: oy + CGFloat(g[1]) * sy, width: CGFloat(g[2]) * sx, height: CGFloat(g[3]) * sy))
        }
        guard !scan.isNull, scan.width >= 1, scan.height >= 1 else { throw Failure("Empty search region.") }
        var rule = ColorRule()
        rule.tol = a.num("tol", a.has("color") ? 32 : 28)
        if a.has("color") { rule.rgb = try ColorRule.parse(a.str("color")); rule.min = a.num("minArea", 400) } else {
            let p = try translate(a, "x", "y", w), px = Pixels(try crop(f!.image, f!.source, f!.source), Int(f!.source.width), Int(f!.source.height))
            let i = Int(p.y - f!.source.minY) * px.w + Int(p.x - f!.source.minX)
            rule.rgb = px.data[i] & 0xffffff
            let size = rule.find(px, CGRect(x: 0, y: 0, width: px.w, height: px.h), seed: i).best?.count ?? 32
            rule.min = a.num("minArea", max(16, min(1_000_000, size / 2)))
        }
        let want = a.num("times", 1), ms = Double(a.num("ms", 8000)), need = a.num("stableFrames", 2), unique = a.flag("unique"), until = a.str("untilText", "")
        var hits: [Map] = [], why = "deadline", clicked: Blob?, candidate: Blob?, stable = 0, gone = -1.0, lastHit = 0.0, nextRead = 0.0
        func report() -> Map { ["hits": hits, "count": hits.count, "reason": why, "elapsedMs": Int(nowMs() - start)] }
        defer { response["reflex"] = report() }
        let stream = try liveStream(w.id, pw, ph), px = Pixels(pw, ph)
        defer { stream.stop() }
        var seen = 0, blob: Blob?
        while nowMs() - start < ms {
            try Session.check()
            if stream.failed { throw Failure("Screen capture stopped.") }
            // The system sends a frame only when pixels change. A quiet tick
            // confirms the last frame, because nothing moved since then.
            if let (v, b) = stream.next(after: seen, ms: 9) {
                seen = v
                Stream.copy(b, into: px)
                let (best, rival) = rule.find(px, scan)
                if unique, rival != nil { throw Failure("Multiple comparable targets. Narrow the region.") }
                blob = best
            } else if seen == 0 { continue }
            let t = nowMs()
            if blob != nil { gone = -1 } else if gone < 0 { gone = t } else if t - gone >= 250 { clicked = nil }
            if !until.isEmpty, t >= nextRead, blob == nil || t - lastHit >= 500 && stable == 0 {
                let (i, wr) = try windowImage(w)
                if try recognize(i, wr).contains(where: { $0.text.range(of: until, options: .caseInsensitive) != nil }) { why = "untilText"; return report() }
                nextRead = nowMs() + 300; stable = 0
                continue
            }
            guard let b = blob, !(clicked?.near(b) ?? false) else { stable = 0; continue }
            if stable == 0 || !(candidate?.near(b) ?? false) { candidate = b; stable = 0 }
            stable += 1
            if stable < need { continue }
            let p = CGPoint(x: r.minX + CGFloat(b.x), y: r.minY + CGFloat(b.y))
            guard Apps.front() == w.pid else { throw Failure("Window focus or popup changed. Inspect before continuing.") }
            if hits.count % 8 == 0 { try Actions.checkPoint(p, w); guard try Apps.bounds(w) == r else { throw Failure("The window moved. Inspect before continuing.") } }
            try Input.click(p, ["button": "left"]) {}
            lastHit = nowMs()
            hits.append(["x": Int(p.x), "y": Int(p.y), "ms": Int(lastHit - start)])
            clicked = b; stable = 0; nextRead = max(nextRead, lastHit + 100)
            if hits.count == want { why = "times"; return report() }
        }
        return report()
    }
}

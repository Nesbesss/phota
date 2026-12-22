import Foundation

/// Gets the numbers for a card from the internet. Only what's in the link goes out, and only JSON comes back.
nonisolated enum CardSource {
    enum Trouble: Error { case offline, answered(Int), notJSON, tooBig }

    /// Well-known places with public numbers. A card may look there without asking you first. The rest needs your yes.
    private static let known: Set<String> = [
        "api.open-meteo.com", "air-quality-api.open-meteo.com", "marine-api.open-meteo.com", "flood-api.open-meteo.com", "archive-api.open-meteo.com", "geocoding-api.open-meteo.com",
        "api.frankfurter.dev", "api.frankfurter.app", "api.coingecko.com", "api.sunrise-sunset.org", "hacker-news.firebaseio.com", "hn.algolia.com",
    ]
    static func isKnown(_ url: String) -> Bool { URL(string: url)?.host().map { known.contains($0.lowercased()) } ?? false }

    /// It stays on the site you said yes to.
    private final class Guide: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme == "https" && request.url?.host() == task.originalRequest?.url?.host() ? request : nil)
        }
    }
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12; c.timeoutIntervalForResource = 20
        c.waitsForConnectivity = false; c.httpCookieStorage = nil; c.urlCache = nil
        c.httpAdditionalHeaders = ["User-Agent": "card-data/1.0", "Accept": "application/json"]
        return URLSession(configuration: c, delegate: Guide(), delegateQueue: nil)
    }()

    static func load(_ link: String) async throws -> JSON {
        #if DEBUG
        // A test has its own numbers. It never goes out for them.
        if let file = UserDefaults.standard.string(forKey: "numbers") {
            guard let d = FileManager.default.contents(atPath: file) else { throw Trouble.offline }
            return try JSONDecoder().decode(JSON.self, from: d)
        }
        #endif
        guard let url = URL(string: link), url.scheme == "https" else { throw Trouble.notJSON }
        let data: Data, answer: URLResponse
        do { (data, answer) = try await session.data(from: url) } catch { throw Trouble.offline }
        if let code = (answer as? HTTPURLResponse)?.statusCode, !(200..<300).contains(code) { throw Trouble.answered(code) }
        guard data.count < 1_000_000 else { throw Trouble.tooBig }
        guard let j = try? JSONDecoder().decode(JSON.self, from: data) else { throw Trouble.notJSON }
        return j
    }

    static func words(_ t: any Error) -> String {
        switch t as? Trouble {
        case .answered(let code): "The site answered with error \(code). Check the link."
        case .notJSON: "What came back isn't JSON."
        case .tooBig: "That's too much. Ask the site for less."
        default: "The site can't be reached right now."
        }
    }
}

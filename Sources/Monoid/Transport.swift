import Foundation

protocol Transport: AnyObject, Sendable {
    /// Calls `done` exactly once.
    func send(_ body: Data, done: @escaping @Sendable (Answer) -> Void)
}

final class URLSessionTransport: NSObject, Transport, URLSessionTaskDelegate {
    private let request: URLRequest
    private let session: URLSession

    init(endpoint: URL, key: String, configuration: URLSessionConfiguration = .ephemeral) {
        var request = URLRequest(url: endpoint.appendingPathComponent("app/v1/batch"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The system would send the app's name, the exact OS version and the person's list of languages.
        request.setValue("monoid-swift/\(sdkVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("*", forHTTPHeaderField: "Accept-Language")
        self.request = request

        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        session = URLSession(configuration: configuration)
    }

    func send(_ body: Data, done: @escaping @Sendable (Answer) -> Void) {
        let task = session.uploadTask(with: request, from: body) { data, response, _ in
            guard let response = response as? HTTPURLResponse else { return done(Answer()) }
            let content = data.flatMap { try? JSONDecoder().decode(Content.self, from: $0) }
            done(Answer(
                status: response.statusCode,
                retryAfter: response.value(forHTTPHeaderField: "Retry-After").flatMap { Int64($0) },
                pause: content?.pause
            ))
        }
        task.delegate = self
        task.resume()
    }

    // The key must not follow a redirect to another host.
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    private struct Content: Decodable {
        var pause: Int64?
        enum CodingKeys: String, CodingKey { case pause = "pause_s" }
    }
}

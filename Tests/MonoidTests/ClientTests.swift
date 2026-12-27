import XCTest
@testable import Monoid

private let key = "mnd_app_" + String(repeating: "a", count: 32)

/// Keeps what is sent and answers as told.
private final class FakeTransport: Transport, @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [[String: Any]] = []
    var answer: Answer? = Answer(status: 202)
    var onSend: () -> Void = {}

    var sent: [[String: Any]] { lock.withLock { bodies } }
    var eventTypes: [String] { sent.flatMap { ($0["events"] as! [[String: Any]]).map { $0["type"] as! String } } }

    func send(_ body: Data, done: @escaping @Sendable (Answer) -> Void) {
        lock.withLock { bodies.append(try! JSONSerialization.jsonObject(with: body) as! [String: Any]) }
        onSend()
        if let answer { done(answer) }
    }
}

final class ClientTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let transport = FakeTransport()

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func makeClient() -> Client {
        Client(makeTransport: { [transport] _, _ in transport }, describe: { .test() }, observesApp: false, storage: Storage(folder: folder))
    }

    private func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    /// Goes to the background and waits until the client is done.
    private func leave(_ client: Client) {
        let done = expectation(description: "idle")
        client.background { done.fulfill() }
        wait(for: [done], timeout: 5)
    }

    @MainActor
    func testSendsOnTheWayToTheBackgroundAndWritesNothing() {
        let client = makeClient()
        client.start(key: key, options: .init())
        client.foreground()
        client.screen("Pricing")
        client.event("purchase", value: 9.9)
        leave(client)
        XCTAssertEqual(Array(transport.eventTypes.prefix(3)), ["session_start", "screen", "event"])
        XCTAssertEqual(files(), [])
    }

    @MainActor
    func testDoesNothingWithoutAStartOrWithAWrongKeyOrEndpoint() {
        let unstarted = makeClient()
        unstarted.foreground()
        unstarted.screen("Pricing")
        leave(unstarted)

        var plain = Monoid.Options()
        plain.endpoint = URL(string: "http://example.com")!
        for (key, options) in [("mnd_live_x", Monoid.Options()), (key, plain)] {
            let client = makeClient()
            client.start(key: key, options: options)
            client.foreground()
            leave(client)
        }
        XCTAssertTrue(transport.sent.isEmpty)
    }

    @MainActor
    func testAnOptOutBeforeStartHoldsAndDeletesTheFiles() {
        var options = Monoid.Options()
        options.persistQueue = true
        options.activityCounts = true
        transport.answer = Answer()
        let first = makeClient()
        first.start(key: key, options: options)
        first.foreground()
        leave(first)
        XCTAssertEqual(files(), ["queue.json", "usage.json"])
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        let count = transport.sent.count
        let second = makeClient()
        second.change { $0.setEnabled(false, now: $1) }
        second.start(key: key, options: options)
        second.foreground()
        leave(second)
        XCTAssertEqual(transport.sent.count, count)
        XCTAssertEqual(files(), [])
    }

    @MainActor
    func testAnOptionSwitchedOffDeletesItsFile() {
        var options = Monoid.Options()
        options.activityCounts = true
        let first = makeClient()
        first.start(key: key, options: options)
        first.foreground()
        leave(first)
        XCTAssertEqual(files(), ["usage.json"])

        let second = makeClient()
        second.start(key: key, options: .init())
        leave(second)
        XCTAssertEqual(files(), [])
    }

    @MainActor
    func testAKeptQueueIsSentAfterARestart() {
        var options = Monoid.Options()
        options.persistQueue = true
        transport.answer = Answer()
        let first = makeClient()
        first.start(key: key, options: options)
        first.foreground()
        leave(first)

        transport.answer = Answer(status: 202)
        let sentAgain = expectation(description: "sent again")
        transport.onSend = { sentAgain.fulfill() }
        let second = makeClient()
        second.start(key: key, options: options)
        wait(for: [sentAgain], timeout: 5)
        leave(second)
        XCTAssertEqual(transport.sent.map { $0["batch_id"] as! String }.count, 2)
        XCTAssertEqual(Set(transport.sent.map { $0["batch_id"] as! String }).count, 1)
        XCTAssertEqual(files(), [])
    }

    @MainActor
    func testRetriesByItself() {
        transport.answer = Answer()
        let twice = expectation(description: "sent twice")
        twice.expectedFulfillmentCount = 2
        transport.onSend = { twice.fulfill() }
        let client = makeClient()
        client.start(key: key, options: .init())
        client.foreground()
        leave(client)
        wait(for: [twice], timeout: 10)
        withExtendedLifetime(client) {}
    }

    func testManyThreadsAtOnce() async {
        let client = makeClient()
        await client.start(key: key, options: .init())
        client.foreground()
        DispatchQueue.concurrentPerform(iterations: 400) { client.event("tap_\($0)", value: nil) }
        await withCheckedContinuation { done in client.background { done.resume() } }
        XCTAssertEqual(transport.eventTypes.filter { $0 == "event" }.count, 400)
    }
}

final class TransportTests: XCTestCase {
    /// Answers requests inside the process.
    private final class Stub: URLProtocol {
        nonisolated(unsafe) static var answer: (Int, [String: String], String)?
        nonisolated(unsafe) static var requests: [URLRequest] = []
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            Stub.requests.append(request)
            guard let (status, headers, body) = Stub.answer else {
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
                return
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
            if (300...399).contains(status), let location = headers["Location"] {
                client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: location)!), redirectResponse: response)
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func answer(_ stub: (Int, [String: String], String)?) async -> Answer {
        Stub.answer = stub
        Stub.requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        let transport = URLSessionTransport(endpoint: URL(string: "https://api.example.com")!, key: key, configuration: configuration)
        return await withCheckedContinuation { done in transport.send(Data("{}".utf8)) { done.resume(returning: $0) } }
    }

    func testReadsTheAnswer() async {
        let paused = await answer((202, [:], #"{"accepted":0,"dropped":1,"pause_s":21600}"#))
        XCTAssertEqual([paused.status.map(Int64.init), paused.pause], [202, 21_600])
        let limited = await answer((429, ["Retry-After": "60"], #"{"error":"rate limited"}"#))
        XCTAssertEqual([limited.status.map(Int64.init), limited.retryAfter, limited.pause], [429, 60, nil])
        let broken = await answer((502, ["Retry-After": "Wed, 21 Oct 2026 07:28:00 GMT"], "<html>"))
        XCTAssertEqual([broken.status.map(Int64.init), broken.retryAfter], [502, nil])
        let offline = await answer(nil)
        XCTAssertNil(offline.status)
    }

    func testSaysNothingAboutThePhone() async throws {
        _ = await answer((202, [:], "{}"))
        let request = try XCTUnwrap(Stub.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.example.com/app/v1/batch")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer \(key)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "monoid-swift/\(sdkVersion)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Language"), "*")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
    }

    func testDoesNotFollowARedirect() async {
        _ = await answer((302, ["Location": "https://elsewhere.example.com/"], ""))
        XCTAssertEqual(Stub.requests.map { $0.url?.host }, ["api.example.com"])
    }
}

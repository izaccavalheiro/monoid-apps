import Foundation
import os

/// Milliseconds since 1970. It reads the phone's clock once and then counts with one that runs on during
/// sleep and never jumps, so somebody changing the time does not move events or timers.
struct Clock {
    private let start = Int64(Date().timeIntervalSince1970 * 1_000) - Clock.uptime()

    func now() -> Int64 { start + Clock.uptime() }

    private static func uptime() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000) }
}

/// Connects the engine to the system. All state lives on one queue, so no call waits for another.
final class Client: @unchecked Sendable {
    typealias Change = @Sendable (inout Engine, Int64) -> Void

    static let shared = Client(makeTransport: { URLSessionTransport(endpoint: $0, key: $1) }, describe: { Device.describe() }, observesApp: true)

    private let queue = DispatchQueue(label: "website.monoid", qos: .utility)
    private let clock = Clock()
    private let makeTransport: @Sendable (URL, String) -> Transport
    private let describe: @MainActor @Sendable () -> AppInfo
    private let observesApp: Bool
    private let storage: Storage
    private let logger = Logger(subsystem: "website.monoid", category: "analytics")

    // Only touched on `queue`.
    private var engine: Engine?
    private var transport: Transport?
    private var beforeStart: [Change] = []
    private var timer: DispatchSourceTimer?
    private var savedWaiting: Engine.Waiting?
    private var savedUsage: Engine.Usage?
    private var isDebug = false
    private var lifecycle: Lifecycle?
    private var whenIdle: [@Sendable () -> Void] = []

    init(
        makeTransport: @escaping @Sendable (URL, String) -> Transport, describe: @escaping @MainActor @Sendable () -> AppInfo,
        observesApp: Bool, storage: Storage = Storage()
    ) {
        self.makeTransport = makeTransport
        self.describe = describe
        self.observesApp = observesApp
        self.storage = storage
    }

    @MainActor
    func start(key: String, options: Monoid.Options) {
        let now = clock.now()
        let app = describe()
        queue.async { [self] in
            guard engine == nil else { return }
            isDebug = options.debug
            guard Names.isKey(key) else { return explain("Not started: the key must look like mnd_app_…, as shown in the dashboard.") }
            guard Client.isAllowed(options.endpoint) else { return explain("Not started: the endpoint must use https.") }

            // What an option no longer keeps is deleted, also when an earlier version of the app kept it.
            if options.persistQueue { savedWaiting = storage.read(.waiting) } else { storage.delete(.waiting) }
            if options.activityCounts { savedUsage = storage.read(.usage) } else { storage.delete(.usage) }

            var engine = Engine(
                app: app,
                options: .init(
                    consentRequired: options.consent == .required,
                    persistQueue: options.persistQueue,
                    activityCounts: options.activityCounts,
                    lifecycleEvents: options.lifecycleEvents
                ),
                waiting: savedWaiting, usage: savedUsage, now: now, makeID: RandomID.make
            )
            // An opt-out given before `start` holds from the first moment.
            beforeStart.forEach { $0(&engine, now) }
            beforeStart = []
            self.engine = engine
            transport = makeTransport(options.endpoint, key)
            settle()
            if observesApp { lifecycle = Lifecycle(client: self) }
        }
    }

    /// Without `keepsUntilStart`, a change made before `start` is dropped.
    func change(keepsUntilStart: Bool = true, _ change: @escaping Change) {
        let now = clock.now()
        queue.async { [self] in
            guard engine != nil else {
                if keepsUntilStart { beforeStart.append(change) }
                return
            }
            change(&engine!, now)
            settle()
        }
    }

    func screen(_ name: String) {
        change(keepsUntilStart: false) { [self] engine, now in
            // The name itself stays out of the log: it was refused because it may hold personal data.
            if !engine.screen(name, now: now) { explain("A screen name was refused: use letters without accents, digits, spaces and _ . / * -") }
        }
    }

    func event(_ name: String, value: Double?) {
        change(keepsUntilStart: false) { [self] engine, now in
            if !engine.event(name, value: value, now: now) {
                explain("An event was refused: names take a-z, 0-9, _ and -, without IDs, and values go from 0 to 9,999,999.99.")
            }
        }
    }

    func foreground() { change(keepsUntilStart: false) { $0.foreground(now: $1) } }

    /// `done` runs when the last events were sent, or could not be.
    func background(done: @escaping @Sendable () -> Void) {
        change(keepsUntilStart: false) { $0.background(now: $1) }
        queue.async { [self] in
            whenIdle.append(done)
            releaseIfIdle()
        }
    }

    // MARK: On the queue

    /// Sends what is due, writes what must be kept and sets the next alarm.
    private func settle() {
        guard engine != nil else { return }
        let now = clock.now()
        if let payload = engine!.poll(now: now) { send(payload) }
        store()
        timer?.cancel()
        timer = nil
        if let wake = engine!.nextWake(now: now) {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + .milliseconds(Int(max(0, wake - now))), leeway: .seconds(1))
            timer.setEventHandler { [weak self] in self?.settle() }
            timer.resume()
            self.timer = timer
        }
        releaseIfIdle()
    }

    private func send(_ payload: Payload) {
        guard let transport, let body = try? JSONEncoder().encode(payload) else { return }
        explain("Sending \(payload.events.count) events.")
        transport.send(body) { [weak self] answer in
            guard let self else { return }
            let now = clock.now()
            queue.async {
                self.explain(answer)
                self.engine?.finish(batch: payload.batchID, with: answer, now: now, random: Double.random(in: 0...1))
                self.settle()
            }
        }
    }

    private func store() {
        guard let engine else { return }
        if engine.options.persistQueue, engine.waiting != savedWaiting ?? Engine.Waiting() {
            savedWaiting = engine.waiting
            if engine.waiting.isEmpty { storage.delete(.waiting) } else { storage.write(engine.waiting, to: .waiting) }
        }
        if engine.options.activityCounts, engine.usage != savedUsage {
            savedUsage = engine.usage
            if let usage = engine.usage { storage.write(usage, to: .usage) } else { storage.delete(.usage) }
        }
    }

    private func releaseIfIdle() {
        guard !whenIdle.isEmpty, engine?.isIdle ?? true else { return }
        whenIdle.forEach { $0() }
        whenIdle = []
    }

    private static func isAllowed(_ endpoint: URL) -> Bool {
        endpoint.scheme == "https" || (endpoint.scheme == "http" && ["localhost", "127.0.0.1"].contains(endpoint.host))
    }

    private func explain(_ answer: Answer) {
        switch answer.status {
        case 202 where answer.pause != nil: explain("Collection is paused for this app. Look at its dashboard for the reason.")
        case 401: explain("Stopped until the next start: the key is unknown or was revoked.")
        case 451: explain("Stopped until the next start: this app or country may not be recorded yet.")
        case let status?: explain("The server answered \(status).")
        case nil: explain("No answer. It will be tried again.")
        }
    }

    private func explain(_ message: String) {
        if isDebug { logger.notice("\(message, privacy: .public)") }
    }
}

enum RandomID {
    /// 122 random bits as 32 hexadecimal digits, from the system's secure generator.
    static func make() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

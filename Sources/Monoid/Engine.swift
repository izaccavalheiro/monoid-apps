/// Decides what is recorded, when it is sent and what happens to each answer. It has no clock, network,
/// files or threads: `Client` gives it the time and does what it says. That is what lets every SDK pass the
/// same scenarios (`spec/scenarios.json`).
///
/// Times are milliseconds since 1970 from a clock that never jumps (see `Clock`).
struct Engine {
    struct Options: Equatable {
        var consentRequired = false
        var persistQueue = false
        var activityCounts = false
        var lifecycleEvents = false
    }

    /// What `persistQueue` keeps on disk.
    struct Waiting: Codable, Equatable {
        var batches: [Batch] = []
        var events: [Event] = []
        var isEmpty: Bool { batches.isEmpty && events.isEmpty }
    }

    /// What `activityCounts` keeps on disk: two dates, and the version, to notice an update.
    struct Usage: Codable, Equatable {
        var lastDay: Int64
        var firstWeek: Int64
        var version: String?
    }

    enum Limits {
        // At most 450 bytes each, so the queue stays under 256 KB and a batch far under the server's 64 KB.
        static let queue = 500
        static let batch = 50
        static let sendAt = 20
        static let sendAfter: Int64 = 30_000
        static let eventLife: Int64 = 24 * 60 * 60_000
        static let newSessionAfter: Int64 = 30 * 60_000
        static let longestStretch: Int64 = 30 * 60_000
        static let firstRetry: Int64 = 5_000
        static let lastRetry: Int64 = 15 * 60_000
        static let cohortWeeks: Int64 = 12
        static let largestValue = 9_999_999.99
    }

    let app: AppInfo
    let options: Options
    private let makeID: () -> String

    private(set) var waiting = Waiting()
    private(set) var usage: Usage?

    private var enabled = true
    private var consent: Bool?
    private var isOver = false              // refused until the next app start (401, 451)
    private var pausedUntil: Int64?

    private var session: String?
    private var sessionReported = false
    /// The screen that is open. Kept while nothing may be recorded, but only this one name and never on disk.
    private var screenName: String?
    private var foregroundSince: Int64?
    private var backgroundSince: Int64?

    private var isSending = false
    private var flush = false
    private var waitingSince: Int64?
    private var failures = 0
    private var retryAt: Int64?

    init(app: AppInfo, options: Options, waiting: Waiting? = nil, usage: Usage? = nil, now: Int64, makeID: @escaping () -> String) {
        self.app = app
        self.options = options
        self.makeID = makeID
        if options.persistQueue, let waiting, !waiting.isEmpty {
            self.waiting = waiting
            waitingSince = now
        }
        if options.activityCounts { self.usage = usage }
    }

    // MARK: What the app does

    /// Whether the person or the app has said no. Nothing recorded may then stay in memory or on disk.
    var isRefused: Bool { !enabled || consent == false }

    private var isAllowed: Bool { !isRefused && !(options.consentRequired && consent == nil) }

    private func isRecording(_ now: Int64) -> Bool {
        isAllowed && !isOver && now >= pausedUntil ?? now
    }

    mutating func setEnabled(_ value: Bool, now: Int64) { changePermission(now: now) { $0.enabled = value } }
    mutating func setConsent(_ value: Bool, now: Int64) { changePermission(now: now) { $0.consent = value } }

    private mutating func changePermission(now: Int64, _ change: (inout Engine) -> Void) {
        let before = isAllowed
        change(&self)
        if isRefused {
            forgetEverything()
            usage = nil
        } else if isAllowed && !before && foregroundSince != nil {
            // The time before the permission is nobody's business. A yes counts from now on, for the screen that is open too.
            foregroundSince = nil
            foreground(now: now)
            if let screenName, isRecording(now) { add(now: now, type: "screen") { $0.name = screenName } }
        }
    }

    mutating func foreground(now: Int64) {
        guard foregroundSince == nil else { return }
        if let since = backgroundSince, now - since >= Limits.newSessionAfter {
            endSession()
            screenName = nil
        }
        foregroundSince = now
        backgroundSince = nil
        guard isRecording(now) else { return }
        openSession(now: now)
        if options.lifecycleEvents { add(now: now, type: "event") { $0.name = "app_open" } }
    }

    mutating func background(now: Int64) {
        guard let since = foregroundSince else { return }
        foregroundSince = nil
        backgroundSince = now
        guard isRecording(now) else { return }
        if options.lifecycleEvents { add(now: now, type: "event") { $0.name = "app_background" } }
        // A session nobody was told about has no time either.
        if sessionReported, now > since { add(now: now, type: "session_time") { $0.durationMs = min(now - since, Limits.longestStretch) } }
        flush = true
    }

    /// False when the name is refused.
    mutating func screen(_ name: String, now: Int64) -> Bool {
        guard let name = Names.screen(name) else { return false }
        screenName = name
        guard isRecording(now) else { return true }
        add(now: now, type: "screen") { $0.name = name }
        return true
    }

    /// False when the name or the value is refused.
    mutating func event(_ name: String, value: Double?, now: Int64) -> Bool {
        guard let name = Names.event(name), (0...Limits.largestValue).contains(value ?? 0) else { return false }
        guard isRecording(now) else { return true }
        add(now: now, type: "event") { [screenName] in
            $0.name = name
            $0.value = value
            $0.screen = screenName
        }
        return true
    }

    // MARK: Sessions

    /// Reports the session once the app is on screen. What a push or a background task records before that
    /// carries the session's ID, but does not count as somebody opening the app.
    private mutating func openSession(now: Int64) {
        guard foregroundSince != nil, !sessionReported else { return }
        sessionReported = true
        let isFirstUse = usage == nil
        let isUpdate = usage?.version != nil && app.version != nil && usage?.version != app.version
        let active = options.activityCounts ? countActivity(now: now) : nil
        append(Event(type: "session_start", session: sessionID(), at: now, active: active), now: now)
        guard options.activityCounts else { return }
        if isFirstUse { append(Event(type: "event", session: sessionID(), at: now, name: "app_install"), now: now) }
        if isUpdate { append(Event(type: "event", session: sessionID(), at: now, name: "app_update"), now: now) }
    }

    /// The phone works out whether this is its first session of the day, week and month, so the server never
    /// has to recognise it.
    private mutating func countActivity(now: Int64) -> Activity {
        let today = Day(at: now)
        let last = usage.map { Day(number: $0.lastDay) }
        let firstWeek = usage?.firstWeek ?? today.monday.number
        usage = Usage(lastDay: today.number, firstWeek: firstWeek, version: app.version ?? usage?.version)
        let isNewWeek = last?.monday != today.monday
        let age = (today.monday.number - firstWeek) / 7
        return Activity(
            day: last != today,
            week: isNewWeek,
            month: !(last?.isSameMonth(as: today) ?? false),
            cohort: isNewWeek && (0...Limits.cohortWeeks).contains(age) ? Day(number: firstWeek).iso : nil
        )
    }

    private mutating func sessionID() -> String {
        if let session { return session }
        let id = makeID()
        session = id
        return id
    }

    private mutating func endSession() {
        session = nil
        sessionReported = false
    }

    // MARK: The queue

    private mutating func add(now: Int64, type: String, _ fill: (inout Event) -> Void) {
        openSession(now: now)
        var event = Event(type: type, session: sessionID(), at: now)
        fill(&event)
        append(event, now: now)
    }

    private mutating func append(_ event: Event, now: Int64) {
        if waiting.events.isEmpty { waitingSince = now }
        waiting.events.append(event)
        // The oldest go first, but never out of a batch that is on its way.
        let held = isSending ? 1 : 0
        while waiting.batches.reduce(waiting.events.count, { $0 + $1.events.count }) > Limits.queue {
            if waiting.batches.count > held {
                waiting.batches[held].events.removeFirst()
                if waiting.batches[held].events.isEmpty { waiting.batches.remove(at: held) }
            } else {
                waiting.events.removeFirst()
            }
        }
    }

    private mutating func forgetEverything() {
        endSession()
        waiting = Waiting()
        isSending = false
        flush = false
        waitingSince = nil
        failures = 0
        retryAt = nil
    }

    private mutating func dropExpired(now: Int64) {
        let oldest = now - Limits.eventLife
        waiting.events.removeAll { $0.at < oldest }
        waiting.batches = waiting.batches.compactMap { batch in
            let events = batch.events.filter { $0.at >= oldest }
            return events.isEmpty ? nil : Batch(id: batch.id, events: events)
        }
    }

    // MARK: Sending

    /// The batch to send now, if any. Call it after every change and at `nextWake`.
    mutating func poll(now: Int64) -> Payload? {
        guard isRecording(now), !isSending else { return nil }
        dropExpired(now: now)
        guard now >= retryAt ?? now else { return nil }
        if waiting.batches.isEmpty {
            guard !waiting.events.isEmpty else {
                flush = false
                return nil
            }
            guard flush || waiting.events.count >= Limits.sendAt || now >= sendAt(now) else { return nil }
            waiting.batches = [Batch(id: makeID(), events: Array(waiting.events.prefix(Limits.batch)))]
            waiting.events.removeFirst(min(Limits.batch, waiting.events.count))
            waitingSince = now
        }
        isSending = true
        let batch = waiting.batches[0]
        return Payload(batchID: batch.id, sentAt: now, app: app, events: batch.events)
    }

    /// When `poll` should be called again if nothing else happens.
    func nextWake(now: Int64) -> Int64? {
        guard isRecording(now), !isSending, !waiting.isEmpty else { return nil }
        return max(retryAt ?? now, waiting.batches.isEmpty && !flush ? sendAt(now) : now)
    }

    /// Nothing is on its way and nothing could go now: the app may be suspended.
    var isIdle: Bool { !isSending }

    private func sendAt(_ now: Int64) -> Int64 { (waitingSince ?? now) + Limits.sendAfter }

    /// `random` is between 0 and 1. It spreads the retries of many phones.
    mutating func finish(batch id: String, with answer: Answer, now: Int64, random: Double) {
        // An answer to a batch that was forgotten in the meantime says nothing about the present.
        guard isSending, let batch = waiting.batches.first, batch.id == id else { return }
        isSending = false
        switch answer.status {
        case 401, 451:
            forgetEverything()
            isOver = true
        case 413 where batch.events.count > 1:
            let half = batch.events.count / 2
            waiting.batches.replaceSubrange(0...0, with: [
                Batch(id: makeID(), events: Array(batch.events[..<half])),
                Batch(id: makeID(), events: Array(batch.events[half...])),
            ])
        case nil, 408, 429, .some(500...):
            failures += 1
            let wait = answer.retryAfter.map { max(Limits.firstRetry, min($0, 86_400) * 1_000) }
                ?? Engine.backoff(failures: failures, random: random)
            retryAt = now + wait
        default:
            waiting.batches.removeFirst()
            failures = 0
            retryAt = nil
            if let pause = answer.pause, pause > 0 {
                forgetEverything()
                pausedUntil = now + min(pause, 86_400) * 1_000
            }
        }
    }

    /// 5 seconds, doubling to 15 minutes, spread by a fifth either way.
    static func backoff(failures: Int, random: Double) -> Int64 {
        let base = min(Limits.firstRetry << Int64(min(failures - 1, 10)), Limits.lastRetry)
        return Int64(Double(base) * (0.8 + 0.4 * random))
    }
}

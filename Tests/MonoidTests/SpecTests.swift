import XCTest
@testable import Monoid

/// Reads `spec/`, which every SDK and the server share. `spec/README.md` explains the format.
enum Spec {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    static func load<Value: Decodable>(_ name: String) throws -> Value {
        try JSONDecoder().decode(Value.self, from: Data(contentsOf: root.appendingPathComponent("spec/\(name).json")))
    }
}

final class SpecTests: XCTestCase {
    private struct NameCases: Decodable {
        struct Name: Decodable { var name: String; var sent: String? }
        struct Value: Decodable { var value: Double; var sent: Bool }
        struct Detail: Decodable { var field: String; var value: String; var sent: String? }
        var screens: [Name]
        var events: [Name]
        var values: [Value]
        var app: [Detail]
    }

    func testNames() throws {
        let spec: NameCases = try Spec.load("names")
        for row in spec.screens { XCTAssertEqual(Names.screen(row.name), row.sent, row.name) }
        for row in spec.events { XCTAssertEqual(Names.event(row.name), row.sent, row.name) }
        for row in spec.values {
            var engine = Engine(app: .test(), options: .init(), now: 0, makeID: RandomID.make)
            XCTAssertEqual(engine.event("total", value: row.value, now: 0), row.sent, "\(row.value)")
        }
        for row in spec.app {
            let value = { (field: String) in field == row.field ? row.value : nil }
            let app = AppInfo(device: "phone", os: value("os"), version: value("version"), build: value("build"), lang: value("lang"))
            let sent = ["os": app.os, "version": app.version, "build": app.build, "lang": app.lang]
            XCTAssertEqual(sent[row.field]!, row.sent, "\(row.field) \(row.value)")
        }
    }

    func testBackoff() throws {
        struct Row: Decodable { var failures: Int; var random: Double; var ms: Int64 }
        let rows: [Row] = try Spec.load("backoff")
        for row in rows { XCTAssertEqual(Engine.backoff(failures: row.failures, random: row.random), row.ms, "\(row)") }
    }

    func testScenarios() throws {
        let scenarios: [Scenario] = try Spec.load("scenarios")
        XCTAssertGreaterThan(scenarios.count, 30)
        for scenario in scenarios { try Player(scenario).play() }
    }
}

struct Scenario: Decodable {
    struct Options: Decodable {
        var consent: String?
        var persist_queue: Bool?
        var activity_counts: Bool?
        var lifecycle_events: Bool?
    }

    struct Step: Decodable {
        var `do`: String?
        var expect: String?
        var s: Int64?
        var name: String?
        var value: Value?
        var times: Int?
        var version: String?
        var status: Int?
        var retry_after: Int64?
        var pause_s: Int64?
        var events: [Expected]?
        var count: Int?
        var batch: String?
        var all_named: String?
        var in_s: Int64?
    }

    /// `true` for a permission, a number for an event.
    enum Value: Decodable {
        case flag(Bool), number(Double)
        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let flag = try? container.decode(Bool.self) { self = .flag(flag) } else { self = .number(try container.decode(Double.self)) }
        }
        var flag: Bool { if case .flag(let value) = self { return value } else { return false } }
        var number: Double? { if case .number(let value) = self { return value } else { return nil } }
    }

    struct Expected: Decodable {
        var type: String
        var session: String
        var ago_s: Int64
        var name: String?
        var value: Double?
        var screen: String?
        var duration_ms: Int64?
        var active: Activity?
    }

    var name: String
    var options: Options?
    var steps: [Step]
}

/// Plays a scenario against the engine, asking after every step whether something is to be sent.
private final class Player {
    private let scenario: Scenario
    private var engine: Engine
    private var now: Int64 = 1_797_984_000_000 // Wednesday 2026-12-23, 00:00 UTC
    private var sent: Payload?
    private var onItsWay: String?
    private var sessions: [String: String] = [:]
    private var batches: [String: String] = [:]

    init(_ scenario: Scenario) {
        self.scenario = scenario
        engine = Player.engine(scenario, version: "1.0.0", now: now)
    }

    private static func engine(_ scenario: Scenario, version: String, waiting: Engine.Waiting? = nil, usage: Engine.Usage? = nil, now: Int64) -> Engine {
        let options = scenario.options
        return Engine(app: .test(version: version), options: .init(
            consentRequired: options?.consent == "required", persistQueue: options?.persist_queue ?? false,
            activityCounts: options?.activity_counts ?? false, lifecycleEvents: options?.lifecycle_events ?? false
        ), waiting: waiting, usage: usage, now: now, makeID: RandomID.make)
    }

    func play() throws {
        for (index, step) in scenario.steps.enumerated() {
            let place = "\(scenario.name), step \(index + 1)"
            if let action = step.do {
                XCTAssertNil(sent, "\(place): a batch was sent that the scenario does not mention")
                for _ in 0..<(step.times ?? 1) {
                    try perform(action, step, place)
                    poll(place)
                }
            } else {
                check(step, place)
            }
        }
        XCTAssertNil(sent, "\(scenario.name): a batch was sent after the last step")
    }

    private func poll(_ place: String) {
        guard let payload = engine.poll(now: now) else { return }
        XCTAssertNil(sent, "\(place): two batches at once")
        sent = payload
        onItsWay = payload.batchID
    }

    private func perform(_ action: String, _ step: Scenario.Step, _ place: String) throws {
        switch action {
        case "foreground": engine.foreground(now: now)
        case "background": engine.background(now: now)
        case "screen": _ = engine.screen(step.name!, now: now)
        case "event": _ = engine.event(step.name!, value: step.value?.number, now: now)
        case "consent": engine.setConsent(step.value!.flag, now: now)
        case "enabled": engine.setEnabled(step.value!.flag, now: now)
        case "wait": now += step.s! * 1_000
        case "answer":
            let id = try XCTUnwrap(onItsWay, place)
            onItsWay = nil
            engine.finish(batch: id, with: Answer(status: step.status, retryAfter: step.retry_after, pause: step.pause_s), now: now, random: 0.5)
        case "restart":
            // Through JSON, as on disk.
            let waiting = try JSONDecoder().decode(Engine.Waiting.self, from: JSONEncoder().encode(engine.waiting))
            let usage = try engine.usage.map { try JSONDecoder().decode(Engine.Usage.self, from: JSONEncoder().encode($0)) }
            engine = Player.engine(scenario, version: step.version ?? "1.0.0", waiting: waiting, usage: usage, now: now)
        default: XCTFail("\(place): unknown step \(action)")
        }
    }

    private func check(_ step: Scenario.Step, _ place: String) {
        switch step.expect {
        case "nothing": XCTAssertNil(sent, place)
        case "wake": XCTAssertEqual(engine.nextWake(now: now).map { $0 - now }, step.in_s.map { $0 * 1_000 }, place)
        case "send":
            guard let payload = sent else { return XCTFail("\(place): nothing was sent") }
            sent = nil
            XCTAssertEqual(payload.sentAt, now, place)
            if let count = step.count { XCTAssertEqual(payload.events.count, count, place) }
            if let label = step.batch { same(&batches, label, payload.batchID, place) }
            if let name = step.all_named { XCTAssertTrue(payload.events.allSatisfy { $0.name == name }, place) }
            guard let expected = step.events else { return }
            XCTAssertEqual(payload.events.map(\.type), expected.map(\.type), place)
            for (event, wanted) in zip(payload.events, expected) {
                same(&sessions, wanted.session, event.session, place)
                XCTAssertEqual(now - event.at, wanted.ago_s * 1_000, "\(place): \(wanted.type)")
                XCTAssertEqual(event.name, wanted.name, place)
                XCTAssertEqual(event.value, wanted.value, place)
                XCTAssertEqual(event.screen, wanted.screen, place)
                XCTAssertEqual(event.durationMs, wanted.duration_ms, place)
                XCTAssertEqual(event.active, wanted.active, place)
            }
        default: XCTFail("\(place): unknown expectation")
        }
    }

    /// The same label must always mean the same ID, and another label another one.
    private func same(_ known: inout [String: String], _ label: String, _ id: String, _ place: String) {
        if let before = known[label] {
            XCTAssertEqual(before, id, "\(place): \(label) changed")
        } else {
            XCTAssertFalse(known.values.contains(id), "\(place): \(label) should be new")
            known[label] = id
        }
    }
}

extension AppInfo {
    static func test(version: String? = "1.0.0") -> AppInfo { AppInfo(device: "phone", os: "18", version: version, build: "1", lang: "en") }
}

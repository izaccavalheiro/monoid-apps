import XCTest
@testable import Monoid

final class CoreTests: XCTestCase {
    func testDaysAgreeWithTheCalendar() {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        // Every 13th day over 200 years covers every weekday, month end and kind of leap year.
        for number in stride(from: Int64(-36_500), through: 36_500, by: 13) {
            let date = Date(timeIntervalSince1970: Double(number) * 86_400)
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let day = Day(at: number * 86_400_000 + 1)
            XCTAssertEqual(day.number, number)
            XCTAssertEqual(day.iso, String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!))
            XCTAssertEqual(Double(day.monday.number) * 86_400, calendar.dateInterval(of: .weekOfYear, for: date)!.start.timeIntervalSince1970)
        }
    }

    func testTheWireFormat() throws {
        let events = [
            Event(type: "session_start", session: "s", at: 1, active: Activity(day: true, week: false, month: false)),
            Event(type: "event", session: "s", at: 2, name: "purchase", value: 9.9, screen: "Pricing"),
            Event(type: "session_time", session: "s", at: 3, durationMs: 50_000),
        ]
        let data = try JSONEncoder().encode(Payload(batchID: "b", sentAt: 4, app: .test(), events: events))
        let expected = """
        {"batch_id":"b","sent_at":4,
         "app":{"platform":"ios","device":"phone","os":"18","version":"1.0.0","build":"1","lang":"en","sdk":"swift/\(sdkVersion)"},
         "events":[{"type":"session_start","session":"s","at":1,"active":{"day":true,"week":false,"month":false}},
          {"type":"event","session":"s","at":2,"name":"purchase","value":9.9,"screen":"Pricing"},
          {"type":"session_time","session":"s","at":3,"duration_ms":50000}]}
        """
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: data) as? NSDictionary,
            try JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary
        )
    }

    func testAnEventStaysUnder450Bytes() throws {
        let name = String(repeating: "a", count: 128)
        let event = Event(type: "event", session: RandomID.make(), at: .max, name: String(name.prefix(64)), value: 9_999_999.99, screen: name)
        XCTAssertLessThan(try JSONEncoder().encode(event).count, 450)
    }

    func testRandomIDsAreLongEnoughForTheServer() {
        let ids = (0..<100).map { _ in RandomID.make() }
        XCTAssertEqual(Set(ids).count, 100)
        for id in ids { XCTAssertTrue(Pattern(#"\A[0-9a-f]{32}\z"#).matches(id), id) }
    }

    func testTheClockStartsAtThePhonesTime() {
        XCTAssertEqual(Double(Clock().now()), Date().timeIntervalSince1970 * 1_000, accuracy: 1_000)
    }

    /// The SDK must not even mention an API that identifies a device or needs a declared reason.
    func testNoForbiddenAPI() throws {
        let forbidden = [
            "ASIdentifierManager", "AdSupport", "AppTrackingTransparency", "identifierForVendor", "DCDevice", "UserDefaults",
            "systemUptime", "mach_absolute_time", "utsname", "CTTelephony", "CLLocation", "UIScreen", "TimeZone", "UIDevice.current.name",
            "creationDate", "modificationDate", "volumeAvailableCapacity", "activeInputModes",
        ]
        let folder = Spec.root.appendingPathComponent("Sources/Monoid")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 5)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in forbidden { XCTAssertFalse(text.contains(word), "\(file.lastPathComponent) mentions \(word)") }
        }
    }

    func testThePrivacyManifest() throws {
        let data = try Data(contentsOf: Spec.root.appendingPathComponent("Sources/Monoid/PrivacyInfo.xcprivacy"))
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((manifest["NSPrivacyAccessedAPITypes"] as? [Any])?.count, 0)
        let types = try XCTUnwrap(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        XCTAssertEqual(types.compactMap { $0["NSPrivacyCollectedDataType"] as? String },
                       ["NSPrivacyCollectedDataTypeProductInteraction", "NSPrivacyCollectedDataTypeCoarseLocation"])
        for type in types {
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeLinked"] as? Bool, false)
            XCTAssertEqual(type["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
        }
    }
}

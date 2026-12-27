import Foundation

// What travels to POST /app/v1/batch, version 1. The same types are written to disk for `persistQueue`.

/// Coarse on purpose, so that the values together do not single out a device.
struct AppInfo: Encodable, Equatable {
    var platform = "ios"
    var device: String
    var os: String?
    var version: String?
    var build: String?
    var lang: String?
    var sdk = "swift/\(sdkVersion)"

    init(device: String, os: String?, version: String?, build: String?, lang: String?) {
        self.device = device
        // The server leaves out what does not match, so it need not leave the phone.
        self.os = AppInfo.valid(os, AppInfo.osPattern)
        self.version = AppInfo.valid(version, AppInfo.versionPattern)
        self.build = AppInfo.valid(build, AppInfo.buildPattern)
        self.lang = AppInfo.valid(lang?.lowercased(), AppInfo.langPattern)
    }

    private static let osPattern = Pattern(#"\A[0-9]{1,3}\z"#)
    private static let versionPattern = Pattern(#"\A[0-9]{1,5}(\.[0-9]{1,5}){0,3}(-[a-z]{1,10}(\.?[0-9]{1,3})?)?\z"#)
    private static let buildPattern = Pattern(#"\A[0-9]{1,10}(\.[0-9]{1,5}){0,3}\z"#)
    private static let langPattern = Pattern(#"\A[a-z]{2,3}\z"#)

    private static func valid(_ value: String?, _ pattern: Pattern) -> String? {
        value.flatMap { pattern.matches($0) ? $0 : nil }
    }
}

struct Activity: Codable, Equatable {
    var day: Bool
    var week: Bool
    var month: Bool
    var cohort: String?
}

struct Event: Codable, Equatable {
    var type: String
    var session: String
    var at: Int64
    var name: String?
    var value: Double?
    var screen: String?
    var durationMs: Int64?
    var active: Activity?

    enum CodingKeys: String, CodingKey {
        case type, session, at, name, value, screen, active
        case durationMs = "duration_ms"
    }
}

/// Events sent together. A retry keeps the ID, which is how the server stores a batch only once.
struct Batch: Codable, Equatable {
    var id: String
    var events: [Event]
}

struct Payload: Encodable {
    var batchID: String
    var sentAt: Int64
    var app: AppInfo
    var events: [Event]

    enum CodingKeys: String, CodingKey {
        case app, events
        case batchID = "batch_id"
        case sentAt = "sent_at"
    }
}

/// The server's answer. `status` is nil when there was none.
struct Answer {
    var status: Int?
    var retryAfter: Int64?
    var pause: Int64?
}

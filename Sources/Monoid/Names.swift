import Foundation

/// The rules for names, the same as the server's. `spec/names.json` holds the cases both must pass.
enum Names {
    // Matches count as somebody's ID and become "*". The order matters: a UUID is also a long token.
    private static let ids = [
        Pattern("(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"),
        Pattern("(?=[A-Za-z0-9_-]*[0-9])[A-Za-z0-9_-]{20,}"),
        Pattern("(?i)(?=[a-f]*[0-9])[0-9a-f]{8,}"),
        Pattern("[0-9](?:[ ._/-]*[0-9]){4,}"),
    ]
    private static let screen = Pattern(#"\A(?=[ _.-]*[A-Za-z0-9/*])[A-Za-z0-9 _./*-]{1,128}\z"#)
    private static let event = Pattern(#"\A[a-z0-9_][a-z0-9_-]{0,63}\z"#)
    private static let refusedInEvent = Pattern(#"\Ajs_(error|rejection|warning)_|[0-9]{5}|(?=[a-f]*[0-9])[0-9a-f]{8}|(?=[a-z]*[0-9])[a-z0-9]{20}"#)
    private static let key = Pattern(#"\Amnd_app_[A-Za-z0-9_-]{32}\z"#)

    /// The screen name to send, or nil when the server would refuse it.
    static func screen(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Checked first, so that no pattern below runs on a text of unlimited length.
        guard screen.matches(trimmed) else { return nil }
        return ids.reduce(trimmed) { $1.replaceAll(in: $0, with: "*") }
    }

    /// The event name to send, or nil when the server would refuse it.
    static func event(_ name: String) -> String? {
        let lower = name.lowercased()
        return event.matches(lower) && !refusedInEvent.matches(lower) ? lower : nil
    }

    static func isKey(_ text: String) -> Bool { key.matches(text) }
}

/// Compiled once. `String.range(of:options: .regularExpression)` compiles on every call, and its first use loads an
/// engine that takes noticeable time on a busy phone.
struct Pattern: @unchecked Sendable {
    private let regex: NSRegularExpression

    /// Only for the constants of this SDK, which the tests run.
    init(_ pattern: String) { regex = try! NSRegularExpression(pattern: pattern) }

    func matches(_ text: String) -> Bool { regex.firstMatch(in: text, range: whole(text)) != nil }

    func replaceAll(in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: whole(text), withTemplate: template)
    }

    private func whole(_ text: String) -> NSRange { NSRange(location: 0, length: text.utf16.count) }
}

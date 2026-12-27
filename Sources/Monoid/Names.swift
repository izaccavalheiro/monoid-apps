import Foundation

/// The rules for names, the same as the server's. `spec/names.json` holds the cases both must pass.
enum Names {
    // Matches count as somebody's ID and become "*". The order matters: a UUID is also a long token.
    private static let ids = [
        "(?i)[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",
        "(?=[A-Za-z0-9_-]*[0-9])[A-Za-z0-9_-]{20,}",
        "(?i)(?=[a-f]*[0-9])[0-9a-f]{8,}",
        "[0-9](?:[ ._/-]*[0-9]){4,}",
    ]
    private static let screenPattern = "^(?=[ _.-]*[A-Za-z0-9/*])[A-Za-z0-9 _./*-]{1,128}$"
    private static let eventPattern = "^[a-z0-9_][a-z0-9_-]{0,63}$"
    private static let refusedInEvent = "^js_(error|rejection|warning)_|[0-9]{5}|(?=[a-f]*[0-9])[0-9a-f]{8}|(?=[a-z]*[0-9])[a-z0-9]{20}"

    /// The screen name to send, or nil when the server would refuse it.
    static func screen(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Checked first, so that no pattern below runs on a text of unlimited length.
        guard matches(trimmed, screenPattern) else { return nil }
        return ids.reduce(trimmed) { $0.replacingOccurrences(of: $1, with: "*", options: .regularExpression) }
    }

    /// The event name to send, or nil when the server would refuse it.
    static func event(_ name: String) -> String? {
        let lower = name.lowercased()
        return matches(lower, eventPattern) && !matches(lower, refusedInEvent) ? lower : nil
    }

    static func isKey(_ key: String) -> Bool { matches(key, "^mnd_app_[A-Za-z0-9_-]{32}$") }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        // In these patterns "$" would also match before a final line break.
        !text.contains("\n") && text.range(of: pattern, options: .regularExpression) != nil
    }
}

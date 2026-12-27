import Foundation

/// The two files of the opt-ins, in Application Support and left out of backups, so that a restored phone
/// does not count as the old one. Every failure is ignored: the app must never notice this.
struct Storage: Sendable {
    enum File: String {
        case waiting = "queue.json"
        case usage = "usage.json"
    }

    var folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("website.monoid", isDirectory: true)

    func read<Value: Decodable>(_ file: File) -> Value? {
        guard let url = url(file), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func write<Value: Encodable>(_ value: Value, to file: File) {
        guard var folder, let url = url(file), let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try? data.write(to: url, options: .atomic)
    }

    func delete(_ file: File) {
        guard let folder, let url = url(file) else { return }
        try? FileManager.default.removeItem(at: url)
        if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func url(_ file: File) -> URL? { folder?.appendingPathComponent(file.rawValue) }
}

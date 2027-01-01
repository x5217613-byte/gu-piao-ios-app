import Foundation

struct LocalBackupRecord: Codable, Identifiable {
    let id: UUID
    let createdAt: Date
    let version: Int
    let bytes: Int
    var filename: String { id.uuidString + ".json" }
}

/// Separate generated copies only. Never receives a ledger URL or changes account state.
struct LocalBackupHistory {
    let root: URL
    private static let isolatedID = UUID()
    init(root: URL? = nil) {
        if let root { self.root = root; return }
        let env = ProcessInfo.processInfo.environment
        #if DEBUG
        if env["GUPIAO_UI_TEST_MODE"] == "1" || env["XCTestConfigurationFilePath"] != nil || env["GUPIAO_ISOLATED_TEST_HOST"] == "1" || NSClassFromString("XCTestCase") != nil {
            let id = env["GUPIAO_UI_TEST_SESSION"].flatMap(UUID.init(uuidString:)) ?? Self.isolatedID
            self.root = FileManager.default.temporaryDirectory.appendingPathComponent("backup-history-test-" + id.uuidString)
            return
        }
        #endif
        self.root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("GeneratedBackups")
    }
    private var indexURL: URL { root.appendingPathComponent("history.json") }
    var indexIsReadable: Bool {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return true }
        guard let data = try? Data(contentsOf: indexURL) else { return false }
        return (try? JSONDecoder().decode([LocalBackupRecord].self, from: data)) != nil
    }
    func records() -> [LocalBackupRecord] {
        guard let data = try? Data(contentsOf: indexURL), let records = try? JSONDecoder().decode([LocalBackupRecord].self, from: data) else { return [] }
        return records.sorted { $0.createdAt > $1.createdAt }
    }
    func generate(_ payload: BackupPayload) throws -> LocalBackupRecord {
        guard indexIsReadable else { throw CocoaError(.fileReadCorruptFile) }
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        guard data.count <= 8 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
        let record = LocalBackupRecord(id: UUID(), createdAt: Date(), version: payload.version, bytes: data.count)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try data.write(to: url(record), options: .atomic)
        try JSONEncoder().encode([record] + records()).write(to: indexURL, options: .atomic)
        return record
    }
    func url(_ record: LocalBackupRecord) -> URL { root.appendingPathComponent(record.filename) }
    func payload(_ record: LocalBackupRecord) throws -> BackupPayload {
        let data = try Data(contentsOf: url(record))
        guard data.count <= 8 * 1024 * 1024 else { throw CashBacktestError.invalid("本地备份超过8MB") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(BackupPayload.self, from: data)
        return payload
    }
    func clearGeneratedCopies() throws {
        guard indexIsReadable else { throw CocoaError(.fileReadCorruptFile) }
        // UUID filenames cannot escape this private directory. Externally saved copies stay intact.
        for record in records() where FileManager.default.fileExists(atPath: url(record).path) {
            try FileManager.default.removeItem(at: url(record))
        }
        if FileManager.default.fileExists(atPath: indexURL.path) { try Data("[]".utf8).write(to: indexURL, options: .atomic) }
    }
}

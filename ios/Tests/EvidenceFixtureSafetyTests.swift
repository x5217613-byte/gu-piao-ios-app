import XCTest
@testable import GuPiao

final class EvidenceFixtureSafetyTests: XCTestCase {
    func testGeneratedBackupHistoryRoundTripAndClearCannotTouchLedgerOrExternalCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ledger = directory.appendingPathComponent("state.json")
        let external = directory.appendingPathComponent("external.json")
        let bytes = Data("original ledger sentinel".utf8)
        try bytes.write(to: ledger); try bytes.write(to: external)
        let history = LocalBackupHistory(root: directory.appendingPathComponent("history"))
        let payload = BackupPayload(version: 2, watchlist: [], accounts: [], reminders: [], theme: "light")
        let record = try history.generate(payload)
        XCTAssertEqual(history.records().count, 1)
        XCTAssertEqual(try history.payload(record).version, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: history.url(record).path))
        XCTAssertEqual(LocalBackupHistory(root: history.root).records().first?.id, record.id)
        try history.clearGeneratedCopies()
        XCTAssertTrue(history.records().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.url(record).path))
        XCTAssertEqual(try Data(contentsOf: ledger), bytes)
        XCTAssertEqual(try Data(contentsOf: external), bytes)
    }
    func testLedgerFailuresExplainRecoveryWithoutExposingTechnicalError() {
        let conflict = LedgerFailureMessage.text(for: StateError.revisionConflict)
        XCTAssertTrue(conflict.contains("原账已有变化")); XCTAssertTrue(conflict.contains("重新预览"))
        for error in [StateError.revisionConflict, .invalid, .unsafeBoundaryChange] {
            let text = LedgerFailureMessage.text(for: error)
            XCTAssertTrue(text.contains("账目已保留")); XCTAssertFalse(text.contains("StateError"))
        }
        XCTAssertFalse(LedgerFailureMessage.text(for: CocoaError(.fileWriteUnknown)).contains("NSCocoa"))
    }
    func testDemonstrationTradeBalancesAndDoesNotInventProfit() {
        var account = PaperAccount(name: "仅演示", cash: 100000, principal: 100000)
        UIEvidenceFixtures.seedTrade(&account)
        XCTAssertEqual(account.trades.count, 1)
        XCTAssertEqual(account.cash + 1000 + 5, account.principal)
        XCTAssertEqual(account.trades[0].cashAfter, account.cash)
        XCTAssertTrue(account.trades[0].reason.contains("演示"))
    }
    func testAHFixturesPassDisplayValidationButNeverTriggerTrading() {
        for stock in [UIEvidenceFixtures.aStock, UIEvidenceFixtures.hStock] {
            let quote = UIEvidenceFixtures.quote(stock)
            XCTAssertTrue(DataFreshness.canDisplay(quote))
            XCTAssertFalse(DataFreshness.canTrigger(quote))
            XCTAssertEqual(quote.market, stock.market)
        }
        XCTAssertEqual(AHPremium.premiumPct(aPriceCNY: 10, hkPriceHKD: 10, hkdToCny: UIEvidenceFixtures.fx.hkdToCny), 25)
    }
    func testOriginalBodyAndParseFailureRemainDistinct() {
        let rows = UIEvidenceFixtures.announcements(for: UIEvidenceFixtures.aStock)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[0].body?.contains("演示原文") == true)
        let reading = AnnouncementInterpreter.read(title: rows[0].title, body: rows[0].body)
        XCTAssertTrue(reading.amountsDates.contains("2亿元"))
        XCTAssertNil(rows[1].body); XCTAssertTrue(rows[1].url.isEmpty)
        XCTAssertTrue(UIEvidenceFixtures.announcements(for: UIEvidenceFixtures.hStock).isEmpty)
    }
}

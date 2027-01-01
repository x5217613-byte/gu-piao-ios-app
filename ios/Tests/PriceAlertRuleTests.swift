import XCTest
@testable import GuPiao

final class PriceAlertRuleTests: XCTestCase {
    private struct Expected: Decodable { let trigger: Bool; let enabled: Bool; let armed: Bool; let seq: Int }
    private struct Fixture: Decodable {
        let id: String; let condition: String; let repeatMode: String; let direction: String
        let targetPrice: Double; let targetChangePct: Double?; let enabled: Bool; let armed: Bool; let seq: Int
        let price: Double; let changePct: Double?; let trusted: Bool; let expected: Expected
    }
    func testSharedAlertRules() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("price-alert-rule-fixtures.json")
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        XCTAssertEqual(fixtures.count, 16)
        for f in fixtures {
            let alert = PriceAlert(code: "510300", name: "fixture", direction: f.direction == "above" ? "高于" : "低于", targetPrice: f.targetPrice,
                enabled: f.enabled, armed: f.armed, triggerCount: f.seq, condition: f.condition, targetChangePct: f.targetChangePct, repeatMode: f.repeatMode)
            let r = PriceAlertEngine.evaluate(alert: alert, price: f.price, freshAndTrusted: f.trusted, changePct: f.changePct)
            XCTAssertEqual(r.triggered, f.expected.trigger, f.id); XCTAssertEqual(r.alert.enabled, f.expected.enabled, f.id)
            XCTAssertEqual(r.alert.armed, f.expected.armed, f.id); XCTAssertEqual(r.alert.triggerCount, f.expected.seq, f.id)
            print("ALERT_FIXTURE \(f.id) \(r.triggered ? 1 : 0) \(r.alert.enabled ? 1 : 0) \(r.alert.armed ? 1 : 0) \(r.alert.triggerCount)")
        }
    }
    func testLegacyDecodeAndNonfinitePause() throws {
        let raw = """
        {"id":"10000000-0000-0000-0000-000000000001","code":"510300","name":"fixture","direction":"高于","targetPrice":100}
        """
        let legacy = try JSONDecoder().decode(PriceAlert.self, from: Data(raw.utf8))
        XCTAssertEqual(legacy.condition, "price"); XCTAssertEqual(legacy.repeatMode, "repeat")
        for price in [Double.nan, .infinity, -.infinity] { XCTAssertFalse(PriceAlertEngine.evaluate(alert: legacy, price: price, freshAndTrusted: true).triggered) }
        var state = AccountStatePackage(accounts: [], safety: [:]); state.priceAlerts = [PriceAlert(code: "510300", name: "fixture", direction: "低于", targetPrice: 0, condition: "change", targetChangePct: -2, repeatMode: "once")]
        try state.validate()
        state.priceAlerts[0].targetChangePct = nil
        XCTAssertThrowsError(try state.validate())
    }
    @MainActor
    func testOnceCompletionSurvivesRestartAndOldBackupRestore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("alert-rule-\(UUID().uuidString)")
        let suite = "test.alert-rule.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let url = directory.appendingPathComponent("state.json")
        let vm = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
        let alert = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 100, enabled: false, armed: false, triggerCount: 1, repeatMode: "once")
        XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [alert] })
        let restarted = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
        XCTAssertFalse(PriceAlertEngine.evaluate(alert: restarted.priceAlerts[0], price: 101, freshAndTrusted: true).triggered)
        var old = restarted.makeBackup(theme: "")
        old.ledger?.priceAlerts[0].enabled = true; old.ledger?.priceAlerts[0].armed = true
        old.ledger?.priceAlerts[0].triggerCount = 0
        let plan = try restarted.previewRestore(old, mode: "replace")
        XCTAssertTrue(restarted.confirmRestore(plan))
        XCTAssertEqual(restarted.priceAlerts[0].repeatMode, "once")
        XCTAssertFalse(restarted.priceAlerts[0].enabled); XCTAssertFalse(restarted.priceAlerts[0].armed)
        XCTAssertEqual(restarted.priceAlerts[0].triggerCount, 1)
        var conflicting = restarted.makeBackup(theme: "")
        conflicting.ledger?.priceAlerts[0].repeatMode = "repeat"
        XCTAssertThrowsError(try restarted.previewRestore(conflicting, mode: "replace"), "同ID规则内容冲突不得静默重设")
    }
}

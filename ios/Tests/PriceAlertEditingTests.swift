import XCTest
@testable import GuPiao

@MainActor
final class PriceAlertEditingTests: XCTestCase {
    func testEditingPreservesExpiryAndRejectsVersionOverflowWithoutWriting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("edit-expiry-\(UUID())")
        let suite = "test.edit-expiry.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let vm = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults, allowsNetwork: false)
        let expiry = Date().addingTimeInterval(-100)
        let old = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 10, expiresAt: expiry)
        XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [old] })
        var draft = old; draft.targetPrice = 12; draft.expiresAt = nil
        XCTAssertTrue(vm.editPriceAlert(old, replacement: draft))
        XCTAssertEqual(vm.priceAlerts[0].expiresAt, expiry)
        vm.evaluatePriceAlerts()
        XCTAssertFalse(vm.priceAlerts[0].enabled, "Editing cannot remove the expired boundary")
        var extreme = old; extreme.ruleVersion = Int.max
        XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [extreme] })
        let revision = vm.ledger?.state.revision
        XCTAssertFalse(vm.editPriceAlert(extreme, replacement: draft))
        XCTAssertEqual(vm.ledger?.state.revision, revision)
    }
    func testEditCancelRestartAndVersionConflictRestore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("edit-\(UUID())")
        let suite = "test.edit.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let url = directory.appendingPathComponent("state.json")
        let vm = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
        let old = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 10,
                             enabled: false, armed: false, triggerCount: 1, repeatMode: "once")
        XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [old] })
        let revision = try XCTUnwrap(vm.ledger).state.revision
        let backup = vm.makeBackup(theme: AppTheme.light.rawValue)
        var draft = old; draft.targetPrice = 12; draft.repeatMode = "repeat"
        // A cancelled draft is only a value; neither opening nor discarding it writes.
        XCTAssertEqual(vm.priceAlerts[0].targetPrice, 10)
        XCTAssertEqual(vm.ledger?.state.revision, revision)
        var invalid = draft; invalid.targetPrice = -1
        XCTAssertFalse(vm.editPriceAlert(old, replacement: invalid))
        XCTAssertEqual(vm.ledger?.state.revision, revision)
        XCTAssertTrue(vm.editPriceAlert(old, replacement: draft))
        XCTAssertEqual(vm.ledger?.state.revision, revision + 1)
        let edited = vm.priceAlerts[0]
        XCTAssertEqual(edited.id, old.id); XCTAssertEqual(edited.ruleVersion, 2)
        XCTAssertEqual(edited.targetPrice, 12); XCTAssertEqual(edited.triggerCount, 1)
        XCTAssertEqual(edited.repeatMode, "once"); XCTAssertFalse(edited.enabled); XCTAssertFalse(edited.armed)
        XCTAssertFalse(vm.editPriceAlert(old, replacement: draft))
        XCTAssertThrowsError(try vm.previewRestore(backup, mode: "replace"))
        let restarted = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
        XCTAssertEqual(restarted.priceAlerts[0].ruleVersion, 2)
        XCTAssertFalse(restarted.priceAlerts[0].enabled)
        XCTAssertTrue(try XCTUnwrap(restarted.ledger).state.audit.contains { $0.contains("提醒编辑") })
    }

    func testEditedRepeatRuleRequiresValidOppositeQuoteBeforeTrigger() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("edit-repeat-\(UUID())")
        let suite = "test.edit-repeat.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let vm = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults, allowsNetwork: false)
        let old = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 10)
        XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [old] })
        var draft = old; draft.targetPrice = 12
        XCTAssertTrue(vm.editPriceAlert(old, replacement: draft))
        let edited = vm.priceAlerts[0]
        XCTAssertFalse(edited.armed)
        let stale = PriceAlertEngine.evaluate(alert: edited, price: 11, freshAndTrusted: false)
        XCTAssertFalse(stale.alert.armed); XCTAssertFalse(stale.triggered)
        let matching = PriceAlertEngine.evaluate(alert: edited, price: 13, freshAndTrusted: true)
        XCTAssertFalse(matching.triggered)
        let opposite = PriceAlertEngine.evaluate(alert: edited, price: 11, freshAndTrusted: true)
        XCTAssertTrue(opposite.alert.armed)
        XCTAssertTrue(PriceAlertEngine.evaluate(alert: opposite.alert, price: 13, freshAndTrusted: true).triggered)
    }
}

import XCTest
@testable import GuPiao

@MainActor
final class AlertRestoreConsumerTests: XCTestCase {
    func testRuleToggleAndRestartNeverRearmUntilValidOppositeQuote() throws {
        let now = Date(timeIntervalSince1970: 1798682400)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("alert-toggle-\(UUID())")
        let suite = "test.alert-toggle.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { try? FileManager.default.removeItem(at: directory); defaults.removePersistentDomain(forName: suite) }
        let url = directory.appendingPathComponent("state.json")
        let vm = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
        let alert = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 100, repeatMode: "repeat")
        let completed = PriceAlert(code: "600000", name: "completed", direction: "高于", targetPrice: 100,
                                   enabled: false, armed: false, triggerCount: 1, repeatMode: "once")
        XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [alert, completed] })
        func quote(_ price: Double, trusted: Bool = true) -> Quote {
            var q = Quote(code: alert.code, name: alert.name, price: price, changePct: price - 100,
                          prevClose: 100, volume: 1000, quoteTime: now, fetchedAt: now, source: "fixture", crossNote: "fixture")
            q.open = price; q.high = price; q.low = price; q.trusted = trusted
            return q
        }
        vm.quotes[alert.stockId] = quote(101)
        vm.evaluatePriceAlerts(now: now)
        XCTAssertEqual(vm.priceAlerts[0].triggerCount, 1)
        XCTAssertFalse(vm.priceAlerts[0].armed)
        XCTAssertTrue(vm.setPriceAlertEnabled(alert.id, enabled: false))
        XCTAssertTrue(vm.setPriceAlertEnabled(alert.id, enabled: true))
        XCTAssertFalse(vm.priceAlerts[0].armed, "Enabling checks must preserve the triggered latch")
        vm.evaluatePriceAlerts(now: now)
        XCTAssertEqual(vm.reminders.count, 1)
        XCTAssertEqual(vm.priceAlerts[0].triggerCount, 1)
        let bytes = try Data(contentsOf: url)
        XCTAssertFalse(vm.setPriceAlertEnabled(completed.id, enabled: true))
        XCTAssertEqual(try Data(contentsOf: url), bytes, "Completed once rule rejection must not write")
        let restarted = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
        restarted.quotes[alert.stockId] = quote(101)
        restarted.evaluatePriceAlerts(now: now)
        XCTAssertEqual(restarted.reminders.count, 1)
        restarted.quotes[alert.stockId] = quote(99, trusted: false)
        restarted.evaluatePriceAlerts(now: now)
        XCTAssertFalse(restarted.priceAlerts[0].armed, "Invalid opposite-side quote cannot rearm")
        restarted.quotes[alert.stockId] = quote(99)
        restarted.evaluatePriceAlerts(now: now)
        XCTAssertTrue(restarted.priceAlerts[0].armed)
        restarted.quotes[alert.stockId] = quote(101)
        restarted.evaluatePriceAlerts(now: now)
        XCTAssertEqual(restarted.priceAlerts[0].triggerCount, 2)
        XCTAssertEqual(restarted.reminders.count, 2)
    }

    func testRebuiltRestoreModeUsesCurrentRevisionAndRejectsPriorPlan() throws {
        let vm = isolatedViewModel()
        var backup = vm.makeBackup(theme: "")
        let incoming = PaperAccount(name: "isolated mode change", cash: 0, principal: 100000)
        backup.accounts = [incoming]
        backup.ledger?.accounts = [incoming]
        backup.ledger?.safety = [incoming.id: AccountSafetyState(baselineAt: Date())]
        let merge = try vm.previewRestore(backup, mode: "merge")
        XCTAssertTrue(vm.commitLedger { $0.audit.append("concurrent revision") })
        let replace = try vm.previewRestore(backup, mode: "replace")
        XCTAssertEqual(replace.baseRevision, vm.ledger?.state.revision)
        XCTAssertNotEqual(merge.requestID, replace.requestID)
        XCTAssertFalse(vm.confirmRestore(merge))
        XCTAssertTrue(vm.confirmRestore(replace))
        XCTAssertEqual(vm.accounts.map(\.id), [incoming.id])
        XCTAssertTrue(vm.confirmRestore(replace))
    }
    func testConsumerRechecksCurrentTimeAndNeverRearmsFromInvalidQuotes() throws {
        let now = Date(timeIntervalSince1970: 1798682400)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("alert-invalid-\(UUID())")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.alert-invalid.\(UUID())"))
        let vm = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults, allowsNetwork: false)
        let alert = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 100,
                               armed: false, triggerCount: 1, repeatMode: "repeat")
        XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [alert] })
        var quote = Quote(code: "510300", name: "fixture", price: 90, changePct: -10,
                          prevClose: 100, volume: 1000, quoteTime: now, fetchedAt: now, source: "fixture", crossNote: "fixture")
        quote.open = 90; quote.high = 90; quote.low = 90
        vm.quotes[alert.stockId] = quote
        vm.evaluatePriceAlerts(now: now.addingTimeInterval(901))
        XCTAssertFalse(vm.priceAlerts[0].armed, "Consumer must recheck freshness against evaluation now")
        quote.trusted = false; vm.quotes[alert.stockId] = quote
        vm.evaluatePriceAlerts(now: now)
        XCTAssertFalse(vm.priceAlerts[0].armed)
        quote.trusted = true; quote.quoteTime = nil; vm.quotes[alert.stockId] = quote
        vm.evaluatePriceAlerts(now: now)
        XCTAssertFalse(vm.priceAlerts[0].armed)
        XCTAssertEqual(vm.priceAlerts[0].triggerCount, 1)
        XCTAssertTrue(vm.reminders.isEmpty)
    }
    func testLegacyRestoreMergeReplaceAndRestartNeverRepeatCompletedNotification() throws {
        let now = Date(timeIntervalSince1970: 1798682400)
        for mode in ["merge", "replace"] {
            for repeatMode in ["once", "repeat"] {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("alert-consumer-\(UUID())")
                let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.alert-consumer.\(UUID())"))
                let url = directory.appendingPathComponent("state.json")
                let vm = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
                let alert = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 100, repeatMode: repeatMode)
                XCTAssertTrue(vm.commitLedger { $0.priceAlerts = [alert] })
                func quote(_ price: Double, time: Date) -> Quote {
                    var q = Quote(code: "510300", name: "fixture", price: price, changePct: (price / 100 - 1) * 100,
                          prevClose: 100, volume: 1000, quoteTime: time, fetchedAt: time, source: "fixture", crossNote: "fixture")
                    q.open = price; q.high = price; q.low = price
                    return q
                }
                vm.quotes[alert.stockId] = quote(101, time: now)
                vm.evaluatePriceAlerts(now: now)
                XCTAssertEqual(vm.priceAlerts[0].triggerCount, 1)
                XCTAssertEqual(vm.reminders.count, 1)
                let keys = try XCTUnwrap(vm.ledger?.state.reminderDedupKeys)
                var backup = vm.makeBackup(theme: "")
                backup.version = 1; backup.ledger = nil
                // Backups require a nonempty account list, and merge rejects current IDs.
                // Use a valid disjoint temporary account while retaining both guards.
                if mode == "merge" {
                    XCTAssertThrowsError(try vm.previewRestore(backup, mode: mode)) { error in
                        guard case StateError.revisionConflict = error else {
                            return XCTFail("Expected account overlap conflict, got \(error)")
                        }
                    }
                    backup.accounts = [PaperAccount(name: "isolated incoming", cash: 0, principal: 100000)]
                }
                let bytes = try JSONEncoder().encode(alert)
                var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                for key in ["condition", "repeatMode", "triggerCount", "missingCondition", "missingRepeatMode"] { fields.removeValue(forKey: key) }
                let legacy = try JSONDecoder().decode(PriceAlert.self, from: JSONSerialization.data(withJSONObject: fields))
                backup.priceAlerts = [legacy]
                XCTAssertNil(AppViewModel.backupProblem(backup), "Fixture must pass backup validation before exercising restore")
                let revision = vm.ledger?.state.revision
                let beforePreview = try Data(contentsOf: url)
                _ = try vm.previewRestore(backup, mode: mode) // cancel is zero writes
                XCTAssertEqual(vm.ledger?.state.revision, revision)
                XCTAssertEqual(try Data(contentsOf: url), beforePreview)
                let stale = try vm.previewRestore(backup, mode: mode)
                XCTAssertTrue(vm.commitLedger { $0.theme = "changed" })
                let afterChange = try Data(contentsOf: url)
                XCTAssertFalse(vm.confirmRestore(stale))
                XCTAssertEqual(try Data(contentsOf: url), afterChange, "CAS rejection must not write")
                let plan = try vm.previewRestore(backup, mode: mode)
                XCTAssertTrue(vm.confirmRestore(plan))
                let afterRestore = try Data(contentsOf: url)
                XCTAssertTrue(vm.confirmRestore(plan))
                XCTAssertEqual(try Data(contentsOf: url), afterRestore, "Same request retry must not write")
                XCTAssertEqual(vm.priceAlerts[0].repeatMode, repeatMode)
                XCTAssertEqual(vm.priceAlerts[0].triggerCount, 1)
                XCTAssertFalse(vm.priceAlerts[0].enabled); XCTAssertFalse(vm.priceAlerts[0].armed)
                let restarted = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
                restarted.quotes[alert.stockId] = quote(101, time: now)
                restarted.evaluatePriceAlerts(now: now)
                XCTAssertEqual(restarted.reminders.count, 1)
                XCTAssertTrue(keys.isSubset(of: try XCTUnwrap(restarted.ledger?.state.reminderDedupKeys)))
                var conflict = restarted.makeBackup(theme: "")
                // Reach the alert rule guard, rather than the account overlap guard.
                if mode == "merge" {
                    let incoming = PaperAccount(name: "isolated changed-rule backup", cash: 0, principal: 100000)
                    conflict.accounts = [incoming]
                    conflict.ledger?.accounts = [incoming]
                    conflict.ledger?.safety = [incoming.id: AccountSafetyState(baselineAt: now)]
                }
                conflict.ledger?.priceAlerts[0].targetPrice = 90
                XCTAssertNil(AppViewModel.backupProblem(conflict), "Changed rule fixture must reach the rule conflict guard")
                XCTAssertThrowsError(try restarted.previewRestore(conflict, mode: mode)) { error in
                    guard case StateError.revisionConflict = error else {
                        return XCTFail("Expected changed rule conflict, got \(error)")
                    }
                }
            }
        }
    }
}

import XCTest
@testable import GuPiao

@MainActor
final class AlertRestoreConsumerTests: XCTestCase {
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
                let bytes = try JSONEncoder().encode(alert)
                var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                for key in ["condition", "repeatMode", "triggerCount", "missingCondition", "missingRepeatMode"] { fields.removeValue(forKey: key) }
                let legacy = try JSONDecoder().decode(PriceAlert.self, from: JSONSerialization.data(withJSONObject: fields))
                backup.priceAlerts = [legacy]
                let revision = vm.ledger?.state.revision
                _ = try vm.previewRestore(backup, mode: mode) // cancel is zero writes
                XCTAssertEqual(vm.ledger?.state.revision, revision)
                let stale = try vm.previewRestore(backup, mode: mode)
                XCTAssertTrue(vm.commitLedger { $0.theme = "changed" })
                XCTAssertFalse(vm.confirmRestore(stale))
                let plan = try vm.previewRestore(backup, mode: mode)
                XCTAssertTrue(vm.confirmRestore(plan)); XCTAssertTrue(vm.confirmRestore(plan))
                XCTAssertEqual(vm.priceAlerts[0].repeatMode, repeatMode)
                XCTAssertEqual(vm.priceAlerts[0].triggerCount, 1)
                XCTAssertFalse(vm.priceAlerts[0].enabled); XCTAssertFalse(vm.priceAlerts[0].armed)
                let restarted = AppViewModel(stateURL: url, defaults: defaults, allowsNetwork: false)
                restarted.quotes[alert.stockId] = quote(101, time: now)
                restarted.evaluatePriceAlerts(now: now)
                XCTAssertEqual(restarted.reminders.count, 1)
                XCTAssertTrue(keys.isSubset(of: try XCTUnwrap(restarted.ledger?.state.reminderDedupKeys)))
                var conflict = restarted.makeBackup(theme: "")
                conflict.ledger?.priceAlerts[0].targetPrice = 90
                XCTAssertThrowsError(try restarted.previewRestore(conflict, mode: mode))
            }
        }
    }
}

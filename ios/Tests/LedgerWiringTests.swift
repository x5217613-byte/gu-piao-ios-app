import XCTest
@testable import GuPiao

@MainActor
final class LedgerWiringTests: XCTestCase {
    private func model() throws -> (AppViewModel, URL, UserDefaults) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.ledger.\(UUID().uuidString)"))
        return (AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults), directory, defaults)
    }

    func testMigrationConfirmationMixedMarketAndRestart() throws {
        let (vm, directory, defaults) = try model()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = try XCTUnwrap(vm.accounts.first?.id)
        XCTAssertFalse(try XCTUnwrap(vm.accountSafety[id]).canTrade)
        XCTAssertTrue(vm.confirmAccount(id, market: .a))
        XCTAssertTrue(try XCTUnwrap(vm.accountSafety[id]).canTrade)
        XCTAssertTrue(vm.commitLedger { state in
            state.safety[id]?.migration = .pendingReview
            state.accounts[0].positions = [Position(code: "510300", name: "A", shares: 100, cost: 1),
                Position(code: "00700", name: "H", shares: 100, cost: 1, market: .hk)]
        })
        XCTAssertFalse(vm.confirmAccount(id, market: .a))
        let restarted = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults)
        XCTAssertEqual(restarted.accounts[0].id, id)
        XCTAssertEqual(restarted.accounts[0].positions.count, 2)
        XCTAssertFalse(try XCTUnwrap(restarted.accountSafety[id]).canTrade)
    }

    func testAdjustmentPreviewCashChoiceCASAndNoFakeTrades() throws {
        let (vm, directory, _) = try model()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = try XCTUnwrap(vm.accounts.first?.id)
        XCTAssertTrue(vm.confirmAccount(id, market: .a))
        let row = HoldingAdjustmentRow(position: Position(code: "510300", name: "fixture", shares: 100, cost: 10))
        XCTAssertThrowsError(try vm.previewAdjustment(accountID: id, rows: [row], cashChoice: "", newCash: nil))
        let before = vm.accounts[0]
        let plan = try vm.previewAdjustment(accountID: id, rows: [row], cashChoice: "keep", newCash: nil)
        XCTAssertEqual(vm.accounts[0].positions.count, before.positions.count, "取消/预览不写")
        XCTAssertTrue(vm.confirmRestore(plan))
        XCTAssertEqual(vm.accounts[0].cash, before.cash)
        XCTAssertEqual(vm.accounts[0].principal, before.principal)
        XCTAssertTrue(vm.accounts[0].trades.isEmpty)
        XCTAssertEqual(vm.accounts[0].positions[0].shares, 100)
        XCTAssertTrue(vm.confirmRestore(plan), "重复请求幂等")
        XCTAssertEqual(vm.accounts[0].positions[0].shares, 100)
        let stale = try vm.previewAdjustment(accountID: id, rows: [row], cashChoice: "set", newCash: 50000)
        XCTAssertTrue(vm.commitLedger { $0.audit.append("new revision") })
        XCTAssertFalse(vm.confirmRestore(stale))
        XCTAssertEqual(vm.accounts[0].cash, before.cash)
    }

    func testV1AndV2RestorePreservePauseAndCancel() throws {
        let (vm, directory, _) = try model()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = try XCTUnwrap(vm.accounts.first?.id)
        XCTAssertTrue(vm.commitLedger { state in
            state.safety[id]?.pauseReason = "行情冲突"
            state.safety[id]?.pausedAt = Date(timeIntervalSince1970: 100)
        })
        let v2 = vm.makeBackup(theme: "")
        XCTAssertEqual(v2.version, 2)
        XCTAssertNil(AppViewModel.backupProblem(v2))
        let plan = try vm.previewRestore(v2, mode: "replace")
        XCTAssertEqual(vm.accountSafety[id]?.pauseReason, "行情冲突")
        XCTAssertTrue(vm.confirmRestore(plan))
        XCTAssertEqual(vm.accountSafety[id]?.pauseReason, "行情冲突")
        var v1 = v2; v1.version = 1; v1.ledger = nil
        XCTAssertTrue(vm.applyBackup(v1))
        XCTAssertEqual(vm.accountSafety[id]?.migration, .pendingReview)
        XCTAssertEqual(vm.accountSafety[id]?.pauseReason, "行情冲突")
        XCTAssertEqual(vm.accountSafety[id]?.pausedAt, Date(timeIntervalSince1970: 100))
        XCTAssertTrue(vm.accounts[0].trades.isEmpty)
        var bad = v2; bad.version = 99
        XCTAssertNotNil(AppViewModel.backupProblem(bad))
    }

    func testCorruptLegacyDoesNotCreateFreshAccount() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.corrupt.\(UUID().uuidString)"))
        let raw = Data("not valid JSON".utf8)
        defaults.set(raw, forKey: "accounts")
        let vm = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults)
        XCTAssertNotNil(vm.ledgerError)
        XCTAssertTrue(vm.accounts.isEmpty)
        XCTAssertEqual(defaults.data(forKey: "accounts"), raw)
        XCTAssertFalse(vm.commitLedger { $0.audit.append("must not write") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("state.json").path))
    }
}

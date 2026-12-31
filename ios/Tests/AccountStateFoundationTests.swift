import XCTest
@testable import GuPiao

final class AccountStateFoundationTests: XCTestCase {
    func testLegacyPreviewPreservesLedgerAndBlocksTrading() throws {
        let account = PaperAccount(name: "isolated", cash: 40000, principal: 100000,
            positions: [Position(code: "510300", name: "fixture", shares: 1000, cost: 60)])
        let state = AccountStatePackage.legacyPreview(accounts: [account], now: Date(timeIntervalSince1970: 1))
        XCTAssertEqual(state.accounts[0].id, account.id)
        XCTAssertEqual(state.accounts[0].cash, 40000)
        XCTAssertEqual(state.accounts[0].principal, 100000)
        XCTAssertEqual(state.accounts[0].positions[0].cost, 60)
        XCTAssertNil(state.safety[account.id]?.currency)
        XCTAssertFalse(try XCTUnwrap(state.safety[account.id]).canTrade)
        let restored = try JSONDecoder().decode(AccountStatePackage.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.accounts[0].id, account.id)
        XCTAssertFalse(try XCTUnwrap(restored.safety[account.id]).canTrade)
    }

    func testAtomicCommitRestartDedupCancelAndStaleRevision() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("state.json")
        let store = AtomicAccountStateFile(url: url)
        let account = PaperAccount(name: "isolated", cash: 100000, principal: 100000)
        var state = AccountStatePackage.legacyPreview(accounts: [account], now: Date())
        state.safety[account.id]?.pauseReason = "known data anomaly"
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "预览/取消不写入")
        let first = try await store.commit(state, expectedRevision: 0, requestID: "R")
        let before = try Data(contentsOf: url)
        let restarted = AtomicAccountStateFile(url: url)
        var changed = first; changed.accounts[0].cash -= 100
        let replay = try await restarted.commit(changed, expectedRevision: 0, requestID: "R")
        XCTAssertEqual(replay.revision, 1)
        XCTAssertEqual(replay.accounts[0].cash, 100000)
        XCTAssertEqual(try Data(contentsOf: url), before)
        do {
            _ = try await restarted.commit(changed, expectedRevision: 0, requestID: "other")
            XCTFail("过期计划必须拒绝")
        } catch StateError.revisionConflict { }
        XCTAssertEqual(try Data(contentsOf: url), before)
        var unsafe = first; unsafe.safety[account.id]?.pauseReason = nil
        do {
            _ = try await restarted.commit(unsafe, expectedRevision: 1, requestID: "clear")
            XCTFail("不能静默清暂停")
        } catch StateError.unsafeBoundaryChange { }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testWriteFailureLeavesNoState() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = directory.appendingPathComponent("missing-parent/state.json")
        let store = AtomicAccountStateFile(url: url)
        let state = AccountStatePackage.legacyPreview(accounts: [], now: Date())
        do {
            _ = try await store.commit(state, expectedRevision: 0, requestID: "R")
            XCTFail("缺失目录写入应失败")
        } catch { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}

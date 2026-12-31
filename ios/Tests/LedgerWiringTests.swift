import XCTest
@testable import GuPiao

@MainActor
final class LedgerWiringTests: XCTestCase {
    func testFailedMigrationShowsOriginalAccountsReadOnly() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.readonly.\(UUID().uuidString)"))
        let account = PaperAccount(name: "original", cash: 12345, principal: 50000)
        defaults.set(try JSONEncoder().encode([account]), forKey: "accounts")
        defaults.set(Data("invalid".utf8), forKey: "holdings")
        let vm = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults)
        XCTAssertEqual(vm.accounts.first?.id, account.id)
        XCTAssertEqual(vm.accounts.first?.cash, 12345)
        XCTAssertNil(vm.ledger)
        XCTAssertNotNil(vm.ledgerError)
        XCTAssertFalse(vm.commitLedger { $0.accounts = [] })
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("legacy-original.json").path))
    }

    func testInvalidTradeQuantityAndRecentBuyCannotAuthorizeSell() throws {
        let (vm, directory, _) = try model()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = try XCTUnwrap(vm.accounts.first?.id)
        XCTAssertTrue(vm.confirmAccount(id, market: .a))
        let stock = StockRef.infer(code: "510300")
        let now = Date()
        var quote = Quote(code: stock.code, name: "fixture", price: 10, changePct: 0,
                          prevClose: 10, volume: 100000, quoteTime: now, fetchedAt: now, source: "fixture")
        quote.open = 10; quote.high = 10; quote.low = 10
        vm.quotes[stock.id] = quote
        XCTAssertTrue(vm.trade(accountId: id, stock: stock, lots: 0, buy: true).contains("无效"))
        XCTAssertTrue(vm.trade(accountId: id, stock: stock, lots: Int.max, buy: true).contains("超出范围"))
        func buy(_ date: Date) -> TradeRecord {
            var trade = TradeRecord(accountId: id, code: stock.code, name: "fixture", side: "买入（模拟）", shares: 100,
                price: 10, amount: 1000, fee: 5, cashAfter: 98000, reason: "fixture", quoteTimeText: "fixture")
            trade.createdAt = date
            return trade
        }
        XCTAssertTrue(vm.commitLedger { state in
            state.accounts[0].positions = [Position(code: stock.code, name: "fixture", shares: 200, cost: 10)]
            state.accounts[0].trades = [buy(now.addingTimeInterval(-172800)), buy(now)]
        })
        let before = vm.accounts[0].cash
        XCTAssertTrue(vm.trade(accountId: id, stock: stock, lots: 1, buy: false, now: now).contains("T+1"))
        XCTAssertEqual(vm.accounts[0].cash, before)
        XCTAssertEqual(vm.accounts[0].positions[0].shares, 200)
    }

    func testConfirmationNeverClearsPauseAndDuplicatePositionsRejected() throws {
        let (vm, directory, _) = try model()
        defer { try? FileManager.default.removeItem(at: directory) }
        let id = try XCTUnwrap(vm.accounts.first?.id)
        XCTAssertTrue(vm.commitLedger { $0.safety[id]?.pauseReason = "旧账待核对" })
        XCTAssertTrue(vm.confirmAccount(id, market: .a))
        XCTAssertEqual(vm.accountSafety[id]?.pauseReason, "旧账待核对")
        XCTAssertFalse(try XCTUnwrap(vm.accountSafety[id]).canTrade)
        let position = Position(code: "510300", name: "fixture", shares: 100, cost: 10)
        XCTAssertFalse(vm.commitLedger { $0.accounts[0].positions = [position, position] })
        XCTAssertTrue(vm.accounts[0].positions.isEmpty)
    }

    func testRestoreCannotRearmOldAlertOrEraseDedup() throws {
        let (vm, directory, _) = try model()
        defer { try? FileManager.default.removeItem(at: directory) }
        var alert = PriceAlert(code: "510300", name: "fixture", direction: "高于", targetPrice: 100)
        alert.armed = false; alert.triggerCount = 2
        XCTAssertTrue(vm.commitLedger { state in
            state.priceAlerts = [alert]
            state.reminderDedupKeys.insert("known-trigger")
        })
        var backup = vm.makeBackup(theme: "")
        backup.ledger?.priceAlerts[0].armed = true
        backup.ledger?.priceAlerts[0].triggerCount = 0
        let plan = try vm.previewRestore(backup, mode: "replace")
        XCTAssertTrue(vm.confirmRestore(plan))
        XCTAssertFalse(vm.priceAlerts[0].armed)
        XCTAssertEqual(vm.priceAlerts[0].triggerCount, 2)
        XCTAssertTrue(vm.ledger?.state.reminderDedupKeys.contains("known-trigger") == true)
    }

    func testSharedAdjustmentFixtures() throws {
        struct Fixture: Decodable {
            var id: String; var accountID: UUID; var code: String; var market: String; var currency: String
            var cash: Double; var principal: Double; var oldShares: Int; var oldCost: Double
            var shares: Int; var cost: Double; var action: String; var cashChoice: String
            var newCash: Double?; var expectedCash: Double; var expectedShares: Int; var expectedCost: Double; var pause: String
        }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("account-adjustment-fixtures.json")
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        XCTAssertEqual(fixtures.count, 3)
        for f in fixtures {
            let (vm, directory, _) = try model()
            defer { try? FileManager.default.removeItem(at: directory) }
            let market: StockMarket = f.market == "CN" ? .a : .hk
            XCTAssertTrue(vm.commitLedger { state in
                state.accounts = [PaperAccount(id: f.accountID, name: "fixture", cash: f.cash, principal: f.principal,
                    positions: [Position(code:f.code,name:"fixture",shares:f.oldShares,cost:f.oldCost,market:market)])]
                state.safety = [f.accountID: AccountSafetyState(market:market,currency:f.currency,
                    migration:.confirmed,pauseReason:f.pause,baselineAt:Date())]
            })
            let row = HoldingAdjustmentRow(position: Position(code:f.code,name:"fixture",shares:f.shares,cost:f.cost,market:market),action:f.action)
            let plan = try vm.previewAdjustment(accountID:f.accountID,rows:[row],cashChoice:f.cashChoice,newCash:f.newCash)
            let next = try JSONDecoder().decode(AccountStatePackage.self,from:plan.bytes)
            XCTAssertEqual(next.accounts[0].cash,f.expectedCash,f.id)
            XCTAssertEqual(next.accounts[0].principal,f.principal,f.id)
            XCTAssertEqual(next.accounts[0].positions[0].shares,f.expectedShares,f.id)
            XCTAssertEqual(next.accounts[0].positions[0].cost,f.expectedCost,f.id)
            XCTAssertEqual(next.safety[f.accountID]?.pauseReason,f.pause,f.id)
            XCTAssertTrue(next.accounts[0].trades.isEmpty,f.id)
            print("ADJUSTMENT_FIXTURE \(f.id) cash=\(next.accounts[0].cash) shares=\(next.accounts[0].positions[0].shares) cost=\(next.accounts[0].positions[0].cost)")
        }
    }

    func testDiskFailureRollsBackAndTwoOwnersRejectStaleRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.failure.\(UUID().uuidString)"))
        let url = directory.appendingPathComponent("state.json")
        var fail = false
        let account = PaperAccount(name: "fixture", cash: 100000, principal: 100000)
        let first = try LedgerSession(url: url, defaults: defaults, initialAccounts: [account], writer: { data, url in
            if fail { throw StateError.invalid }
            try data.write(to: url, options: .atomic)
        })
        let second = try LedgerSession(url: url, defaults: defaults, initialAccounts: [])
        let before = try Data(contentsOf: url)
        fail = true
        XCTAssertThrowsError(try first.commit(expected: 0, requestID: "R") { $0.accounts[0].cash -= 100 })
        XCTAssertEqual(first.state.accounts[0].cash, 100000)
        XCTAssertEqual(try Data(contentsOf: url), before)
        fail = false
        try first.commit(expected: 0, requestID: "R") { $0.accounts[0].cash -= 100 }
        let committed = try Data(contentsOf: url)
        XCTAssertThrowsError(try second.commit(expected: 0, requestID: "S") { $0.accounts[0].cash -= 100 })
        XCTAssertEqual(try Data(contentsOf: url), committed)
        try second.commit(expected: 0, requestID: "R") { $0.accounts[0].cash -= 100 }
        XCTAssertEqual(second.state.accounts[0].cash, 99900)
        XCTAssertEqual(try Data(contentsOf: url), committed)
    }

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

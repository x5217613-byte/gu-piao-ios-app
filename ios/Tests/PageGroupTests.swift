import XCTest
@testable import GuPiao

@MainActor
final class PageGroupTests: XCTestCase {
    func testTypedDestinationsKeepNineNewsAndFiveTabs() {
        XCTAssertEqual(NewsPage.allCases.count, 9)
        XCTAssertEqual(Set(NewsPage.allCases.map(\.title)).count, 9)
        XCTAssertEqual(PrimaryTab.allCases.map(\.title), ["首页", "自选", "回测", "模拟", "更多"])
        XCTAssertEqual(StockDetailSection.allCases.map(\.title), ["概览", "公告", "研究"])
    }
    func testWeeklyLedgerUsesHalfOpenIntervalAndOriginalFees() throws {
        let start = Date(timeIntervalSince1970: 1000000), end = start.addingTimeInterval(7 * 86400)
        let id = UUID()
        func trade(_ date: Date, fee: Double) -> TradeRecord {
            var result = TradeRecord(accountId: id, code: "510300", name: "fixture", side: "买入（模拟）", shares: 100,
                price: 10, amount: 1000, fee: fee, cashAfter: 90000, reason: "fixture", quoteTimeText: "source time")
            result.createdAt = date; return result
        }
        let account = PaperAccount(id: id, name: "fixture", cash: 40000, principal: 100000,
            trades: [trade(start, fee: 5), trade(end.addingTimeInterval(-1), fee: 6), trade(end, fee: 100)])
        let selected = WeeklyLedger.trades(account, from: start, to: end)
        XCTAssertEqual(selected.count, 2)
        XCTAssertEqual(WeeklyLedger.fees(selected), 11)
        XCTAssertEqual(account.trades.count, 3)
        XCTAssertNil(WeeklyLedger.fees([trade(start, fee: -.infinity)]))
    }
    func testManualWatchReviewRejectsWholeInvalidSelectionAndDoesNotMutate() throws {
        let original = ImportCandidate(code: "510300", name: "fixture", reviewed: true)
        XCTAssertEqual(try WatchlistConfirmation.additions([original], existing: []).count, 1)
        XCTAssertTrue(try WatchlistConfirmation.additions([original], existing: [original.id]).isEmpty)
        XCTAssertThrowsError(try WatchlistConfirmation.additions([original, original], existing: []))
        XCTAssertThrowsError(try WatchlistConfirmation.additions([ImportCandidate(code: "600000", name: "not-reviewed")], existing: []), "识别成功或已勾选不等于人工核对")
        XCTAssertThrowsError(try WatchlistConfirmation.additions([ImportCandidate(code: "", name: "name-only")], existing: []))
        let vm = isolatedViewModel()
        let before = vm.watchlist
        _ = try WatchlistConfirmation.additions([original], existing: [])
        XCTAssertEqual(vm.watchlist, before, "预览与核对不写自选")
    }
    func testHealthFactsNeverFillMissingDataWithNeutralScores() {
        XCTAssertNil(HealthFacts.volatilityPct([10, 11]))
        XCTAssertEqual(HealthFacts.volatilityPct(Array(repeating: 10, count: 30)), 0)
        XCTAssertNil(HealthFacts.volatilityPct(Array(repeating: .nan, count: 30)))
    }
    func testIsolatedPageModelDoesNotRefreshNetworkOrTouchOtherAccount() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("page-isolation-\(UUID().uuidString)")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.page.\(UUID().uuidString)"))
        let vm = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults, allowsNetwork: false)
        let before = vm.ledger?.state.revision
        await vm.refresh(); await vm.refreshMood(); await vm.refreshBoards()
        XCTAssertEqual(vm.ledger?.state.revision, before)
        XCTAssertTrue(vm.quotes.isEmpty)
        XCTAssertFalse(vm.allowsNetwork)
    }
}

import XCTest
@testable import GuPiao

final class SharedQuoteGuardTests: XCTestCase {
    @MainActor
    func testManualTradeAndAlertsRecheckAdvancingNow() throws {
        let formatter = ISO8601DateFormatter()
        let time = try XCTUnwrap(formatter.date(from: "2026-12-31T02:00:00Z"))
        let stock = StockRef(code: "510300", name: "fixture")
        let q = Quote(code: stock.code, name: stock.name, price: 100, changePct: 0,
                      open: 100, high: 100, low: 100, prevClose: 100, volume: 1000,
                      quoteTime: time, fetchedAt: time, source: "腾讯+新浪")
        let vm = isolatedViewModel()
        vm.accounts = [PaperAccount(name: "isolated test", cash: 100000, principal: 100000)]
        persistReviewedFixture(vm, market: .a)
        vm.holdings = []; vm.reminders = []; vm.priceAlerts = []; vm.hkLotSizes = [:]
        vm.quotes = [stock.id: q]
        let id = vm.accounts[0].id
        let expired = time.addingTimeInterval(181)
        let denial = vm.trade(accountId: id, stock: stock, lots: 1, buy: true, now: expired)
        XCTAssertTrue(denial.contains("暂停模拟成交"))
        XCTAssertEqual(vm.accounts[0].cash, 100000)
        XCTAssertTrue(vm.accounts[0].trades.isEmpty)
        vm.priceAlerts = [PriceAlert(code: stock.code, name: stock.name, direction: "高于", targetPrice: 99)]
        vm.evaluatePriceAlerts(now: expired)
        XCTAssertEqual(vm.priceAlerts[0].triggerCount, 0)
        XCTAssertTrue(vm.priceAlerts[0].armed)
        XCTAssertTrue(vm.priceAlerts[0].stateNote?.contains("暂停") ?? false)
        XCTAssertTrue(QuoteValidation.canTrigger(q, now: time.addingTimeInterval(180)))
        XCTAssertNil(QuoteValidation.currentPrice(q, now: time.addingTimeInterval(901)))
        var cache = q; cache.fromCache = true
        XCTAssertNil(QuoteValidation.currentPrice(cache, now: time))
        var conflict = q; conflict.currentPriceValid = false; conflict.trusted = false
        XCTAssertNil(QuoteValidation.currentPrice(conflict, now: time))
        XCTAssertFalse(QuoteValidation.canTrigger(conflict, now: time))
    }

    func testTencentOHLCAndMissingFields() throws {
        let stock = StockRef(code: "510300", name: "fixture")
        var fields = Array(repeating: "", count: 35)
        fields[1] = "fixture"; fields[2] = "510300"; fields[3] = "100"
        fields[4] = "99"; fields[5] = "99.5"; fields[6] = "1000"
        fields[30] = "20261231100000"; fields[33] = "101"; fields[34] = "99"
        let text = "v_sh510300=\"" + fields.joined(separator: "~") + "\";"
        let q = try XCTUnwrap(QuoteService.parseTencentQuotes(text, stocks: [stock], now: Date())[stock.id])
        XCTAssertEqual(q.open, 99.5); XCTAssertEqual(q.high, 101); XCTAssertEqual(q.low, 99)
        let incomplete = "v_sh510300=\"" + fields.prefix(33).joined(separator: "~") + "\";"
        let old = try XCTUnwrap(QuoteService.parseTencentQuotes(incomplete, stocks: [stock], now: Date())[stock.id])
        XCTAssertNil(old.high); XCTAssertNil(old.low)
        XCTAssertFalse(QuoteValidation.canTrigger(old))
    }

    private struct Raw: Decodable {
        let code: String
        let price: Double
        let prevClose: Double
        let open: Double?
        let high: Double?
        let low: Double?
        let volume: Double
        let quoteDate: String
        let quoteTime: String
    }
    private struct Fixture: Decodable {
        let id: String
        let now: String
        let tencent: Raw?
        let sina: Raw?
        let display: Bool
        let trigger: Bool
    }
    func testSharedFixtures() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("quote-guard-fixtures.json")
        let fixtures = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        XCTAssertEqual(fixtures.count, 22)
        for f in fixtures {
            let now = try XCTUnwrap(formatter.date(from: f.now))
            func quote(_ r: Raw?, source: String) -> Quote? {
                guard let r else { return nil }
                return Quote(code: r.code, name: "fixture", price: r.price,
                             changePct: (r.price/r.prevClose-1)*100,
                             open: r.open, high: r.high, low: r.low,
                             prevClose: r.prevClose, volume: r.volume,
                             quoteTime: formatter.date(from: "\(r.quoteDate) \(r.quoteTime)"),
                             fetchedAt: now, source: source)
            }
            let q = QuoteValidation.merge(stock: StockRef(code: "510300", name: "fixture"),
                                          tencent: quote(f.tencent, source: "腾讯"),
                                          sina: quote(f.sina, source: "新浪"),
                                          eastmoneyDiagnostic: nil, now: now)
            print("SHARED_FIXTURE \(f.id) display=\(QuoteValidation.canDisplay(q, now: now)) trigger=\(QuoteValidation.canTrigger(q, now: now))")
            XCTAssertEqual(QuoteValidation.canDisplay(q, now: now), f.display, f.id)
            XCTAssertEqual(QuoteValidation.canTrigger(q, now: now), f.trigger, f.id)
            if f.id.contains("conflict") {
                XCTAssertNil(QuoteValidation.currentPrice(q, now: now), f.id)
                XCTAssertEqual(q?.referenceQuotes.count, 2, f.id)
            }
        }
    }
}

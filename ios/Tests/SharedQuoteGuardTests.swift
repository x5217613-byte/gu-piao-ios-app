import XCTest
@testable import GuPiao

final class SharedQuoteGuardTests: XCTestCase {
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

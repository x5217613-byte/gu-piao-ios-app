import XCTest
@testable import GuPiao

final class ResearchEvidenceTests: XCTestCase {
    private let stock = StockRef(code: "510300", name: "测试ETF", market: .a)
    private var now: Date { BacktestDate.date("2026-12-31").addingTimeInterval(10 * 3600) }
    private func quote() -> Quote {
        var q = Quote(code: stock.code, name: stock.name, price: 10, changePct: 0, quoteTime: now, fetchedAt: now, source: "明确测试来源", crossNote: "测试一致")
        q.prevClose = 10; q.open = 10; q.high = 10; q.low = 10; q.volume = 10000
        return q
    }
    private func build(quote: Quote? = nil, history: ResearchHistoryEvidence? = nil, cash: ResearchCashEvidence? = nil) -> ResearchEvidence {
        ResearchEvidence.make(stock: stock, quote: quote, history: history, trend: nil, cash: cash, now: now)
    }
    func testMissingConflictUnknownQuoteDateAndWrongMarketNeverCreateCurrentFact() {
        XCTAssertNil(build().price)
        var conflict = quote(); conflict.currentPriceValid = false; conflict.trusted = false; conflict.crossNote = "双源冲突"
        XCTAssertNil(build(quote: conflict).price)
        var unknown = quote(); unknown.quoteTime = nil
        XCTAssertNil(build(quote: unknown).price)
        var wrong = quote(); wrong.market = .hk
        XCTAssertNil(build(quote: wrong).price)
        XCTAssertEqual(build(quote: quote()).price, QuoteValidation.currentPrice(quote(), now: now))
        XCTAssertFalse(build().hasEvidence)
    }
    func testUnknownHistoryDateSourceAndFutureAreNotReplacedByFetchTime() {
        let lines = CashBacktestDemo.lines
        let original = ResearchHistoryEvidence(stockID: stock.id, lines: lines, source: "测试日线", fetchedAt: now)
        XCTAssertEqual(build(history: original).volatility, HealthFacts.volatilityPct(lines.map(\.close)))
        var broken = lines; broken[0] = KLine(date: "未知", close: 10)
        XCTAssertNil(build(history: ResearchHistoryEvidence(stockID: stock.id, lines: broken, source: "测试日线", fetchedAt: now)).volatility)
        XCTAssertNil(build(history: ResearchHistoryEvidence(stockID: stock.id, lines: lines, source: "", fetchedAt: now)).volatility)
        XCTAssertNil(build(history: ResearchHistoryEvidence(stockID: stock.id, lines: lines, source: "测试日线", fetchedAt: nil)).volatility)
        XCTAssertNil(build(history: ResearchHistoryEvidence(stockID: stock.id, lines: lines + [KLine(date: "2027-01-01", close: 100)], source: "测试日线", fetchedAt: now)).volatility)
        // Fetch/now is 2026-12-31 10:00 Asia/Shanghai (02:00 UTC), after the original asOf.
        XCTAssertEqual(BacktestDate.text(now), "2026-12-31")
        XCTAssertTrue(QuoteValidation.canDisplay(quote(), now: now))
        XCTAssertNotNil(build(quote: quote()).price)
        let assessment = TrendAssessment(bias: "中性", basis: "测试原统计", sampleCount: 5, invalidation: "缺数据失效", asOf: "2023-03-21")
        func report(_ id: String, source: String, fetched: Date, asOf: String = "2023-03-21") -> ResearchEvidence {
            var original = assessment; original.asOf = asOf
            let trend = ResearchTrendEvidence(stockID: id, result: original, observations: 80, source: source, fetchedAt: fetched)
            return ResearchEvidence.make(stock: stock, quote: quote(), history: nil, trend: trend, cash: nil, now: now)
        }
        XCTAssertEqual(report(stock.id, source: "测试日线", fetched: now).trendText, assessment.summaryText)
        XCTAssertNil(report("HK:510300", source: "测试日线", fetched: now).trendText)
        XCTAssertNil(report(stock.id, source: "   ", fetched: now).trendText)
        XCTAssertNil(report(stock.id, source: "测试日线", fetched: now.addingTimeInterval(1)).trendText)
        XCTAssertNil(report(stock.id, source: "测试日线", fetched: BacktestDate.date("2023-03-20")).trendText,
                     "An asOf after the original fetch day must remain rejected")
        XCTAssertNil(report(stock.id, source: "测试日线", fetched: now, asOf: "2027-01-01").trendText)
        XCTAssertNil(report(stock.id, source: "测试日线", fetched: now, asOf: "未知").trendText)
    }
    func testCashNumbersAndParametersAreOriginalEngineResultWithoutCrossCurrencyMerge() throws {
        let parameters = CashBacktestParameters(startDate: "2023-01-01", endDate: "2023-03-21", initialCash: 1000,
            feeRate: 0.01, slippageRate: 0.10, lotSize: 10, lotConfirmation: "测试确认")
        let result = try CashBacktester.run(lines: CashBacktestDemo.lines, parameters: parameters, strategy: .dualMA)
        func snapshot(_ currency: String, id: String? = nil) -> ResearchCashEvidence {
            ResearchCashEvidence(stockID: id ?? stock.id, currency: currency, result: result, windows: [], source: "测试历史非真实行情", fetchedAt: now, computedAt: now)
        }
        let accepted = try XCTUnwrap(build(cash: snapshot("CNY")).cash)
        XCTAssertEqual(accepted.result.parameters, parameters)
        XCTAssertEqual(accepted.result.finalEquity, result.finalEquity)
        XCTAssertEqual(accepted.result.finalEquity, 1319.76, accuracy: 0.0001)
        XCTAssertEqual(accepted.result.fees, result.fees)
        XCTAssertEqual(accepted.result.slippageCost, result.slippageCost)
        XCTAssertEqual(accepted.result.trades, result.trades)
        XCTAssertNil(build(cash: snapshot("HKD")).cash)
        XCTAssertNil(build(cash: snapshot("CNY", id: "HK:510300")).cash)
        // A blocked current quote must not erase an independently dated historical experiment.
        var conflict = quote(); conflict.currentPriceValid = false
        let separated = build(quote: conflict, cash: snapshot("CNY"))
        XCTAssertNil(separated.price)
        XCTAssertEqual(separated.cash?.result.finalEquity, result.finalEquity)
        var wider = parameters; wider.endDate = try XCTUnwrap(CashBacktestDemo.validationLines.last).date
        let parent = try CashBacktester.run(lines: CashBacktestDemo.validationLines, parameters: wider, strategy: .dualMA)
        let windows = try CashWalkForward.run(lines: CashBacktestDemo.validationLines, parameters: wider)
        XCTAssertFalse(windows.isEmpty)
        func withWindows(_ values: [CashValidationWindow], source: String = "测试历史") -> ResearchCashEvidence {
            ResearchCashEvidence(stockID: stock.id, currency: "CNY", result: parent, windows: values, source: source, fetchedAt: now, computedAt: now)
        }
        XCTAssertEqual(build(cash: withWindows(windows)).cash?.windows.count, windows.count)
        XCTAssertNil(build(cash: withWindows(windows, source: "   ")).cash)
        let first = try XCTUnwrap(windows.first)
        var wrongCost = first.validation.parameters; wrongCost.feeRate += 0.01
        let wrongResult = try CashBacktester.run(lines: CashBacktestDemo.validationLines, parameters: wrongCost, strategy: .dualMA, movingAverage: first.chosen)
        let mixed = CashValidationWindow(training: first.training, validation: wrongResult, chosen: first.chosen)
        XCTAssertNil(build(cash: withWindows([mixed])).cash, "Never present validation from another cost model")
        let overlap = CashValidationWindow(training: first.training, validation: first.training, chosen: first.chosen)
        XCTAssertNil(build(cash: withWindows([overlap])).cash)
    }
}

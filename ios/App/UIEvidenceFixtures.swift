#if DEBUG
import Foundation

/// Explicit offline, random-session UI fixtures, absent from Release.
enum UIEvidenceFixtures {
    static func enabled(_ key: String) -> Bool {
        let env = ProcessInfo.processInfo.environment
        return env["GUPIAO_UI_TEST_MODE"] == "1" && env[key] == "1"
            && env["GUPIAO_UI_TEST_SESSION"].flatMap(UUID.init(uuidString:)) != nil
    }
    static var shares: Bool { enabled("GUPIAO_UI_TEST_SHARE_FIXTURE") }
    static var research: Bool { enabled("GUPIAO_UI_TEST_RESEARCH_FIXTURE") }
    @MainActor static func seedReport(_ model: AppViewModel) {
        let lines = CashBacktestDemo.lines
        let source = "演示确定性历史 · 非真实行情 · 仅随机隔离宿主"
        let now = Date()
        model.researchHistories[aStock.id] = ResearchHistoryEvidence(stockID: aStock.id, lines: lines, source: source, fetchedAt: now)
        let parameters = CashBacktestParameters(startDate: "2023-01-01", endDate: "2023-03-21", initialCash: 1000,
            feeRate: 0.01, slippageRate: 0.10, lotSize: 10, lotConfirmation: "演示用户确认10股，非官方核实")
        do {
            let result = try CashBacktester.run(lines: lines, parameters: parameters, strategy: .dualMA)
            model.researchCashResults[aStock.id] = ResearchCashEvidence(stockID: aStock.id, currency: "CNY", result: result,
                windows: [], source: source, fetchedAt: now, computedAt: now)
        } catch { preconditionFailure("Invalid isolated research report fixture: \(error)") }
    }
    static let aStock = StockRef(code: "601318", name: "演示AH配对A股", market: .a)
    static let hStock = StockRef(code: "02318", name: "演示AH配对H股", market: .hk)
    static func seedTrade(_ account: inout PaperAccount) {
        account.cash = 98995
        account.positions = [Position(code: "510300", name: "演示流水ETF", shares: 100, cost: 10)]
        var trade = TradeRecord(accountId: account.id, code: "510300", name: "演示流水ETF", side: "买入（模拟）",
            shares: 100, price: 10, amount: 1000, fee: 5, cashAfter: 98995,
            reason: "明确演示流水，仅随机隔离测试，不是真实交易", quoteTimeText: "演示来源时刻", sourceText: "演示夹具，非真实行情", market: .a)
        trade.createdAt = Date().addingTimeInterval(-3600); account.trades = [trade]
    }
    static func quote(_ stock: StockRef) -> Quote {
        let now = Date()
        var value = Quote(code: stock.code, name: stock.name, price: 10, changePct: 0,
            quoteTime: now, fetchedAt: now, source: "演示行情，非真实市场数据", crossNote: "演示有效数据，不作生产信号")
        value.prevClose = 10; value.open = 10; value.high = 10; value.low = 10
        value.volume = 10000; value.market = stock.market; value.trusted = false
        return value
    }
    static var fx: FXRate {
        let now = Date()
        return FXRate(hkdToCny: 0.8, sourceText: "演示汇率，非真实汇率 · 来源时刻 \(PageDateText.beijing(now))", observationTimes: [now])
    }
    static func announcements(for stock: StockRef) -> [NewsItem] {
        guard stock.id == aStock.id else { return [] }
        return [
            NewsItem(title: "演示公告：关于回购计划", time: "2026-12-31", body: "演示原文（非真实公司公告）：董事会于2026年12月31日审议回购计划，金额不超过2亿元。执行情况尚未披露。", stockName: stock.name, stockCode: stock.code, source: "本地演示原文，非真实披露"),
            NewsItem(title: "演示公告：正文解析失败", time: "2026-12-30", body: nil, stockName: stock.name, stockCode: stock.code, source: "演示解析失败，仅保留原标题与日期")
        ]
    }
}
#endif

import XCTest
@testable import GuPiao

/// v1.5.0 追加用例：仓位风险计算取整与费用、提醒去重、交易复盘统计与旧流水未记录。
@MainActor
final class RiskReviewTests: XCTestCase {

    // MARK: 仓位风险计算

    func testPositionSizerARoundsToLotsAndIncludesFees() {
        // 总资金10万、可接受亏损1%=1000元、买入10元失效9元：
        // 10手亏损=1000+买卖费用超预算，取整下调到9手
        let r = PositionSizer.calculate(totalCapital: 100_000, riskPct: 1,
                                        entryPrice: 10, invalidationPrice: 9,
                                        market: .a)
        XCTAssertEqual(r?.lots, 9)
        XCTAssertEqual(r?.shares, 900)
        XCTAssertEqual(r?.amount ?? 0, 9_000, accuracy: 1e-9)
        XCTAssertGreaterThan(r?.buyFee ?? 0, 0)
        XCTAssertLessThanOrEqual(r?.lossAtInvalidation ?? .infinity, 1_000)
        XCTAssertLessThanOrEqual(r?.totalCost ?? .infinity, 100_000)
        XCTAssertTrue(r?.note.contains("不是买卖建议") ?? false)
    }

    func testPositionSizerHKConservativeLotAndEstimatedFee() {
        let r = PositionSizer.calculate(totalCapital: 100_000, riskAmount: 2_000,
                                        entryPrice: 46, invalidationPrice: 41.4,
                                        market: .hk)
        XCTAssertEqual(r?.lots, 4)
        XCTAssertEqual(r?.shares, 400, "港股按100股保守口径取整")
        XCTAssertLessThanOrEqual(r?.lossAtInvalidation ?? .infinity, 2_000)
        XCTAssertTrue(r?.note.contains("保守口径") ?? false)
        XCTAssertTrue(r?.note.contains("估算") ?? false)
    }

    func testPositionSizerCapitalCapVolatilityAndInvalidInputs() {
        // 资金上限卡住：5000元买10元股，含费最多4手
        let capped = PositionSizer.calculate(totalCapital: 5_000, riskAmount: 10_000,
                                             entryPrice: 10, invalidationPrice: 9.9,
                                             market: .a)
        XCTAssertEqual(capped?.lots, 4)
        XCTAssertLessThanOrEqual(capped?.totalCost ?? .infinity, 5_000)
        // 波动口径：买入10元、波动10% => 失效价9元，与手填失效价同结果
        let vol = PositionSizer.calculate(totalCapital: 100_000, riskPct: 1,
                                          entryPrice: 10, volatilityPct: 10,
                                          market: .a)
        XCTAssertEqual(vol?.lots, 9)
        // 预算太小连一手都装不下
        let tiny = PositionSizer.calculate(totalCapital: 100_000, riskAmount: 10,
                                           entryPrice: 10, invalidationPrice: 9,
                                           market: .a)
        XCTAssertEqual(tiny?.lots, 0)
        // 不合法输入不给结果
        XCTAssertNil(PositionSizer.calculate(totalCapital: 100_000, riskPct: 1,
                                             entryPrice: 10, invalidationPrice: 10,
                                             market: .a))
        XCTAssertNil(PositionSizer.calculate(totalCapital: 100_000, riskPct: 0,
                                             entryPrice: 10, invalidationPrice: 9,
                                             market: .a))
        XCTAssertNil(PositionSizer.calculate(totalCapital: 0, riskPct: 1,
                                             entryPrice: 10, invalidationPrice: 9,
                                             market: .a))
    }

    // MARK: 提醒去重

    func testReminderDedupByKeyAndByText() {
        let existing = [
            ReminderItem(text: "趋势失效：腾讯控股由偏强转为偏弱", date: "2026-12-31",
                         dedupKey: "trend-invalid:HK:00700:2026-12-31:偏强>偏弱"),
            ReminderItem(text: "重要公告：某公告", date: "2026-12-31",
                         dedupKey: "ann:A:600519:2026-12-31:某公告"),
        ]
        XCTAssertFalse(ReminderDedup.shouldAdd(
            existing: existing, text: "趋势失效：腾讯控股由偏强转为偏弱（重复刷新）",
            date: "2026-12-31",
            dedupKey: "trend-invalid:HK:00700:2026-12-31:偏强>偏弱"),
            "同股票同类型同日只一条")
        XCTAssertTrue(ReminderDedup.shouldAdd(
            existing: existing, text: "趋势失效：腾讯控股由偏强转为偏弱",
            date: "2027-01-04",
            dedupKey: "trend-invalid:HK:00700:2027-01-04:偏强>偏弱"),
            "换一天是新事件")
        XCTAssertFalse(ReminderDedup.shouldAdd(
            existing: existing, text: "重要公告：某公告", date: "2026-12-31",
            dedupKey: "ann:A:600519:2026-12-31:某公告"), "同公告事件只一条")
        XCTAssertFalse(ReminderDedup.shouldAdd(
            existing: existing, text: "重要公告：某公告", date: "2026-12-31",
            dedupKey: nil), "无key同文同日去重")
        XCTAssertTrue(ReminderDedup.shouldAdd(
            existing: existing, text: "数据冲突：510300", date: "2026-12-31",
            dedupKey: "data-conflict:A:510300:2026-12-31"))
    }

    // MARK: 交易复盘

    private func trade(side: String, price: Double,
                       signal: String? = nil, bias: String? = nil) -> TradeRecord {
        TradeRecord(accountId: UUID(), code: "510300", name: "沪深300ETF",
                    side: side, shares: 100, price: price, amount: price * 100,
                    fee: 5, cashAfter: 90_000, reason: "手动模拟买卖",
                    quoteTimeText: "10:00:00", signalAction: signal, trendBias: bias)
    }

    func testTradeReviewGroupedStats() {
        let account = PaperAccount(name: "我的模拟账户", cash: 90_000, principal: 100_000,
                                   trades: [
            trade(side: "买入（模拟）", price: 10, signal: "要买", bias: "偏强"),
            trade(side: "买入（模拟）", price: 8, signal: "要买", bias: "偏强"),
            trade(side: "卖出（模拟）", price: 10, signal: "要卖", bias: "偏弱"),
            trade(side: "买入（模拟）", price: 8),   // 旧流水未记录
        ])
        // 现价9元：买@10错、买@8对、卖@10对、旧买@8对
        let stats = TradeReview.stats(accounts: [account],
                                      currentPrices: ["A:510300": 9])
        let byGroup = Dictionary(uniqueKeysWithValues: stats.map { ($0.group, $0) })
        XCTAssertEqual(byGroup["信号·要买"]?.samples, 2)
        XCTAssertEqual(byGroup["信号·要买"]?.correct, 1)
        XCTAssertEqual(byGroup["信号·要买"]?.winRatePct ?? 0, 50, accuracy: 1e-9)
        XCTAssertEqual(byGroup["信号·要卖"]?.correct, 1)
        XCTAssertEqual(byGroup["趋势·偏强"]?.samples, 2)
        XCTAssertEqual(byGroup["趋势·偏弱"]?.winRatePct ?? 0, 100, accuracy: 1e-9)
        XCTAssertEqual(byGroup["未记录（旧流水）"]?.samples, 1,
                       "旧流水如实归入未记录，不倒推")
        let lines = TradeReview.summaryLines(accounts: [account],
                                             currentPrices: ["A:510300": 9])
        XCTAssertTrue(lines.joined().contains("未记录"))
        XCTAssertTrue(lines.joined().contains("不是盈亏统计"))
    }

    func testTradeReviewEmptyAndNoPrice() {
        XCTAssertTrue(TradeReview.summaryLines(accounts: [], currentPrices: [:])
            .joined().contains("还没有模拟成交"))
        let account = PaperAccount(name: "a", cash: 1, principal: 1,
                                   trades: [trade(side: "买入（模拟）", price: 10)])
        XCTAssertTrue(TradeReview.summaryLines(accounts: [account], currentPrices: [:])
            .joined().contains("拿不到对应现价"))
    }

    func testOldTradeAndReminderJSONCompatible() throws {
        // 旧流水无 signalAction/trendBias/dedupKey 字段，解码不丢、标未记录
        let tradeJSON = """
        {"id":"\(UUID().uuidString)","accountId":"\(UUID().uuidString)",
         "code":"510300","name":"沪深300ETF","side":"买入（模拟）","shares":100,
         "price":4.0,"amount":400,"fee":5,"cashAfter":99600,"reason":"手动模拟买卖",
         "quoteTimeText":"10:00:00","createdAt":0}
        """
        let oldTrade = try JSONDecoder().decode(TradeRecord.self, from: Data(tradeJSON.utf8))
        XCTAssertNil(oldTrade.signalAction)
        XCTAssertNil(oldTrade.trendBias)
        let account = PaperAccount(name: "a", cash: 1, principal: 1, trades: [oldTrade])
        let stats = TradeReview.stats(accounts: [account],
                                      currentPrices: ["A:510300": 4.5])
        XCTAssertEqual(stats.first?.group, "未记录（旧流水）")

        let reminderJSON = """
        {"id":"\(UUID().uuidString)","text":"旧提醒","date":"2026-12-31","read":false}
        """
        let oldReminder = try JSONDecoder().decode(ReminderItem.self,
                                                   from: Data(reminderJSON.utf8))
        XCTAssertNil(oldReminder.dedupKey)
        XCTAssertEqual(oldReminder.text, "旧提醒")
    }
}

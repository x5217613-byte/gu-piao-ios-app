import XCTest
import Foundation
@testable import GuPiao

/// 本批必改+追加A–E：港股每手未确认暂停/确认后成交、费用分项样例、
/// 价格提醒前台口径与三类失效、公告/历史文案、交叉校验/官方公告解析/
/// 每手自动核实门禁/滚动样本外/组合风险。只测纯逻辑与本地状态，不打网络。
@MainActor
final class AppFixAndExtrasTests: XCTestCase {

    private func hkStock() -> StockRef {
        StockRef(code: "00700", name: "腾讯控股", market: .hk)
    }
    private func freshHKQuote(price: Double = 400) -> Quote {
        var q = Quote(code: "00700", name: "腾讯控股", price: price,
                      changePct: 0, prevClose: price, volume: 1_000_000,
                      quoteTime: Date(), fetchedAt: Date(),
                      source: "腾讯+新浪", crossNote: "双源一致", trusted: true)
        q.open = price; q.high = price; q.low = price
        q.market = .hk
        return q
    }

    // MARK: 1 港股每手未确认暂停 / 确认后可成交

    func testHKUnconfirmedLotPausesTradeAndReminds() {
        let vm = isolatedViewModel()
        let stock = hkStock()
        vm.hkLotSizes = [:]
        vm.accounts = [PaperAccount(name: "测试户", cash: 1_000_000, principal: 1_000_000)]
        persistReviewedFixture(vm, market: .hk)
        vm.quotes = [stock.id: freshHKQuote()]
        vm.reminders = []
        let msg = vm.trade(accountId: vm.accounts[0].id, stock: stock, lots: 1, buy: true)
        XCTAssertTrue(msg.contains("交易单位待核实"), msg)
        XCTAssertTrue(msg.contains("暂停"), msg)
        XCTAssertEqual(vm.accounts[0].cash, 1_000_000, "未确认不得成交扣款")
        XCTAssertTrue(vm.accounts[0].positions.isEmpty)
        XCTAssertTrue(vm.reminders.contains { $0.text.contains("模拟暂停") },
                      "暂停原因进提醒，不静默")
    }

    func testHKConfirmedLotTradesWithConfirmedShares() {
        let vm = isolatedViewModel()
        let stock = hkStock()
        vm.hkLotSizes = [:]
        vm.accounts = [PaperAccount(name: "测试户", cash: 1_000_000, principal: 1_000_000)]
        persistReviewedFixture(vm, market: .hk)
        vm.quotes = [stock.id: freshHKQuote(price: 400)]
        XCTAssertTrue(vm.confirmLotSize(stock: stock, shares: 200).contains("每手200股"))
        let msg = vm.trade(accountId: vm.accounts[0].id, stock: stock, lots: 1, buy: true)
        XCTAssertTrue(msg.contains("已模拟买入 200 股"), msg)
        XCTAssertEqual(vm.accounts[0].positions.first?.shares, 200)
        // 费用分项进流水可核对：金额80000单边
        let fee = MarketRules.hkFeeBreakdown(amount: 80_000).total
        XCTAssertEqual(vm.accounts[0].cash, 1_000_000 - 80_000 - fee, accuracy: 1e-9)
        XCTAssertTrue(vm.accounts[0].trades.first?.reason.contains("分项") ?? false)
        XCTAssertTrue(vm.accounts[0].trades.first?.reason.contains("每手200股") ?? false)
        // 清除确认后重新暂停
        _ = vm.confirmLotSize(stock: stock, shares: nil)
        XCTAssertNotNil(vm.lotPauseReason(for: stock))
    }

    func testLotSizesBackupRoundTripAndOldBackupUnconfirmed() throws {
        let vm = isolatedViewModel()
        _ = vm.confirmLotSize(stock: hkStock(), shares: 200)
        let payload = vm.makeBackup(theme: "深蓝金")
        let data = try JSONEncoder().encode(payload)
        let back = try JSONDecoder().decode(BackupPayload.self, from: data)
        XCTAssertEqual(back.hkLotSizes?["HK:00700"], 200, "确认值进备份")
        XCTAssertNil(AppViewModel.backupProblem(back))

        var bad = payload
        bad.hkLotSizes = ["HK:00700": 0]
        XCTAssertNotNil(AppViewModel.backupProblem(bad), "非法每手拒绝导入")
        bad.hkLotSizes = ["A:600519": 100]
        XCTAssertNotNil(AppViewModel.backupProblem(bad), "A股键拒绝")

        // 旧备份无 hkLotSizes 字段：解码为 nil，按未确认
        let json = """
        {"version":1,"exportedAt":"2026-12-31T00:00:00Z",
         "watchlist":[{"code":"00700","name":"腾讯控股","market":"HK"}],
         "accounts":[{"id":"\(UUID().uuidString)","name":"我的模拟账户","cash":90000,
           "principal":100000,"positions":[],"trades":[]}],
         "reminders":[],"theme":"深蓝金"}
        """
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let old = try dec.decode(BackupPayload.self, from: Data(json.utf8))
        XCTAssertNil(old.hkLotSizes)
        XCTAssertNil(AppViewModel.backupProblem(old), "旧备份兼容不拦")
    }

    func testRiskScenarioEstimateSeparateFromPaper() {
        let unconfirmed = PositionSizer.calculate(
            totalCapital: 100_000, riskPct: 1, entryPrice: 400,
            invalidationPrice: 380, market: .hk)
        XCTAssertTrue(unconfirmed?.note.contains("情景估算") ?? false)
        XCTAssertTrue(unconfirmed?.note.contains("不驱动模拟成交") ?? false)
        XCTAssertTrue(unconfirmed?.note.contains("估算") ?? false)
        let confirmed = PositionSizer.calculate(
            totalCapital: 100_000, riskPct: 1, entryPrice: 400,
            invalidationPrice: 380, market: .hk, confirmedLotSize: 200)
        XCTAssertEqual((confirmed?.shares ?? 0) % 200, 0, "确认后按确认每手取整")
        XCTAssertTrue(confirmed?.note.contains("已由你确认") ?? false)
    }

    // MARK: 2 港股费用分项样例（两端逐项一致）

    func testHKFeeBreakdownSamples() {
        let big = MarketRules.hkFeeBreakdown(amount: 100_000)
        XCTAssertEqual(big.commission, 25, accuracy: 1e-9)
        XCTAssertEqual(big.stamp, 100, accuracy: 1e-9)
        XCTAssertEqual(big.sfc, 2.70, accuracy: 1e-9)
        XCTAssertEqual(big.afrc, 0.15, accuracy: 1e-9)
        XCTAssertEqual(big.hkex, 5.65, accuracy: 1e-9)
        XCTAssertEqual(big.ccass, 4.20, accuracy: 1e-9)
        XCTAssertEqual(big.total, 137.70, accuracy: 1e-9, "10万单边模型示例")
        // 小额：最低佣金5 + 印花税向上取整1 + 港交所进位0.01
        XCTAssertEqual(MarketRules.hkFeeBreakdown(amount: 100).total, 6.01, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.hkFeeBreakdown(amount: 1500).total, 7.18, accuracy: 1e-9)
        // 往返 = 两边单边相加（同金额）
        XCTAssertEqual(big.total * 2, 275.40, accuracy: 1e-9)
        // fee() 与分项一致，买卖同口径（印花双边）
        XCTAssertEqual(MarketRules.fee(amount: 100_000, buy: true, market: .hk, isETF: false),
                       137.70, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.fee(amount: 100_000, buy: false, market: .hk, isETF: false),
                       137.70, accuracy: 1e-9)
        let note = MarketRules.feeNote(market: .hk)
        for needle in ["单边", "max(5港元, 0.025%)", "模型示例", "不是通用",
                       "6.01", "7.18", "证监会0.0027%", "会财局0.00015%",
                       "港交所0.00565%", "CCASS0.0042%", "向上取整"] {
            XCTAssertTrue(note.contains(needle), needle)
        }
        XCTAssertTrue(Backtester.feeNoteHK.contains("每手假设"))
        XCTAssertTrue(Backtester.feeNoteHK.contains("费用估算"))
        XCTAssertTrue(Backtester.feeNoteHK.contains("非通用"))
    }

    // MARK: 3 价格提醒前台口径与三类失效

    func testPriceAlertForegroundAndThreeStates() {
        XCTAssertTrue(PriceAlertEngine.foregroundNote.contains("仅在App前台"))
        XCTAssertTrue(PriceAlertEngine.foregroundNote.contains("后台"))
        XCTAssertTrue(PriceAlertEngine.foregroundNote.contains("可能不提醒"))

        let vm = isolatedViewModel()
        let stock = hkStock()
        // 数据异常暂停：没行情
        vm.quotes = [:]
        vm.priceAlerts = [PriceAlert(code: stock.code, name: stock.name,
                                     market: .hk, direction: "高于", targetPrice: 500)]
        vm.evaluatePriceAlerts()
        XCTAssertTrue(vm.priceAlerts[0].stateNote?.contains("数据异常暂停") ?? false)
        XCTAssertNotNil(vm.priceAlerts[0].lastCheckedAt, "显示最近检查时间")
        XCTAssertNotNil(vm.priceAlertLastCheckedAt)
        // 规则到期
        vm.priceAlerts = [PriceAlert(code: stock.code, name: stock.name, market: .hk,
                                     direction: "高于", targetPrice: 500,
                                     expiresAt: Date(timeIntervalSinceNow: -60))]
        vm.evaluatePriceAlerts()
        XCTAssertFalse(vm.priceAlerts[0].enabled)
        XCTAssertTrue(vm.priceAlerts[0].stateNote?.contains("规则到期") ?? false)
        // 条件不再满足：已触发且价格还在另一侧外
        var alert = PriceAlert(code: stock.code, name: stock.name, market: .hk,
                               direction: "高于", targetPrice: 500, armed: false)
        alert.triggerCount = 1
        XCTAssertTrue(PriceAlertEngine.stateNote(alert: alert, price: 510)
            .contains("条件不再满足"))
    }

    // MARK: 4 公告/历史文案终查

    func testAnnouncementAndTrendWording() {
        for title in ["公司股份回购进展公告", "大股东增持股份公告", "股东减持计划公告"] {
            let r = AnnouncementInterpreter.read(title: title, body: nil, stockName: "测试")
            let all = r.oneLine + r.what + r.impact + r.risk + r.basis
            XCTAssertFalse(all.contains("利好"), title)
            XCTAssertFalse(all.contains("利空"), title)
            XCTAssertFalse(all.contains("偏积极"), title)
        }
        // 样本<20隐藏占比，实验标在结果旁
        let closes = (0..<40).map { 100 + Double($0) }
        if let trend = TrendProbability.assess(closes: closes) {
            if trend.sampleCount < 20 {
                XCTAssertNil(trend.upPct)
                XCTAssertFalse(trend.headlineText.contains("占比") &&
                               trend.headlineText.contains("%"),
                               "样本<20不给占比数字")
            }
            XCTAssertTrue(trend.summaryText.contains("（实验）"))
            XCTAssertFalse(trend.summaryText.contains("概率"))
        }
    }

    // MARK: A 历史交叉校验

    func testHistoryCrossCheck() {
        let primary = [KLine(date: "2026-12-30", close: 100),
                       KLine(date: "2026-12-31", close: 101)]
        let unconnected = HistoryCrossCheck.check(primary: primary, secondary: nil)
        XCTAssertTrue(unconnected.note.contains("未接"))
        XCTAssertTrue(unconnected.note.contains("不声称已校验"))
        XCTAssertFalse(unconnected.isConflict)
        let agree = HistoryCrossCheck.check(
            primary: primary,
            secondary: [KLine(date: "2026-12-30", close: 100.05),
                        KLine(date: "2026-12-31", close: 101.02)],
            secondarySource: "第二源测试")
        XCTAssertEqual(agree.comparedDays, 2)
        XCTAssertFalse(agree.isConflict)
        let conflict = HistoryCrossCheck.check(
            primary: primary,
            secondary: [KLine(date: "2026-12-30", close: 105),
                        KLine(date: "2026-12-31", close: 101)],
            secondarySource: "第二源测试")
        XCTAssertTrue(conflict.isConflict)
        XCTAssertEqual(conflict.conflictDates, ["2026-12-30"])
        XCTAssertTrue(conflict.note.contains("暂停触发"))
        XCTAssertTrue(conflict.note.contains("2026-12-31"), "来源日期同显")
    }

    // MARK: B 官方公告解析

    func testCninfoParse() {
        let stock = StockRef(code: "600519", name: "贵州茅台")
        let rows: [[String: Any]] = [
            ["announcementTitle": "贵州茅台<em>年度</em>报告",
             "announcementTime": 1_767_139_200_000.0,
             "adjunctUrl": "finalpage/2026-01-01/123.PDF"],
            ["announcementTitle": "", "adjunctUrl": "x.PDF"],
            ["announcementTitle": "无链接公告"],
        ]
        let items = OfficialAnnouncements.parseCninfoRows(rows, stock: stock)
        XCTAssertEqual(items.count, 2, "缺标题丢弃")
        XCTAssertTrue(items[0].official)
        XCTAssertTrue(items[0].source.contains("巨潮"))
        XCTAssertTrue(items[0].url.hasPrefix("https://static.cninfo.com.cn/"))
        XCTAssertFalse(items[0].title.contains("<em>"))
        XCTAssertEqual(items[1].url, "", "缺链接不编造")
        XCTAssertTrue(OfficialAnnouncements.fallbackNote.contains("保留现有"))
    }

    // MARK: C 每手自动核实门禁

    func testHKLotAutoVerifyGate() {
        let stock = hkStock()
        XCTAssertNil(HKLotAutoVerify.verified(nil, for: stock), "取不到保持未确认")
        XCTAssertNil(HKLotAutoVerify.verified(
            HKLotCandidate(code: "00700", shares: 100, source: "某博客", date: "2026-12-31"),
            for: stock), "不可信来源不自动确认")
        XCTAssertNil(HKLotAutoVerify.verified(
            HKLotCandidate(code: "09988", shares: 100, source: "港交所", date: "2026-12-31"),
            for: stock), "代码不一致不确认")
        let ok = HKLotAutoVerify.verified(
            HKLotCandidate(code: "00700", shares: 100, source: "港交所证券名单",
                           date: "2026-12-31"), for: stock)
        XCTAssertEqual(ok?.shares, 100)
        XCTAssertTrue(ok?.note.contains("港交所") ?? false)
        XCTAssertTrue(ok?.note.contains("2026-12-31") ?? false, "标来源日期")
    }

    // MARK: D 滚动样本外

    func testRollingOutOfSample() {
        // 太短不支持
        XCTAssertTrue(RollingOutOfSample.dualMAWalkForward(
            closes: (0..<50).map { 100 + Double($0) }).windows.isEmpty)
        let closes: [Double] = (0..<400).map { (i: Int) -> Double in let x: Double = Double(i); let s: Double = Darwin.sin(x / 25.0); return 100.0 + 20.0 * s + x * 0.05 }
        let r = RollingOutOfSample.dualMAWalkForward(closes: closes)
        XCTAssertFalse(r.windows.isEmpty)
        XCTAssertTrue(r.note.contains("过拟合"))
        XCTAssertTrue(r.note.contains("样本外"))
        // 无未来函数：截断未来数据，第一窗选参不变
        let truncated = RollingOutOfSample.dualMAWalkForward(
            closes: Array(closes.prefix(180)))
        XCTAssertEqual(truncated.windows.first?.chosenParams,
                       r.windows.first?.chosenParams)
        XCTAssertEqual(truncated.windows.first?.testReturnPct ?? 0,
                       r.windows.first?.testReturnPct ?? -1, accuracy: 1e-9)
        XCTAssertEqual(truncated.windows.first?.testDrawdownPct ?? -1,
                       r.windows.first?.testDrawdownPct ?? -2, accuracy: 1e-9)
    }

    func testRollingDrawdownUsesActualOutOfSampleEquityPeak() throws {
        let training = (1...70).map(Double.init)
        let closes = training + [70, 56, 80, 82]
        let result = RollingOutOfSample.dualMAWalkForward(closes: closes, trainDays: 70, testDays: 4, feeRate: 0)
        let window = try XCTUnwrap(result.windows.first)
        XCTAssertEqual(window.testDrawdownPct, 20, accuracy: 1e-9)
        XCTAssertEqual(window.testReturnPct, (82.0 / 70 - 1) * 100, accuracy: 1e-9)
        XCTAssertEqual(result.windows.count, 1)
    }

    // MARK: E 持仓组合风险

    func testPortfolioRisk() {
        let holdings = [
            Position(code: "600519", name: "贵州茅台", shares: 100, cost: 1500),
            Position(code: "000001", name: "平安银行", shares: 10000, cost: 10),
            Position(code: "00700", name: "腾讯控股", shares: 100, cost: 400, market: .hk),
        ]
        let prices = ["A:600519": 1500.0, "A:000001": 10.0, "HK:00700": 400.0]
        let summaries = HoldingSummary.summarize(holdings: holdings, prices: prices)
        XCTAssertEqual(summaries.count, 2, "A/H分币种")
        let a = PortfolioRisk.assess(summary: summaries.first { $0.market == .a }!)
        // A市值 150000+100000=250000，最大一只60%
        XCTAssertEqual(a.top1Pct, 60, accuracy: 1e-9)
        XCTAssertEqual(a.drop5Loss, 12_500, accuracy: 1e-9)
        XCTAssertEqual(a.drop10Loss, 25_000, accuracy: 1e-9)
        XCTAssertTrue(a.note.contains("行业数据未接入"))
        XCTAssertTrue(a.note.contains("不荐股"))
        XCTAssertTrue(a.note.contains("距成本"))
        let hk = PortfolioRisk.assess(summary: summaries.first { $0.market == .hk }!)
        XCTAssertEqual(hk.marketValue, 40_000, accuracy: 1e-9, "港币单独算")
    }
}

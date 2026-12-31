import XCTest
@testable import GuPiao

/// v1.5.0 追加用例：持仓导入（OCR解析/校验/分币种汇总）、AH溢价与汇率缺失、
/// 自定义价格提醒（触发/去重/重新布防/过期不触发）、旧备份兼容。
@MainActor
final class HoldingsAHAlertTests: XCTestCase {

    // MARK: 持仓 OCR 解析

    func testHoldingOCRParseLabeledSharesAndCost() {
        let candidates = HoldingImport.parse(lines: [
            "贵州茅台 600519",
            "持仓 100股 成本价 1500.00 现价 1600.00",
            "腾讯控股 00700",
            "持仓数量 200 成本 400.5",
        ], existingIds: [])
        let a = candidates.first { $0.code == "600519" }
        XCTAssertEqual(a?.market, .a)
        XCTAssertEqual(a?.sharesText, "100")
        XCTAssertEqual(a?.costText, "1500", "成本只认标签后数字，不拿现价冒充")
        XCTAssertTrue(a?.selected ?? false, "完整且不重复才默认勾选")
        let hk = candidates.first { $0.code == "00700" }
        XCTAssertEqual(hk?.market, .hk)
        XCTAssertEqual(hk?.sharesText, "200")
        XCTAssertEqual(hk?.costText, "400.5")
    }

    func testHoldingOCRMissingFieldsNotSelectedAndDuplicateFlagged() {
        let candidates = HoldingImport.parse(lines: [
            "平安银行 000001",
            "现价 12.30",
            "贵州茅台 600519",
            "持仓 100股 成本价 1500.00",
        ], existingIds: ["A:600519"])
        let missing = candidates.first { $0.code == "000001" }
        XCTAssertEqual(missing?.sharesText, "", "识别不到股数留空手填")
        XCTAssertEqual(missing?.costText, "", "现价不能冒充成本价")
        XCTAssertFalse(missing?.selected ?? true, "不确定不默认勾选、不直接落库")
        XCTAssertTrue(missing?.note.contains("手填") ?? false)
        let dup = candidates.first { $0.code == "600519" }
        XCTAssertTrue(dup?.duplicate ?? false, "已在持仓要提示重复")
        XCTAssertFalse(dup?.selected ?? true)
        XCTAssertTrue(dup?.note.contains("更新") ?? false)
    }

    func testHoldingOCRNameOnlyNeedsManualCode() {
        let candidates = HoldingImport.parse(lines: ["贵州茅台"], existingIds: [])
        XCTAssertEqual(candidates.first?.name, "贵州茅台")
        XCTAssertEqual(candidates.first?.code, "", "只有名称不猜代码")
        XCTAssertFalse(candidates.first?.selected ?? true)
    }

    // MARK: 导入校验

    func testHoldingValidationRejectsIllegal() {
        XCTAssertNil(HoldingImport.problem(code: "600519", market: .a,
                                           sharesText: "100", costText: "1500"))
        XCTAssertNil(HoldingImport.problem(code: "00700", market: .hk,
                                           sharesText: "1,000", costText: "400.5"))
        XCTAssertNotNil(HoldingImport.problem(code: "600519", market: .a,
                                              sharesText: "0", costText: "1500"),
                        "股数0拒绝")
        XCTAssertNotNil(HoldingImport.problem(code: "600519", market: .a,
                                              sharesText: "-100", costText: "1500"))
        XCTAssertNotNil(HoldingImport.problem(code: "600519", market: .a,
                                              sharesText: "10.5", costText: "1500"),
                        "股数非整数拒绝")
        XCTAssertNotNil(HoldingImport.problem(code: "600519", market: .a,
                                              sharesText: "100", costText: "0"),
                        "成本价0拒绝")
        XCTAssertNotNil(HoldingImport.problem(code: "600519", market: .a,
                                              sharesText: "100", costText: "abc"))
        XCTAssertNotNil(HoldingImport.problem(code: "", market: .a,
                                              sharesText: "100", costText: "10"))
        XCTAssertNotNil(HoldingImport.problem(code: "00700", market: .a,
                                              sharesText: "100", costText: "10"),
                        "5位代码标A股拒绝")
    }

    func testHoldingBatchDuplicateDetection() {
        var a = HoldingCandidate(code: "600519", name: "贵州茅台")
        a.selected = true
        var b = HoldingCandidate(code: "600519", name: "贵州茅台")
        b.selected = true
        var hk = HoldingCandidate(code: "00700", name: "腾讯控股", market: .hk)
        hk.selected = true
        XCTAssertEqual(HoldingImport.duplicateIds(in: [a, b, hk]), ["A:600519"])
    }

    // MARK: 仓位计算分币种

    func testHoldingSummarySeparateCurrencies() {
        let holdings = [
            Position(code: "600519", name: "贵州茅台", shares: 100, cost: 1500),
            Position(code: "000001", name: "平安银行", shares: 1000, cost: 10),
            Position(code: "00700", name: "腾讯控股", shares: 200, cost: 400, market: .hk),
            Position(code: "09988", name: "阿里巴巴-W", shares: 100, cost: 80, market: .hk),
        ]
        let summaries = HoldingSummary.summarize(
            holdings: holdings,
            prices: ["A:600519": 1600, "A:000001": 12, "HK:00700": 460],
            totalAssets: [.a: 400_000])
        XCTAssertEqual(summaries.count, 2, "人民币与港币分开小计，不合并")
        let a = summaries.first { $0.market == .a }
        XCTAssertEqual(a?.marketValue ?? 0, 172_000, accuracy: 1e-9)
        XCTAssertEqual(a?.pnl ?? 0, 12_000, accuracy: 1e-9)
        XCTAssertEqual(a?.positionPct ?? 0, 43, accuracy: 1e-9, "总仓位=市值/总资产")
        let maotai = a?.rows.first { $0.holding.code == "600519" }
        XCTAssertEqual(maotai?.weightPct ?? 0, 160_000.0 / 172_000 * 100, accuracy: 1e-9)
        XCTAssertEqual(maotai?.pnlPct ?? 0, (1600.0 / 1500 - 1) * 100, accuracy: 1e-9)
        let hk = summaries.first { $0.market == .hk }
        XCTAssertEqual(hk?.marketValue ?? 0, 92_000, accuracy: 1e-9,
                       "港币小计只算已计价的，不混人民币")
        XCTAssertEqual(hk?.pricedCount, 1)
        XCTAssertEqual(hk?.rows.count, 2, "没现价的如实保留、不计入市值")
        XCTAssertNil(hk?.positionPct, "没填总资产不给总仓位")
    }

    // MARK: AH溢价

    func testAHPremiumCalculationAndPairLookup() {
        // A股10元、H股10港元、汇率0.92 => A贵 (10/9.2-1)=8.7%
        XCTAssertEqual(AHPremium.premiumPct(aPriceCNY: 10, hkPriceHKD: 10, hkdToCny: 0.92) ?? 0,
                       (10.0 / 9.2 - 1) * 100, accuracy: 1e-9)
        XCTAssertEqual(AHPremium.pair(for: StockRef(code: "600036", name: "招商银行"))?.hkCode,
                       "03968")
        XCTAssertEqual(AHPremium.counterpart(
            of: StockRef(code: "03968", name: "招商银行", market: .hk))?.code, "600036")
        XCTAssertNil(AHPremium.pair(for: StockRef(code: "510300", name: "沪深300ETF")),
                     "不在内置对应表不显示、不猜")
        XCTAssertNil(AHPremium.pair(for: StockRef(code: "00700", name: "腾讯控股", market: .hk)),
                     "腾讯无A股对应，不显示")
    }

    func testAHTableUnified44PairsNoWrongPairs() {
        XCTAssertEqual(AHPremium.pairs.count, 44, "与空间统一44对")
        let aCodes = Set(AHPremium.pairs.map(\.aCode))
        let hkCodes = Set(AHPremium.pairs.map(\.hkCode))
        XCTAssertEqual(aCodes.count, 44, "A股代码不重复")
        XCTAssertEqual(hkCodes.count, 44, "H股代码不重复")
        // 错对不在表：中国建筑/中国建筑国际（子公司）、海通证券（已合并退市）
        XCTAssertFalse(aCodes.contains("601668"))
        XCTAssertFalse(hkCodes.contains("03311"))
        XCTAssertFalse(aCodes.contains("600837"))
        XCTAssertFalse(hkCodes.contains("06837"))
        XCTAssertNil(AHPremium.pair(for: StockRef(code: "03311", name: "中国建筑国际", market: .hk)))
        // 修正对：中广核电力003816/01816、国泰海通改名
        XCTAssertEqual(AHPremium.pair(for: StockRef(code: "003816", name: "中广核电力"))?.hkCode,
                       "01816")
        XCTAssertEqual(AHPremium.pair(for: StockRef(code: "01816", name: "中广核电力", market: .hk))?.aCode,
                       "003816")
        XCTAssertFalse(aCodes.contains("601985"), "旧中国广核代码不在表")
        XCTAssertEqual(AHPremium.pairs.first { $0.aCode == "601211" }?.name, "国泰海通")
        // 新增对
        XCTAssertEqual(AHPremium.pair(for: StockRef(code: "603993", name: "洛阳钼业"))?.hkCode,
                       "03993")
        XCTAssertEqual(AHPremium.pair(for: StockRef(code: "600016", name: "民生银行"))?.hkCode,
                       "01988")
    }

    func testAHPremiumMissingFXOrPriceNotShown() {
        XCTAssertNil(AHPremium.premiumPct(aPriceCNY: 10, hkPriceHKD: 10, hkdToCny: nil),
                     "汇率缺失不显示溢价")
        XCTAssertNil(AHPremium.premiumPct(aPriceCNY: nil, hkPriceHKD: 10, hkdToCny: 0.92))
        XCTAssertNil(AHPremium.premiumPct(aPriceCNY: 10, hkPriceHKD: 0, hkdToCny: 0.92))
        XCTAssertNil(AHPremium.premiumPct(aPriceCNY: 10, hkPriceHKD: 10, hkdToCny: 7.8),
                     "汇率量级不合理（疑似字段错位）不显示")
    }

    func testFXRateParsingDirectCrossAndInvalid() {
        let now = Date()
        let direct = QuoteService.parseHkdToCny(
            "var hq_str_fx_shkdcny=\"15:00:00,0.9200,0,0\";", fetchedAt: now)
        XCTAssertEqual(direct?.hkdToCny ?? 0, 0.92, accuracy: 1e-9)
        XCTAssertTrue(direct?.sourceText.contains("新浪") ?? false)
        let cross = QuoteService.parseHkdToCny(
            "var hq_str_fx_susdcnh=\"15:00:00,7.2000\";var hq_str_fx_susdhkd=\"15:00:00,7.8000\";",
            fetchedAt: now)
        XCTAssertEqual(cross?.hkdToCny ?? 0, 7.2 / 7.8, accuracy: 1e-9)
        XCTAssertNil(QuoteService.parseHkdToCny("var hq_str_fx_shkdcny=\"\";", fetchedAt: now),
                     "拿不到汇率返回nil")
        XCTAssertNil(QuoteService.parseHkdToCny(
            "var hq_str_fx_shkdcny=\"15:00:00,7.8000\";", fetchedAt: now),
            "直盘数值量级不对不采信")
    }

    // MARK: 自定义价格提醒

    func testPriceAlertTriggerDedupAndRearm() {
        var alert = PriceAlert(code: "600519", name: "贵州茅台",
                               direction: "高于", targetPrice: 1600)
        var r = PriceAlertEngine.evaluate(alert: alert, price: 1590, freshAndTrusted: true)
        XCTAssertFalse(r.triggered)
        r = PriceAlertEngine.evaluate(alert: r.alert, price: 1605, freshAndTrusted: true)
        XCTAssertTrue(r.triggered, "新鲜行情穿过提醒价触发")
        XCTAssertFalse(r.alert.armed, "触发后解除布防")
        alert = r.alert
        r = PriceAlertEngine.evaluate(alert: alert, price: 1610, freshAndTrusted: true)
        XCTAssertFalse(r.triggered, "还在提醒价上方不重复提醒（去重防刷屏）")
        XCTAssertEqual(r.alert.triggerCount, 1)
        r = PriceAlertEngine.evaluate(alert: r.alert, price: 1580, freshAndTrusted: true)
        XCTAssertFalse(r.triggered)
        XCTAssertTrue(r.alert.armed, "回到另一侧重新布防")
        r = PriceAlertEngine.evaluate(alert: r.alert, price: 1601, freshAndTrusted: true)
        XCTAssertTrue(r.triggered, "重新布防后再次穿过再提醒")
        XCTAssertEqual(r.alert.triggerCount, 2)

        let below = PriceAlert(code: "00700", name: "腾讯控股", market: .hk,
                               direction: "低于", targetPrice: 400)
        XCTAssertTrue(PriceAlertEngine.evaluate(
            alert: below, price: 399, freshAndTrusted: true).triggered)
        XCTAssertFalse(PriceAlertEngine.evaluate(
            alert: below, price: 401, freshAndTrusted: true).triggered)
    }

    func testPriceAlertStaleConflictOrDisabledNotTriggered() {
        let alert = PriceAlert(code: "600519", name: "贵州茅台",
                               direction: "高于", targetPrice: 1600)
        let stale = PriceAlertEngine.evaluate(alert: alert, price: 1700,
                                              freshAndTrusted: false)
        XCTAssertFalse(stale.triggered, "过期/冲突/时间未知不触发")
        XCTAssertTrue(stale.alert.armed, "不可信行情也不改变布防状态")
        var disabled = alert
        disabled.enabled = false
        XCTAssertFalse(PriceAlertEngine.evaluate(
            alert: disabled, price: 1700, freshAndTrusted: true).triggered,
            "关闭的提醒不触发")
    }

    // MARK: 备份兼容

    func testOldBackupWithoutHoldingsAndAlertsCompatible() throws {
        let json = """
        {"version":1,"exportedAt":"2026-12-31T00:00:00Z",
         "watchlist":[{"code":"510300","name":"沪深300ETF"}],
         "accounts":[{"id":"\(UUID().uuidString)","name":"我的模拟账户","cash":90000,
           "principal":100000,"positions":[],"trades":[]}],
         "reminders":[],"theme":"深蓝金"}
        """
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let payload = try dec.decode(BackupPayload.self, from: Data(json.utf8))
        XCTAssertNil(payload.holdings, "旧备份无持仓字段兼容")
        XCTAssertNil(payload.priceAlerts, "旧备份无价格提醒字段兼容")
        XCTAssertNil(AppViewModel.backupProblem(payload))

        // 新备份含持仓/价格提醒，往返不丢
        let fresh = BackupPayload(
            watchlist: [StockRef(code: "00700", name: "腾讯控股", market: .hk)],
            accounts: [PaperAccount(name: "我的模拟账户", cash: 1, principal: 1)],
            reminders: [], theme: "深蓝金",
            holdings: [Position(code: "00700", name: "腾讯控股",
                                shares: 200, cost: 400, market: .hk)],
            priceAlerts: [PriceAlert(code: "00700", name: "腾讯控股", market: .hk,
                                     direction: "低于", targetPrice: 380)])
        XCTAssertNil(AppViewModel.backupProblem(fresh))
        let back = try JSONDecoder().decode(
            BackupPayload.self, from: JSONEncoder().encode(fresh))
        XCTAssertEqual(back.holdings?.first?.shares, 200)
        XCTAssertEqual(back.holdings?.first?.market, .hk)
        XCTAssertEqual(back.priceAlerts?.first?.targetPrice, 380)
        XCTAssertEqual(back.priceAlerts?.first?.armed, true)

        // 备份里持仓/提醒非法拒绝导入
        var bad = fresh
        bad.holdings = [Position(code: "00700", name: "腾讯控股",
                                 shares: 0, cost: 400, market: .hk)]
        XCTAssertNotNil(AppViewModel.backupProblem(bad), "股数非法拒绝")
        bad.holdings = fresh.holdings
        bad.priceAlerts = [PriceAlert(code: "00700", name: "腾讯控股", market: .hk,
                                      direction: "等于", targetPrice: 380)]
        XCTAssertNotNil(AppViewModel.backupProblem(bad), "方向非法拒绝")
    }
}

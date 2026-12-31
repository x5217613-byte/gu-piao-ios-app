import XCTest
@testable import GuPiao

/// v1.5.0 新增用例：港股代码归一/规则费用/双源守卫、今日要点组装、
/// 公告解读不编造、旧备份兼容、历史相似走势（实验，无未来函数/样本不足/过期冲突不给/禁用词）。
/// 只测纯解析/纯函数，不打真实网络（港股源站字段口径仍须真机联网验证）。
@MainActor
final class HKAndDigestTests: XCTestCase {

    private func bj(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: text)!
    }

    private func hkQuote(price: Double, prev: Double, time: String,
                         source: String = "腾讯") -> Quote {
        var q = Quote(code: "00700", name: "腾讯控股", price: price,
                      changePct: (price - prev) / prev * 100,
                      prevClose: prev, volume: 1_000_000,
                      quoteTime: bj(time), fetchedAt: bj(time), source: source)
        q.open = price; q.high = price; q.low = price
        q.market = .hk
        return q
    }

    // MARK: 港股代码解析归一

    func testHKCodeParsingNormalizes() {
        for raw in ["00700", "700.HK", "HK00700", "hk700", "00700.HK", " 700.hk "] {
            let ref = StockCodeParser.ref(from: raw)
            XCTAssertEqual(ref?.code, "00700", raw)
            XCTAssertEqual(ref?.market, .hk, raw)
            XCTAssertEqual(ref?.id, "HK:00700", raw)
            XCTAssertEqual(ref?.displayCode, "00700.HK", raw)
        }
        XCTAssertEqual(StockCodeParser.ref(from: "510300")?.market, .a)
        XCTAssertEqual(StockCodeParser.ref(from: "sh510300")?.code, "510300")
        XCTAssertEqual(StockCodeParser.ref(from: "600519.SH")?.code, "600519")
        XCTAssertNil(StockCodeParser.ref(from: "700"), "纯短数字不猜市场")
        XCTAssertNil(StockCodeParser.ref(from: "腾讯控股"), "名称不走代码解析")
        XCTAssertEqual(StockCodeParser.knownHKByName("腾讯控股")?.code, "00700")
        XCTAssertEqual(StockCodeParser.knownHKByName("腾讯控股")?.market, .hk)
    }

    func testHKSearchRowsOpenHKAndRejectOthers() {
        let rows: [[String: Any]] = [
            ["Code": "00700", "Name": "腾讯控股", "Classify": "HKStock"],
            ["Code": "AAPL", "Name": "苹果", "Classify": "USStock"],
            ["Code": "600519", "Name": "贵州茅台", "Classify": "AStock"],
        ]
        let hk = QuoteService.parseSearchRows(rows, keyword: "腾讯控股")
        XCTAssertEqual(hk?.market, .hk)
        XCTAssertEqual(hk?.code, "00700")
        let a = QuoteService.parseSearchRows(rows, keyword: "贵州茅台")
        XCTAssertEqual(a?.market, .a)
        XCTAssertNil(QuoteService.parseSearchRows(rows, keyword: "苹果"),
                     "美股不进自选口径")
    }

    func testHKIdentityDistinctFromA() {
        let hk = StockRef(code: "00700", name: "腾讯控股", market: .hk)
        let a = StockRef(code: "000700", name: "某A股")
        XCTAssertNotEqual(hk.id, a.id)
        XCTAssertEqual(hk.marketPrefix, "hk")
        XCTAssertEqual(hk.secid, "116.00700")
        XCTAssertEqual(hk.market.badge, "港股 · HKD")
        XCTAssertTrue(StockCodeParser.isValid(code: "00700", market: .hk))
        XCTAssertFalse(StockCodeParser.isValid(code: "00700", market: .a))
        XCTAssertFalse(StockCodeParser.isValid(code: "510300", market: .hk))
    }

    // MARK: 港股规则/费用/时段

    func testHKRulesAndFeeEstimate() {
        XCTAssertEqual(MarketRules.lotSize(market: .hk), 100)
        XCTAssertTrue(MarketRules.lotNote(market: .hk).contains("100股"))
        XCTAssertTrue(MarketRules.lotNote(market: .hk).contains("真实每手可能不同"))
        XCTAssertTrue(StockMarket.hk.rulesNote.contains("无涨跌停"))
        XCTAssertTrue(StockMarket.hk.rulesNote.contains("T+0"))
        // 港股10万港元/边：佣金25 + 印花税100（双边）+ 征费等12.70
        // （证监会2.70+会财局0.15+港交所5.65+CCASS4.20）= 137.70，买卖同口径
        XCTAssertEqual(MarketRules.fee(amount: 100_000, buy: true, market: .hk, isETF: false),
                       137.70, accuracy: 1e-9)
        XCTAssertEqual(MarketRules.fee(amount: 100_000, buy: false, market: .hk, isETF: false),
                       137.70, accuracy: 1e-9)
        // 小额：佣金最低5港元 + 印花税0.1%向上取整至1港元 + 征费各计至仙0.01 = 6.01
        XCTAssertEqual(MarketRules.fee(amount: 100, buy: true, market: .hk, isETF: false),
                       6.01, accuracy: 1e-9)
        // 1500港元：佣金5 + 印花税1.5向上取整为2 + 征费0.18 = 7.18
        XCTAssertEqual(MarketRules.fee(amount: 1_500, buy: false, market: .hk, isETF: false),
                       7.18, accuracy: 1e-9)
        let note = MarketRules.feeNote(market: .hk)
        for needle in ["137.70", "向上取整", "证监会0.0027%", "会财局0.00015%",
                       "港交所0.00565%", "CCASS0.0042%", "计至仙"] {
            XCTAssertTrue(note.contains(needle), needle)
        }
        // 回测港股费率与统一口径折算一致（约0.138%/边，小额未逐笔模拟须注明）
        XCTAssertEqual(Backtester.feeRateHK, 0.00138, accuracy: 1e-12)
        XCTAssertTrue(Backtester.feeNoteHK.contains("0.138%"))
        XCTAssertTrue(Backtester.feeNoteHK.contains("137.70"))
        XCTAssertTrue(Backtester.feeNoteHK.contains("未逐笔模拟"))
        // A股口径不变
        XCTAssertEqual(MarketRules.fee(amount: 100_000, buy: false, market: .a, isETF: false),
                       76, accuracy: 1e-9)
    }

    func testHKTradingPhaseDiffersFromA() {
        // 15:30 港股还在交易，A股已收盘
        XCTAssertEqual(QuoteValidation.phase(now: bj("2026-12-31 15:30:00"), market: .hk), .trading)
        XCTAssertEqual(QuoteValidation.phase(now: bj("2026-12-31 15:30:00"), market: .a), .closed)
        XCTAssertEqual(QuoteValidation.phase(now: bj("2026-12-31 12:30:00"), market: .hk), .lunch)
        XCTAssertEqual(QuoteValidation.phase(now: bj("2026-12-31 11:45:00"), market: .hk), .trading)
    }

    func testHKQuoteParsingTencentAndSina() {
        let stock = StockRef(code: "00700", name: "腾讯控股", market: .hk)
        let tencentText = "v_hk00700=\"100~腾讯控股~00700~460.600~455.000~456.000~1234567~"
            + String(repeating: "0~", count: 23)
            + "2026/12/31 15:29:00~5.600~1.23~0\";"
        let t = QuoteService.parseTencentQuotes(tencentText, stocks: [stock],
                                                now: bj("2026-12-31 15:30:00"))
        XCTAssertEqual(t["HK:00700"]?.price ?? 0, 460.6, accuracy: 1e-9)
        XCTAssertEqual(t["HK:00700"]?.market, .hk)
        XCTAssertNotNil(t["HK:00700"]?.quoteTime)

        let sinaText = "var hq_str_hk00700=\"TENCENT,腾讯控股,456.000,455.000,462.000,"
            + "454.000,460.600,5.600,1.23,460.500,460.700,987654321,1234567,"
            + "0,0,0,0,2026-12-31,15:29:00\";"
        let s = QuoteService.parseSinaQuotes(sinaText, stocks: [stock],
                                             now: bj("2026-12-31 15:30:00"))
        XCTAssertEqual(s["HK:00700"]?.price ?? 0, 460.6, accuracy: 1e-9)
        XCTAssertEqual(s["HK:00700"]?.prevClose ?? 0, 455, accuracy: 1e-9)
        XCTAssertNotNil(s["HK:00700"]?.quoteTime)
        XCTAssertEqual(s["HK:00700"]?.open, 456)
        XCTAssertEqual(s["HK:00700"]?.high, 462)
        XCTAssertEqual(s["HK:00700"]?.low, 454)
    }

    func testHKQuoteValidationGuards() {
        let stock = StockRef(code: "00700", name: "腾讯控股", market: .hk)
        let now = bj("2026-12-31 15:30:00")
        let t = hkQuote(price: 460.6, prev: 455, time: "2026-12-31 15:29:00")
        let s = hkQuote(price: 460.7, prev: 455, time: "2026-12-31 15:29:30", source: "新浪")
        let merged = QuoteValidation.merge(stock: stock, tencent: t, sina: s,
                                           eastmoneyDiagnostic: nil, now: now)
        XCTAssertEqual(merged?.trusted, true, "港股双源一致且新鲜可触发")
        XCTAssertTrue(QuoteValidation.canTrigger(merged, now: now))

        // 双源冲突不触发
        let conflict = hkQuote(price: 470, prev: 455, time: "2026-12-31 15:29:30", source: "新浪")
        let conflicted = QuoteValidation.merge(stock: stock, tencent: t, sina: conflict,
                                               eastmoneyDiagnostic: nil, now: now)
        XCTAssertEqual(conflicted?.trusted, false)
        XCTAssertFalse(QuoteValidation.canTrigger(conflicted, now: now))

        // 时间未知不触发；市场对不上不触发
        var noTime = t; noTime.quoteTime = nil
        XCTAssertNotNil(QuoteValidation.problem(noTime, now: now, expectedCode: "00700",
                                                expectedMarket: .hk))
        var wrongMarket = t; wrongMarket.market = .a
        XCTAssertNotNil(QuoteValidation.problem(wrongMarket, now: now, expectedCode: "00700",
                                                expectedMarket: .hk))
    }

    func testOCRParseHKCodes() {
        let parsed = WatchlistOCR.parse(
            lines: ["腾讯控股 00700", "美团-W 3690.HK", "沪深300ETF 510300", "现价 460.60"],
            existing: ["HK:00700"])
        let hk = parsed.found.filter { $0.market == .hk }
        XCTAssertEqual(Set(hk.map(\.code)), ["00700", "03690"])
        XCTAssertTrue(hk.first { $0.code == "00700" }?.already ?? false)
        XCTAssertTrue(parsed.found.contains { $0.market == .a && $0.code == "510300" })
    }

    // MARK: 今日要点组装

    func testTodayDigestSectionsCompleteAndHonest() {
        var input = TodayDigestInput()
        input.marketNote = "大盘偏强：510300 在60日均线之上，策略正常跟随趋势"
        input.turnoverYi = 12000
        input.upCount = 3000; input.downCount = 2000; input.flatCount = 100
        input.limitUp = 80; input.limitDown = 5; input.poolDate = "2026-12-31"
        input.topBoards = [BoardItem(name: "银行", changePct: 1.25, amountYi: 500, leader: "招商银行")]
        input.indices = [Quote(code: "int_sp500", name: "标普500", price: 6000, changePct: 0.18)]
        input.signals = [DigestSignalLine(name: "腾讯控股", displayCode: "00700.HK",
                                          marketBadge: "港股 · HKD", action: "不动",
                                          reason: "趋势偏强，继续拿着观察", priceText: "460.60港元",
                                          trendText: "趋势偏强。依据：收盘价在20日均线之上。")]
        input.accounts = [DigestAccountLine(name: "我的模拟账户", valueText: "101,000元",
                                            pnlText: "赚 1,000元（+1.00%）", positionsText: "持有 腾讯控股（港股 · HKD）100股")]
        input.totalPnlText = "总值 101,000元，赚 1,000元（+1.00%）"
        input.unreadReminders = ["重要公告：某公司发了股东减持公告"]
        input.nextEvents = [CalendarItem(date: "2027-01-09", title: "预计公布 CPI/PPI", kind: "数据")]
        input.sourceText = "腾讯+新浪双源一致 1只"
        input.quoteTimeText = "15:29:00"; input.fetchedText = "15:30:00"

        let conclusion = TodayDigest.conclusion(input)
        XCTAssertTrue(conclusion.contains("大盘偏强"))
        XCTAssertTrue(conclusion.contains("查看依据"))
        XCTAssertLessThanOrEqual(TodayDigest.headlines(input).count, 3,
                                 "今日要点默认最多3条")
        let sections = TodayDigest.sections(input)
        XCTAssertEqual(sections.map(\.title),
                       ["大盘与情绪", "领涨板块", "外围市场", "自选每只信号原因",
                        "模拟每户盈亏", "重要提醒", "最近大事", "来源与时间"])
        let all = sections.flatMap(\.lines).joined(separator: "\n")
        for needle in ["两市成交额", "上涨3000家", "涨停80家", "银行", "标普500",
                       "腾讯控股", "460.60港元", "趋势偏强", "我的模拟账户",
                       "重要公告", "CPI/PPI", "腾讯+新浪", "许可未确认"] {
            XCTAssertTrue(all.contains(needle), needle)
        }
    }

    func testTodayDigestMissingDataLabelledNotFabricated() {
        let sections = TodayDigest.sections(TodayDigestInput())
        let all = sections.flatMap(\.lines).joined(separator: "\n")
        XCTAssertTrue(all.contains("两市成交额拉取失败"))
        XCTAssertTrue(all.contains("涨跌家数拉取失败"))
        XCTAssertTrue(all.contains("涨跌停家数拉取失败"))
        XCTAssertTrue(all.contains("领涨板块拉取失败"))
        XCTAssertTrue(all.contains("外围市场拉取失败"))
        XCTAssertTrue(all.contains("还没有模拟账户（暂无）"), "空与失败分开写")
    }

    func testParseBreadthRequiresBothMarkets() {
        let root: [String: Any] = ["data": ["diff": [
            ["f12": "000001", "f104": 1500, "f105": 800, "f106": 50],
            ["f12": "399001", "f104": 1600, "f105": 900, "f106": 60],
        ]]]
        let breadth = QuoteService.parseBreadth(root)
        XCTAssertEqual(breadth?.up, 3100)
        XCTAssertEqual(breadth?.down, 1700)
        XCTAssertEqual(breadth?.flat, 110)
        let one: [String: Any] = ["data": ["diff": [["f104": 1, "f105": 2, "f106": 3]]]]
        XCTAssertNil(QuoteService.parseBreadth(one), "单市不冒充两市")
    }

    func testHeadlinesMaxThreeAbnormalFirstWithTimeAndLimitation() {
        var input = TodayDigestInput()
        input.marketNote = "大盘偏强：510300 在60日均线之上"
        input.signals = [DigestSignalLine(
            name: "某股", displayCode: "600519", marketBadge: "A股 · CNY",
            action: "要买", reason: "上穿", priceText: "10元",
            trendText: "样本只有3个（样本<20），不给占比")]
        input.totalPnlText = "总值 101,000元，赚 1,000元"
        input.staleNote = "有行情过期：暂停新信号和模拟成交"
        input.signalProblem = "信号暂算不出：某股（日K取不到），下拉重试"
        input.unreadReminders = ["数据冲突：某股双源不一致，已暂停信号",
                                 "普通提醒：看看快讯", "价格提醒：某股已高于你设的价"]
        input.quoteTimeText = "15:29:00"; input.fetchedText = "15:30:00"

        let headlines = TodayDigest.headlines(input)
        XCTAssertEqual(headlines.count, 3, "默认最多3条")
        XCTAssertTrue(headlines[0].isAbnormal, "异常/待处理排最前")
        XCTAssertTrue(headlines.allSatisfy { $0.timeText.contains("15:29:00") },
                      "每条带时间")
        // 异常占满时普通结论进依据；无异常时样本不足限制跟信号结论同显
        input.staleNote = nil; input.signalProblem = nil; input.unreadReminders = []
        let calm = TodayDigest.headlines(input)
        XCTAssertLessThanOrEqual(calm.count, 3)
        XCTAssertTrue(calm.contains { $0.limitation?.contains("样本<20") ?? false },
                      "样本不足限制不折叠")
        XCTAssertTrue(calm.contains { $0.limitation?.contains("不给占比") ?? false })
    }

    func testHomeRemindersOnlyAbnormalMaxThree() {
        var input = TodayDigestInput()
        input.unreadReminders = ["普通提醒一", "数据过期：A已暂停触发",
                                 "普通提醒二", "价格提醒：B已低于你设的价",
                                 "重要公告：C发了减持公告", "数据冲突：D双源不一致"]
        let home = TodayDigest.homeReminders(input)
        XCTAssertEqual(home.count, 3, "首页提醒最多3条")
        XCTAssertTrue(home.allSatisfy(TodayDigest.isAbnormalReminder),
                      "只有异常/待处理才上首页")
        input.unreadReminders = ["普通提醒一", "普通提醒二"]
        XCTAssertTrue(TodayDigest.homeReminders(input).isEmpty,
                      "普通未读不上首页，只进提醒中心")
    }

    // MARK: 公告解读不编造

    func testAnnouncementReadingExtractsOnlyWhatWritten() {
        let withAmount = AnnouncementInterpreter.read(
            title: "关于回购股份的公告：拟回购金额不低于1.2亿元，期限至2027年6月30日",
            body: nil, stockName: "某公司", date: "2026-12-31")
        XCTAssertTrue(withAmount.oneLine.contains("股份回购"))
        XCTAssertTrue(withAmount.amountsDates.contains("1.2亿元"))
        XCTAssertTrue(withAmount.amountsDates.contains("2027年6月30日"))
        XCTAssertTrue(withAmount.basis.contains("只按标题"))

        let noAmount = AnnouncementInterpreter.read(
            title: "关于召开股东大会的通知", body: nil, stockName: "某公司")
        XCTAssertTrue(noAmount.amountsDates.contains("没写具体金额"))
        XCTAssertFalse(noAmount.amountsDates.contains("亿元"), "不能编造金额")
        XCTAssertFalse(noAmount.important)

        let reduce = AnnouncementInterpreter.read(
            title: "股东减持股份计划公告", body: nil, stockName: "某公司")
        XCTAssertTrue(reduce.important, "重要公告进提醒")
        XCTAssertTrue(reduce.impact.contains("不必然下跌"))
    }

    func testAnnouncementRowsKeepOriginalLink() {
        let rows: [[String: Any]] = [[
            "title": "年度报告", "notice_date": "2026-12-31 00:00:00",
            "art_code": "AN202612310001",
        ], [
            "title": "无链接公告", "notice_date": "2026-12-30",
        ]]
        let stock = StockRef(code: "600519", name: "贵州茅台")
        let items = QuoteService.parseAnnouncementRows(rows, stock: stock)
        XCTAssertTrue(items[0].url.contains("600519"))
        XCTAssertTrue(items[0].url.contains("AN202612310001"))
        XCTAssertEqual(items[1].url, "", "没给链接不编造")
    }

    // MARK: 旧备份兼容

    func testOldBackupJSONDefaultsToA() throws {
        let json = """
        {"version":1,"exportedAt":"2026-12-31T00:00:00Z",
         "watchlist":[{"code":"510300","name":"沪深300ETF"}],
         "accounts":[{"id":"\(UUID().uuidString)","name":"我的模拟账户","cash":90000,
           "principal":100000,
           "positions":[{"code":"510300","name":"沪深300ETF","shares":1000,"cost":4.0}],
           "trades":[]}],
         "reminders":[],"theme":"深蓝金"}
        """
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let payload = try dec.decode(BackupPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.watchlist.first?.market, .a, "旧JSON无市场字段默认A股")
        XCTAssertEqual(payload.accounts.first?.positions.first?.market, .a)
        XCTAssertEqual(payload.accounts.first?.cash, 90000)
        XCTAssertNil(AppViewModel.backupProblem(payload))
    }

    func testHKBackupRoundTripAndValidation() throws {
        var payload = BackupPayload(
            watchlist: [StockRef(code: "00700", name: "腾讯控股", market: .hk),
                        StockRef(code: "000700", name: "某A股")],
            accounts: [PaperAccount(name: "我的模拟账户", cash: 50_000, principal: 100_000,
                                    positions: [Position(code: "00700", name: "腾讯控股",
                                                         shares: 100, cost: 460, market: .hk)])],
            reminders: [], theme: "深蓝金")
        XCTAssertNil(AppViewModel.backupProblem(payload),
                     "同号不同市场不算重复")
        let data = try JSONEncoder().encode(payload)
        let back = try JSONDecoder().decode(BackupPayload.self, from: data)
        XCTAssertEqual(back.watchlist.first?.market, .hk)
        XCTAssertEqual(back.accounts.first?.positions.first?.market, .hk)

        payload.watchlist.append(StockRef(code: "00700", name: "腾讯控股", market: .hk))
        XCTAssertNotNil(AppViewModel.backupProblem(payload), "同市场同代码重复拒绝")
        payload.watchlist = [StockRef(code: "00700", name: "错标市场")]
        XCTAssertNotNil(AppViewModel.backupProblem(payload), "5位代码标A股拒绝")
    }

    // MARK: 历史相似走势（实验）

    private func risingCloses(_ n: Int) -> [Double] {
        (0..<n).map { 100 + Double($0) * 0.5 }
    }

    func testTrendProbabilityHistoricalStats() {
        let trend = TrendProbability.assess(closes: risingCloses(120), asOf: "2026-12-31")
        XCTAssertEqual(trend?.bias, "偏强")
        XCTAssertGreaterThanOrEqual(trend?.sampleCount ?? 0, TrendProbability.minSamples)
        XCTAssertEqual(trend?.upPct ?? 0, 100, accuracy: 1e-9,
                       "单调上涨序列类似样本后续5日全涨")
        XCTAssertEqual(trend?.downPct ?? -1, 0, accuracy: 1e-9)
        XCTAssertNotNil(trend?.worstAdversePct)
        XCTAssertTrue(trend?.invalidation.contains("失效") ?? false)
        XCTAssertTrue(trend?.summaryText.contains("历史相似走势（实验）") ?? false)
        XCTAssertTrue(trend?.summaryText.contains("之后5个交易日") ?? false)
        XCTAssertTrue(trend?.summaryText.contains("样本") ?? false)
        XCTAssertTrue(trend?.headlineText.contains("样本") ?? false)
        XCTAssertTrue(trend?.headlineText.contains("之后5个交易日") ?? false)
    }

    func testTrendNoFutureFunctionPrefixInvariant() {
        // 同一段历史前缀，后面接什么数据都不影响对该前缀时点的评估：
        // 样本状态只用当时以前数据、当前日不计入样本。
        let base = risingCloses(80)
        let wildTail = base + (0..<40).map { _ in 1.0 }
        let a = TrendProbability.assess(closes: base)
        let b = TrendProbability.assess(closes: Array(wildTail.prefix(80)))
        XCTAssertEqual(a?.sampleCount, b?.sampleCount)
        XCTAssertEqual(a?.upPct, b?.upPct)
        XCTAssertEqual(a?.bias, b?.bias)
        // 样本数上界：可用历史日 = 总根数 - 起始20 - 未来窗口5，当前日不算样本
        XCTAssertLessThanOrEqual(a?.sampleCount ?? .max, 80 - 20 - TrendProbability.horizonDays)
    }

    func testTrendInsufficientSamplesNoProbability() {
        let trend = TrendProbability.assess(closes: risingCloses(35))
        XCTAssertNotNil(trend)
        XCTAssertNil(trend?.upPct, "样本不足不给占比")
        XCTAssertNil(trend?.downPct)
        XCTAssertTrue(trend?.blockedReason?.contains("样本<20") ?? false)
        XCTAssertTrue(trend?.summaryText.contains("不给占比") ?? false)
        XCTAssertTrue(trend?.headlineText.contains("不给占比") ?? false,
                      "样本不足限制默认同显不折叠")
    }

    func testTrendBlockedWhenStaleConflictOrCache() {
        let now = bj("2026-12-31 10:00:00")
        var stale = hkQuote(price: 460, prev: 455, time: "2026-12-31 09:00:00")
        stale.fetchedAt = now
        XCTAssertNotNil(TrendProbability.blockReason(quote: stale, now: now),
                        "过期不给占比")
        var conflict = hkQuote(price: 460, prev: 455, time: "2026-12-31 09:59:00")
        conflict.crossNote = "双源冲突：腾讯460/新浪470，暂停信号和模拟成交"
        conflict.trusted = false
        XCTAssertNotNil(TrendProbability.blockReason(quote: conflict, now: now),
                        "冲突不给占比")
        var cache = hkQuote(price: 460, prev: 455, time: "2026-12-31 09:59:00")
        cache.fromCache = true
        XCTAssertNotNil(TrendProbability.blockReason(quote: cache, now: now),
                        "缓存不给占比")
        XCTAssertNotNil(TrendProbability.blockReason(quote: nil, now: now))

        let blocked = TrendProbability.assess(
            closes: risingCloses(120),
            blockedReason: TrendProbability.blockReason(quote: conflict, now: now))
        XCTAssertNil(blocked?.upPct, "冲突时即使样本足也不给占比")
        XCTAssertTrue(blocked?.summaryText.contains("冲突") ?? false)
    }

    func testNoBannedWordingAnywhere() {
        let banned = ["必涨", "必跌", "目标价", "保证收益", "稳赚", "包赚"]
        var texts: [String] = []
        if let trend = TrendProbability.assess(closes: risingCloses(120)) {
            texts.append(trend.summaryText)
        }
        if let trend = TrendProbability.assess(closes: risingCloses(35)) {
            texts.append(trend.summaryText)
        }
        texts.append(TodayDigest.conclusion(TodayDigestInput()))
        texts += TodayDigest.sections(TodayDigestInput()).flatMap(\.lines)
        let reading = AnnouncementInterpreter.read(
            title: "股东减持股份计划公告", body: nil, stockName: "某公司")
        texts += [reading.oneLine, reading.what, reading.impact, reading.risk, reading.basis]
        for text in texts {
            for word in banned {
                XCTAssertFalse(text.contains(word), "文案含禁用词 \(word)：\(text)")
            }
        }
    }
}

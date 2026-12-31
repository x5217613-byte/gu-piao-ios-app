import XCTest
@testable import GuPiao

/// v1.4.2 专题解析器用例：国际/成交额/板块改新浪与空间同口径，
/// 数据中心补 source/client、涨停池北京时间、估值/ROE、备份校验与模拟费用。
/// 只测纯解析/纯函数，不打真实网络（真机联网仍须覆盖安装后验证）。
@MainActor
final class TopicParserTests: XCTestCase {

    private func bj(_ text: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: text)!
    }

    func testParseSinaVarsSkipsEmpty() {
        let text = #"var hq_str_int_sp500="标普500,6000.5,10.5,0.18";var hq_str_empty="";"#
        let vars = QuoteService.parseSinaVars(text)
        XCTAssertEqual(vars["int_sp500"]?[1], "6000.5")
        XCTAssertNil(vars["empty"])
    }

    func testParseSinaIndicesKindsAndDollarNoFabricatedPct() {
        let text = """
        var hq_str_int_sp500="标普500,6000.5,10.5,0.18";
        var hq_str_DINIW="14:35:00,106.25,106.20,106.30";
        var hq_str_fx_susdcnh="14:35:00,7.2500,7.2400,7.2600,7.2300,7.2700,0,0,0,0,0.14";
        var hq_str_hf_GC="2650.5,0,0,0,0,0,14:35:00,0,2600.0";
        var hq_str_hf_CL="0,0,0,0,0,0,14:35:00,0,70.0";
        """
        let out = QuoteService.parseSinaIndices(text, fetchedAt: bj("2026-12-31 14:36:00"))
        let byCode = Dictionary(uniqueKeysWithValues: out.map { ($0.code, $0) })
        XCTAssertEqual(byCode["int_sp500"]?.price ?? 0, 6000.5, accuracy: 1e-9)
        XCTAssertEqual(byCode["int_sp500"]?.changePct ?? 0, 0.18, accuracy: 1e-9)
        XCTAssertEqual(byCode["DINIW"]?.price ?? 0, 106.25, accuracy: 1e-9)
        XCTAssertTrue(byCode["DINIW"]?.crossNote.contains("涨跌幅暂无") ?? false)
        XCTAssertFalse(byCode["DINIW"]?.changeKnown ?? true)
        XCTAssertTrue(byCode["int_sp500"]?.changeKnown ?? false)
        XCTAssertEqual(byCode["fx_susdcnh"]?.changePct ?? 0, 0.14, accuracy: 1e-9)
        XCTAssertEqual(byCode["hf_GC"]?.changePct ?? 0, (2650.5 - 2600) / 2600 * 100,
                       accuracy: 1e-9)
        XCTAssertNil(byCode["hf_CL"], "现价为0的专题行不展示")
        XCTAssertTrue(out.allSatisfy { $0.source == "新浪专题" && !$0.trusted })
    }

    func testParseSinaTurnoverRequiresBothMarkets() {
        let both = """
        var hq_str_s_sh000001="上证指数,3400,10,0.3,100000,123456789";
        var hq_str_s_sz399001="深证成指,10500,20,0.2,90000,98765432";
        """
        // 成交额单位万元 -> 亿元：(123456789+98765432)/10000
        XCTAssertEqual(QuoteService.parseSinaTurnoverYi(both) ?? 0, 22222.2221, accuracy: 1e-6)
        let onlySh = #"var hq_str_s_sh000001="上证指数,3400,10,0.3,100000,123456789";"#
        XCTAssertNil(QuoteService.parseSinaTurnoverYi(onlySh), "单市不冒充两市")
    }

    func testParseTencentTurnoverFallbackRequiresBothMarkets() {
        // 腾讯指数 v_sh000001 字段37=成交额(万元)；构造 38 字段行
        func line(_ key: String, _ wan: String) -> String {
            var f = Array(repeating: "0", count: 38)
            f[1] = "指数"; f[37] = wan
            return "v_\(key)=\"" + f.joined(separator: "~") + "\";"
        }
        let both = line("sh000001", "60412151") + line("sz399001", "70526046")
        XCTAssertEqual(QuoteService.parseTencentTurnoverYi(both) ?? 0,
                       (60412151 + 70526046) / 10000, accuracy: 1e-6)
        XCTAssertNil(QuoteService.parseTencentTurnoverYi(line("sh000001", "60412151")),
                     "单市不冒充两市")
        XCTAssertNil(QuoteService.parseTencentTurnoverYi(line("sh000001", "0")
                     + line("sz399001", "70526046")), "成交额为0视为取不到")
    }

    func testBreadthHostsPreferNumberedNodes() {
        // push2 主节点实测 502，编号节点优先、主节点兜底
        XCTAssertEqual(QuoteService.breadthHosts.first, "82.push2.eastmoney.com")
        XCTAssertEqual(QuoteService.breadthHosts.last, "push2.eastmoney.com")
    }

    func testShortAbnormalOneLineAndDetailFolded() {
        let long = "贵州茅台双源都不可用（腾讯无数据；新浪无数据），显示价仅供参考，暂停信号和模拟成交；东财第三源仅诊断：1568.00"
        let short = TodayDigest.shortAbnormal(long)
        XCTAssertTrue(short.count <= 42)
        XCTAssertTrue(short.contains("暂停信号和模拟成交"))
        var input = TodayDigestInput()
        input.abnormalNotes = [long]
        let headlines = TodayDigest.headlines(input)
        XCTAssertEqual(headlines.first?.text, short)
        XCTAssertEqual(headlines.first?.detail, long)
        XCTAssertTrue(TodayDigest.sections(input).contains {
            $0.title == "异常详情" && $0.lines.contains(long)
        }, "长细节折进查看依据")
    }

    func testParseBatchQuotesStocksAndETF() {
        // 真机回归：批量里 ETF 与个股行都要解析出来（前缀 sh600519/sz000001/sh510300）
        let stocks = [StockRef.infer(code: "510300"), StockRef.infer(code: "600519"),
                      StockRef.infer(code: "000001")]
        func tLine(_ key: String, _ code: String, _ price: String) -> String {
            var f = Array(repeating: "0", count: 40)
            f[1] = "名称"; f[2] = code; f[3] = price; f[4] = price; f[6] = "1000"
            f[30] = "20261231161459"; f[32] = "0"
            return "v_\(key)=\"" + f.joined(separator: "~") + "\";"
        }
        let tText = tLine("sh510300", "510300", "4.067")
            + tLine("sh600519", "600519", "1568.00") + tLine("sz000001", "000001", "12.14")
        let t = QuoteService.parseTencentQuotes(tText, stocks: stocks, now: bj("2026-12-31 16:38:00"))
        XCTAssertEqual(t.count, 3)
        XCTAssertEqual(t["A:600519"]?.price ?? 0, 1568, accuracy: 1e-9)
        func sLine(_ key: String, _ price: String) -> String {
            var f = Array(repeating: "0", count: 33)
            f[0] = "名称"; f[2] = price; f[3] = price; f[8] = "100000"
            f[30] = "2026-12-31"; f[31] = "15:34:58"
            return "var hq_str_\(key)=\"" + f.joined(separator: ",") + "\";"
        }
        let sText = sLine("sh510300", "4.067") + sLine("sh600519", "1568.000")
            + sLine("sz000001", "12.140")
        let sina = QuoteService.parseSinaQuotes(sText, stocks: stocks, now: bj("2026-12-31 16:38:00"))
        XCTAssertEqual(sina.count, 3)
        XCTAssertEqual(sina["A:000001"]?.price ?? 0, 12.14, accuracy: 1e-9)
    }

    func testParseSinaBoardsSortedAmountNotInflow() {
        let text = #"var S_Finance_bankuai_sinaindustry = {"new_a":"a,银行,10,0,0,1.25,0,50000000000,0,2.5,0,0,招商银行","new_b":"b,半导体,10,0,0,-2.50,0,80000000000,0,1.0,0,0,中芯国际","new_c":"c,坏行,10"};"#
        let rows = QuoteService.parseSinaBoards(text)
        XCTAssertEqual(rows.map(\.name), ["银行", "半导体"])
        XCTAssertEqual(rows.first?.amountYi ?? 0, 500, accuracy: 1e-9)
        XCTAssertEqual(rows.first?.leader, "招商银行")
        XCTAssertEqual(rows.last?.changePct ?? 0, -2.5, accuracy: 1e-9)
    }

    func testDatacenterURLHasSourceClientAndEncodedFilter() {
        let url = QuoteService.datacenterURLString(
            host: "datacenter-web.eastmoney.com",
            reportName: "RPTA_RZRQ_LSHJ", columns: "DIM_DATE,RZYE",
            filter: "(FREE_DATE>='2026-12-31')",
            sortColumns: "DIM_DATE", sortTypes: "-1", pageSize: 1) ?? ""
        XCTAssertTrue(url.contains("source=WEB"))
        XCTAssertTrue(url.contains("client=WEB"))
        XCTAssertTrue(url.contains("pageNumber=1"))
        XCTAssertTrue(url.contains("reportName=RPTA_RZRQ_LSHJ"))
        XCTAssertFalse(url.contains("'"), "filter 引号须百分号编码")
    }

    func testParseDatacenterRowsDistinguishesFailure() {
        XCTAssertNil(QuoteService.parseDatacenterRows(["success": false]))
        XCTAssertNil(QuoteService.parseDatacenterRows(["success": true]))
        let ok = QuoteService.parseDatacenterRows(
            ["success": true, "result": ["data": [["RZYE": 123]]]])
        XCTAssertEqual(ok?.count, 1)
        let empty = QuoteService.parseDatacenterRows(
            ["success": true, "result": ["data": [[String: Any]]()]])
        XCTAssertEqual(empty?.count, 0)
    }

    func testBeijingDayStringIgnoresDeviceTimezone() {
        // 北京时间 2027-01-01 00:30（UTC 仍是 2026-12-31），涨停池日期须按北京算
        let now = bj("2027-01-01 00:30:00")
        XCTAssertEqual(QuoteService.beijingDayString(now: now), "20270101")
        XCTAssertEqual(QuoteService.beijingDayString(offsetDays: -1, now: now), "20261231")
        XCTAssertEqual(QuoteService.beijingDayString(now: now, format: "yyyy-MM-dd"),
                       "2027-01-01")
    }

    func testParseLimitPoolCount() {
        XCTAssertEqual(QuoteService.parseLimitPoolCount(["data": ["tc": 88]]), 88)
        XCTAssertEqual(QuoteService.parseLimitPoolCount(
            ["data": ["pool": [["c": "1"], ["c": "2"]]]]), 2)
        XCTAssertNil(QuoteService.parseLimitPoolCount(["data": [String: Any]()]))
        XCTAssertNil(QuoteService.parseLimitPoolCount([:]))
    }

    func testParseFundamentalsLatestValuationAndRoeTTM() {
        let vRows: [[String: Any]] = [
            ["SECURITY_CODE": "600519", "TRADE_DATE": "2026-12-30", "PE_TTM": 25.0, "PB_MRQ": 8.0],
            ["SECURITY_CODE": "600519", "TRADE_DATE": "2026-12-31", "PE_TTM": 24.5, "PB_MRQ": 7.9],
            ["SECURITY_CODE": "000001", "TRADE_DATE": "2026-12-31", "PE_TTM": 5.0, "PB_MRQ": 0.6],
        ]
        let fRows: [[String: Any]] = [
            ["SECUCODE": "600519.SH", "REPORT_DATE": "2026-09-30", "ROEJQ": 24.0],
            ["SECUCODE": "600519.SH", "REPORT_DATE": "2025-12-31", "ROEJQ": 30.0],
            ["SECUCODE": "600519.SH", "REPORT_DATE": "2025-09-30", "ROEJQ": 23.0],
        ]
        let out = QuoteService.parseFundamentals(valuationRows: vRows, financeRows: fRows,
                                                 code: "600519", secucode: "600519.SH")
        XCTAssertEqual(out.pe ?? 0, 24.5, accuracy: 1e-9)
        XCTAssertEqual(out.pb ?? 0, 7.9, accuracy: 1e-9)
        XCTAssertEqual(out.roe ?? 0, 24 + 30 - 23, accuracy: 1e-9)
    }

    func testSecucodeAndETF() {
        XCTAssertEqual(QuoteService.secucode(for: "600519"), "600519.SH")
        XCTAssertEqual(QuoteService.secucode(for: "000001"), "000001.SZ")
        XCTAssertEqual(QuoteService.secucode(for: "830799"), "830799.BJ")
        XCTAssertNil(QuoteService.secucode(for: "510300"))
        XCTAssertTrue(QuoteService.isETFCode("510300"))
        XCTAssertTrue(QuoteService.isETFCode("159915"))
        XCTAssertFalse(QuoteService.isETFCode("600519"))
    }

    func testParseBillboardAndLiftRows() {
        let bill = QuoteService.parseBillboardRows([
            ["SECURITY_CODE": "600519", "SECURITY_NAME_ABBR": "贵州茅台",
             "TRADE_DATE": "2026-12-31 00:00:00", "EXPLANATION": "日涨幅偏离",
             "BILLBOARD_NET_AMT": 100_000_000],
            ["SECURITY_CODE": "000001", "SECURITY_NAME_ABBR": "平安银行",
             "TRADE_DATE": "2026-12-31 00:00:00", "EXPLANATION": "日振幅",
             "BILLBOARD_NET_AMT": 300_000_000],
            ["SECURITY_CODE": "000002", "SECURITY_NAME_ABBR": "旧数据",
             "TRADE_DATE": "2026-12-30 00:00:00", "EXPLANATION": "旧",
             "BILLBOARD_NET_AMT": 999_000_000],
        ])
        XCTAssertEqual(bill.map(\.code), ["000001", "600519"], "只留最近交易日并按净买入降序")
        // 同股多原因合并：原因去重拼接，净额取绝对值最大一条、不相加
        let merged = QuoteService.parseBillboardRows([
            ["SECURITY_CODE": "000938", "SECURITY_NAME_ABBR": "紫光股份",
             "TRADE_DATE": "2026-12-31", "EXPLANATION": "三日涨幅偏离20%",
             "BILLBOARD_NET_AMT": 1_000_000_000],
            ["SECURITY_CODE": "000938", "SECURITY_NAME_ABBR": "紫光股份",
             "TRADE_DATE": "2026-12-31", "EXPLANATION": "日涨幅偏离7%",
             "BILLBOARD_NET_AMT": 600_000_000],
            ["SECURITY_CODE": "000938", "SECURITY_NAME_ABBR": "紫光股份",
             "TRADE_DATE": "2026-12-31", "EXPLANATION": "日涨幅偏离7%",
             "BILLBOARD_NET_AMT": 600_000_000],
        ])
        XCTAssertEqual(merged.count, 1, "同股只留一条")
        XCTAssertEqual(merged.first?.netAmt ?? 0, 1_000_000_000, accuracy: 1,
                       "净额取最大一条，不相加成16亿")
        XCTAssertEqual(merged.first?.reason, "三日涨幅偏离20%；日涨幅偏离7%")
        // 数据中心旧版备用 URL 与板块备用节点齐备
        let legacy = QuoteService.datacenterLegacyURLString(
            host: "datacenter.eastmoney.com", reportName: "RPT_LIFT_STAGE",
            columns: "SECURITY_CODE,FREE_DATE", filter: "(FREE_DATE>='2026-12-31')",
            sortColumns: "FREE_DATE,LIFT_MARKET_CAP", sortTypes: "1,-1", pageSize: 200)
        XCTAssertTrue(legacy?.contains("/api/data/get?type=RPT_LIFT_STAGE") ?? false)
        XCTAssertTrue(legacy?.contains("st=FREE_DATE") ?? false)
        XCTAssertEqual(QuoteService.boardURLs.count, 4)
        XCTAssertTrue(QuoteService.boardURLs.contains { $0.contains("money.finance.sina.com.cn") })
        let lift = QuoteService.parseLiftRows([
            ["SECURITY_NAME_ABBR": "甲公司", "FREE_DATE": "2027-01-05", "LIFT_MARKET_CAP": 200_000],
            ["SECURITY_NAME_ABBR": "乙公司", "FREE_DATE": "2027-01-05", "LIFT_MARKET_CAP": 100_000],
            ["SECURITY_NAME_ABBR": "丙公司", "FREE_DATE": "2027-01-06", "LIFT_MARKET_CAP": 50_000],
        ])
        XCTAssertEqual(lift.count, 2, "同日解禁只留一条")
        XCTAssertTrue(lift.first?.title.contains("20亿") ?? false)
    }

    func testMacroCalendarBeijingAndNoDuplicateCPI() {
        let items = QuoteService.macroCalendar(now: bj("2026-12-31 14:00:00"))
        let keys = items.map { $0.date + $0.title }
        XCTAssertEqual(Set(keys).count, keys.count, "日历不重复")
        XCTAssertTrue(items.contains { $0.date == "2027-01-09" && $0.title.contains("CPI/PPI") })
        XCTAssertFalse(items.contains { $0.date == "2027-01-10" && $0.title.contains("CPI/PPI") })
        XCTAssertTrue(items.allSatisfy { $0.date >= "2026-12-31" })
    }

    func testBackupValidationRejectsDangerousPayloads() {
        let ok = BackupPayload(watchlist: [StockRef(code: "510300", name: "沪深300ETF")],
                               accounts: [PaperAccount(name: "我的模拟账户",
                                                       cash: 100_000, principal: 100_000)],
                               reminders: [], theme: "深蓝金")
        XCTAssertNil(AppViewModel.backupProblem(ok))
        var noAccount = ok; noAccount.accounts = []
        XCTAssertNotNil(AppViewModel.backupProblem(noAccount))
        var dupName = ok
        dupName.accounts.append(PaperAccount(name: "我的模拟账户",
                                             cash: 100_000, principal: 100_000))
        XCTAssertNotNil(AppViewModel.backupProblem(dupName))
        var badCode = ok; badCode.watchlist = [StockRef(code: "123456", name: "假")]
        XCTAssertNotNil(AppViewModel.backupProblem(badCode))
        var future = ok; future.version = 2
        XCTAssertNotNil(AppViewModel.backupProblem(future))
    }

    func testTradeFeeMatchesSpacePaperFees() {
        // 10万元股票买入：佣金25 + 过户费1 = 26；卖出再加印花税50 = 76
        XCTAssertEqual(AppViewModel.tradeFee(amount: 100_000, buy: true, isETF: false),
                       26, accuracy: 1e-9)
        XCTAssertEqual(AppViewModel.tradeFee(amount: 100_000, buy: false, isETF: false),
                       76, accuracy: 1e-9)
        // ETF 卖出免印花税与过户费；小额佣金最低5元
        XCTAssertEqual(AppViewModel.tradeFee(amount: 100_000, buy: false, isETF: true),
                       25, accuracy: 1e-9)
        XCTAssertEqual(AppViewModel.tradeFee(amount: 1_000, buy: true, isETF: false),
                       5.01, accuracy: 1e-9)
    }
}

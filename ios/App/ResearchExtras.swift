import Foundation

// MARK: - A 历史交叉校验（同口径逻辑；第二源未接通时如实标注，不编造已校验）
// BaoStock/Tushare 在 App 内无直连（需服务端/令牌）；腾讯K线公开接口本机实测被
// WAF 拦截、新浪K线无响应，未实测通过前不接为第二源。逻辑先行：将来第二源
// 接入后按同一阈值（max(0.01, 较低价×0.1%)，与报价双源一致）判冲突，
// 冲突即降级/暂停触发，来源与日期同显。

struct HistoryCrossCheckResult {
    var comparedDays: Int = 0
    var conflictDates: [String] = []
    var primarySource: String = "东财专题前复权日K"
    var secondarySource: String? = nil   // nil = 第二源未接
    var latestDate: String = ""
    var isConflict: Bool { !conflictDates.isEmpty }
    var note: String {
        guard let secondarySource else {
            return "历史交叉校验：第二源（BaoStock/Tushare）未接，尚未交叉校验，不声称已校验；当前只用\(primarySource)\(latestDate.isEmpty ? "" : "，截至\(latestDate)")。"
        }
        if isConflict {
            return "历史交叉校验冲突：\(primarySource)与\(secondarySource)有\(conflictDates.count)天收盘价差异超过阈值（\(conflictDates.prefix(3).joined(separator: "、"))），已降级并暂停触发，截至\(latestDate)。"
        }
        return "历史交叉校验一致：\(primarySource)与\(secondarySource)比对\(comparedDays)天收盘价，差异均在阈值内，截至\(latestDate)。"
    }
}

enum HistoryCrossCheck {
    static func check(primary: [KLine], secondary: [KLine]?,
                      primarySource: String = "东财专题前复权日K",
                      secondarySource: String? = nil) -> HistoryCrossCheckResult {
        var r = HistoryCrossCheckResult(primarySource: primarySource,
                                        secondarySource: secondarySource,
                                        latestDate: primary.last?.date ?? "")
        guard let secondary, secondarySource != nil else { return r }
        let byDate = Dictionary(secondary.map { ($0.date, $0.close) },
                                uniquingKeysWith: { first, _ in first })
        for line in primary {
            guard let other = byDate[line.date], other > 0, line.close > 0 else { continue }
            r.comparedDays += 1
            if !QuoteValidation.pricesAgree(line.close, other) {
                r.conflictDates.append(line.date)
            }
        }
        return r
    }
}

// MARK: - B 官方公告（巨潮）解析：能拿显示标题/日期/原文链接，拿不到保留现有源
// 解读优先官方原文；解析失败只给标题+链接，不补写。

enum OfficialAnnouncements {
    static let sourceName = "巨潮资讯（官方披露）"
    /// 巨潮 hisAnnouncement/query 返回行解析（纯函数，可测）。
    /// adjunctUrl 为相对路径时拼官方域名；缺标题的行丢弃，缺链接不编造。
    static func parseCninfoRows(_ rows: [[String: Any]],
                                stock: StockRef) -> [NewsItem] {
        rows.compactMap { item in
            let title = (item["announcementTitle"] as? String ?? "")
                .replacingOccurrences(of: "<em>", with: "")
                .replacingOccurrences(of: "</em>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            var dateText = ""
            if let ms = item["announcementTime"] as? Double, ms > 0 {
                let f = DateFormatter()
                f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
                f.dateFormat = "yyyy-MM-dd"
                dateText = f.string(from: Date(timeIntervalSince1970: ms / 1000))
            } else if let s = item["announcementTime"] as? String {
                dateText = String(s.prefix(10))
            }
            let adjunct = item["adjunctUrl"] as? String ?? ""
            let url = adjunct.isEmpty ? ""
                : (adjunct.hasPrefix("http") ? adjunct
                   : "https://static.cninfo.com.cn/\(adjunct)")
            return NewsItem(title: title, time: dateText, url: url, body: nil,
                            stockName: stock.name, stockCode: stock.code,
                            source: sourceName, official: true)
        }
    }
    static let fallbackNote = "官方公告源（巨潮/交易所）本次没拿到，下面保留现有东财专题公告；以交易所/公司披露原文为准。"
}

// MARK: - C 港股每手自动核实（可信才自动确认；取不到保持未确认，不猜）
// 本机实测：东财个股接口 502、腾讯接口 WAF 拦截，暂无实测通过的可靠公开
// 每手来源，故自动核实未接通、保持手动确认。逻辑先行：候选必须代码一致、
// 股数为正整数、带可信来源与日期，才允许自动确认并标注来源日期。

struct HKLotCandidate {
    var code: String
    var shares: Int
    var source: String   // 如 港交所证券名单
    var date: String     // 来源日期 yyyy-MM-dd
}

enum HKLotAutoVerify {
    static let trustedSources = ["港交所", "HKEX", "香港交易所"]
    static let notConnectedNote = "港股每手自动核实：可靠公开来源暂未接通（未实测通过），不猜每手；保持未确认暂停，请手动确认。"
    /// 返回可自动确认的股数与标注；不可信/不齐返回 nil（保持未确认）
    static func verified(_ candidate: HKLotCandidate?,
                         for stock: StockRef) -> (shares: Int, note: String)? {
        guard stock.market == .hk, let c = candidate,
              c.code == stock.code, c.shares > 0, c.shares <= 1_000_000,
              trustedSources.contains(where: { c.source.contains($0) }),
              c.date.count == 10 else { return nil }
        return (c.shares, "每手\(c.shares)股（自动核实：\(c.source)，\(c.date)）")
    }
}

// MARK: - D 滚动样本外（walk-forward）：训练段选参数、测试段只评估，无未来函数

struct RollingWindowResult {
    var trainRange: String
    var testRange: String
    var chosenParams: String
    var testReturnPct: Double
    var testDrawdownPct: Double
}

struct RollingOOSResult {
    var trainDays: Int = 120
    var testDays: Int = 60
    var feeRate: Double = 0.0015
    var windows: [RollingWindowResult] = []
    var compoundedPct: Double = 0
    var note: String {
        if windows.isEmpty {
            return "滚动样本外：历史太短，凑不出完整的训练+测试窗口，暂不支持；别拿全样本回测当样本外。"
        }
        return "滚动样本外（\(windows.count)个窗口，训练段选参数、之后测试段只评估，信号只用当时以前数据）：拼起来\(String(format: "%+.1f%%", compoundedPct))。讲人话：参数是在过去挑的，挑得越细越容易把历史噪声当规律（过拟合）；样本外不好看就别信全样本的好看数字。过去不代表以后。"
    }
}

enum RollingOutOfSample {
    /// 双均线参数扫描的滚动样本外：每窗在训练段选收益最好的 (快,慢)，
    /// 只在紧随其后的测试段评估；测试段数据不参与选参（无未来函数）。
    static func dualMAWalkForward(closes: [Double], dates: [String] = [],
                                  trainDays: Int = 120, testDays: Int = 60,
                                  feeRate: Double = 0.0015) -> RollingOOSResult {
        let candidates: [(Int, Int)] = [(5, 20), (10, 30), (5, 60), (10, 60)]
        var result = RollingOOSResult()
        result.trainDays = trainDays; result.testDays = testDays
        result.feeRate = feeRate
        guard trainDays >= 70, testDays > 0, closes.count >= trainDays + testDays
        else { return result }
        var compounded = 1.0
        var start = 0
        while start + trainDays + testDays <= closes.count {
            let trainEnd = start + trainDays          // 训练 [start, trainEnd)
            let testEnd = trainEnd + testDays         // 测试 [trainEnd, testEnd)
            var best: (Int, Int) = candidates[0]
            var bestReturn = -Double.infinity
            for params in candidates {
                let r = segmentPerformance(closes: closes, from: start, to: trainEnd,
                                      fast: params.0, slow: params.1, feeRate: feeRate).returnFraction
                if r > bestReturn { bestReturn = r; best = params }
            }
            let performance = segmentPerformance(closes: closes, from: trainEnd, to: testEnd,
                                           fast: best.0, slow: best.1, feeRate: feeRate)
            let testReturn = performance.returnFraction
            compounded *= (1 + testReturn)
            func day(_ i: Int) -> String {
                dates.indices.contains(i) ? dates[i] : "第\(i + 1)天"
            }
            result.windows.append(RollingWindowResult(
                trainRange: "\(day(start))至\(day(trainEnd - 1))",
                testRange: "\(day(trainEnd))至\(day(testEnd - 1))",
                chosenParams: "双均线\(best.0)/\(best.1)",
                testReturnPct: testReturn * 100, testDrawdownPct: performance.drawdownFraction * 100))
            start += testDays
        }
        result.compoundedPct = (compounded - 1) * 100
        return result
    }

    /// 区间 [from, to) 内双均线持有收益：信号在 i 日收盘后产生、次日计收益，
    /// 均线只用 i 日及以前数据；切换扣费用。
    private static func segmentPerformance(closes: [Double], from: Int, to: Int,
                                      fast: Int, slow: Int, feeRate: Double) -> (returnFraction: Double, drawdownFraction: Double) {
        func sma(_ n: Int, _ i: Int) -> Double? {
            guard i >= n - 1, i < closes.count else { return nil }
            return closes[(i - n + 1)...i].reduce(0, +) / Double(n)
        }
        func holding(at i: Int) -> Bool {
            guard let f = sma(fast, i), let s = sma(slow, i) else { return false }
            return f > s
        }
        var equity = 1.0
        var peak = equity
        var drawdown = 0.0
        var held = from > 0 ? holding(at: from - 1) : false
        for i in from..<to {
            if i > from {
                let nowHeld = holding(at: i - 1)
                if nowHeld != held { equity *= (1 - feeRate); held = nowHeld }
                if held, closes[i - 1] > 0 { equity *= closes[i] / closes[i - 1] }
            }
            peak = max(peak, equity)
            drawdown = max(drawdown, peak > 0 ? (peak - equity) / peak : 0)
        }
        return (equity - 1, drawdown)
    }
}

// MARK: - E 持仓组合风险（只测算不荐股；A/H分币种；行业拿不到不编）

struct PortfolioRiskLine: Identifiable {
    var name: String
    var weightPct: Double          // 占同币种已计价市值
    var distanceToCostPct: Double? // 现价距成本（失效价未设时不冒充）
    var id: String { name }
}

struct PortfolioRiskResult {
    var market: StockMarket
    var top1Pct: Double = 0
    var top3Pct: Double = 0
    var marketValue: Double = 0
    var drop5Loss: Double = 0      // 一起跌5%情景亏损（同币种）
    var drop10Loss: Double = 0     // 一起跌10%情景亏损
    var lines: [PortfolioRiskLine] = []
    var note: String {
        "组合风险测算（\(market.displayName)·\(market.currencyCode)）：最大一只占\(String(format: "%.1f%%", top1Pct))、前三只占\(String(format: "%.1f%%", top3Pct))（占同币种已计价市值）；假设一起跌5%约亏\(String(format: "%.0f", drop5Loss))\(market.currencyName)、跌10%约亏\(String(format: "%.0f", drop10Loss))\(market.currencyName)（情景测算，不含费用，实际可能跌更多）。行业数据未接入，不编造行业集中度；失效价未在持仓里设定，下面只给距成本距离、不冒充失效价。只测算，不荐股。"
    }
}

enum PortfolioRisk {
    static func assess(summary: HoldingCurrencySummary) -> PortfolioRiskResult {
        var r = PortfolioRiskResult(market: summary.market,
                                    marketValue: summary.marketValue)
        let weights = summary.rows.compactMap(\.weightPct).sorted(by: >)
        r.top1Pct = weights.first ?? 0
        r.top3Pct = weights.prefix(3).reduce(0, +)
        r.drop5Loss = summary.marketValue * 0.05
        r.drop10Loss = summary.marketValue * 0.10
        r.lines = summary.rows.compactMap { row in
            guard let w = row.weightPct else { return nil }
            return PortfolioRiskLine(
                name: row.holding.name, weightPct: w,
                distanceToCostPct: row.pnlPct)
        }.sorted { $0.weightPct > $1.weightPct }
        return r
    }
}

import Foundation

/// A股时段（北京时间，与股票空间 quotePhase 同口径）：
/// trading 9:30-11:30、13:00-15:00；lunch 11:30-13:00 只查日期；
/// edge 开盘前5分钟/收盘后5分钟只查日期；closed 其余时间（显示最近收盘）。
enum QuotePhase {
    case trading, lunch, edge, closed
}

/// 双源报价校验与合并的唯一口径（与股票空间统一，2026-12-31 必改）：
/// - 价差容忍 max(0.01元, 两源较低价×0.1%)，不用均价作基准，异常高价不放宽容忍；
///   超过即双源冲突：不取平均、不触发。
///   没有「时间差大就放宽」的逃逸口；一源过期走单源，另一源也要过全校验。
/// - 东财第三源只作诊断（把它的价格写进说明供排查），永远不裁决、不补位：
///   冲突/双源不可用时即使第三源与某一源一致，也仍暂停信号和模拟成交。
/// - 单源必须过全校验（代码/名称/现价/昨收/涨跌幅自洽/成交量非0未停牌/
///   行情时间）才可触发；缓存行情（上次刷新留存、HTTP缓存）不算一源，
///   只供显示，绝不可触发。
/// - 新鲜度分开（交易时段，行情日期须为今天）：可展示滞后≤15分钟，
///   可触发（信号/模拟成交）滞后≤3分钟；滞后3–15分钟只展示、暂停触发，
///   超过15分钟连展示新鲜度也不算（界面留作参考时须标过期/缓存）。
///   午休/开盘前只查日期（午休腾讯时间戳随服务器走）、收盘后5分钟同双门槛、
///   非交易时段停在最近收盘可展示但触发只认今日行情，沿用原时段口径；但时间未知、在未来超过
///   2分钟、过旧超过10天、成交量为0（停牌/无成交）在任何时段都不可触发。
enum QuoteValidation {
    /// 交易时段可展示的最大滞后（秒）：恰好15分钟可展示，超过不可。
    static let displayMaxLagSeconds: TimeInterval = 15 * 60
    /// 交易时段可触发的最大滞后（秒）：恰好3分钟可触发，超过只展示。
    static let triggerMaxLagSeconds: TimeInterval = 3 * 60

    /// 新鲜度用途：展示与触发分开判，不再共用一个15分钟门槛。
    enum FreshnessUse {
        case display, trigger
        var maxLagSeconds: TimeInterval {
            switch self {
            case .display: return QuoteValidation.displayMaxLagSeconds
            case .trigger: return QuoteValidation.triggerMaxLagSeconds
            }
        }
    }

    /// 价差容忍（元）：max(0.01元, 两源较低价×0.1%)，与空间公式逐字一致，不用均价
    static func tolerance(_ a: Double, _ b: Double) -> Double {
        max(0.01, 0.001 * min(a, b))
    }

    /// 两源价格是否一致：价差 <= 容忍算一致（等于容忍不算冲突，与空间 diff > tolerance 同界）。
    /// 1e-9 只是吸收二进制浮点误差（如 4.049-4.039 略大于 0.01），不放宽真实价差。
    static func pricesAgree(_ a: Double, _ b: Double) -> Bool {
        guard a.isFinite, b.isFinite, a > 0, b > 0 else { return false }
        return abs(a - b) <= tolerance(a, b) + 1e-9
    }

    /// 交易时段按市场分开：A股 9:30-11:30、13:00-15:00；
    /// 港股 9:30-12:00、13:00-16:00（均为北京时间，节假日无法离线判断按工作日近似）
    static func phase(now: Date, market: StockMarket = .a) -> QuotePhase {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let wd = cal.component(.weekday, from: now)   // 1=周日 … 7=周六
        guard wd >= 2 && wd <= 6 else { return .closed }
        let m = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let morningEnd = market == .hk ? 720 : 690
        let close = market == .hk ? 960 : 900
        if (m >= 570 && m <= morningEnd) || (m >= 780 && m <= close) { return .trading }
        if m > morningEnd && m < 780 { return .lunch }
        if (m >= 565 && m < 570) || (m > close && m <= close + 5) { return .edge }
        return .closed
    }

    /// 行情时间本身的问题（不含价格/停牌等结构校验）；可靠返回 nil。
    /// 默认按展示口径（≤15分钟）；触发口径传 use: .trigger（≤3分钟）。
    static func timeProblem(quoteTime: Date?, now: Date,
                            use: FreshnessUse = .display,
                            market: StockMarket = .a) -> String? {
        guard let qt = quoteTime else { return "行情时间未知" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        if calendar.startOfDay(for: qt) > calendar.startOfDay(for: now) { return "行情日期在未来" }
        if qt.timeIntervalSince(now) > 120 { return "行情时间在未来（超过2分钟）" }
        if now.timeIntervalSince(qt) > 10 * 86400 { return "行情时间过旧（超过10天）" }
        switch phase(now: now, market: market) {
        case .closed:
            // 非交易时段停在最近收盘可展示；但触发只认今日行情（同空间）
            if use == .trigger && !isSameBeijingDay(qt, now) {
                return "行情日期不是今天，不可触发"
            }
            return nil
        case .lunch:
            return isSameBeijingDay(qt, now) ? nil : "行情日期不是今天"
        case .edge:
            // 开盘前只查日期；收盘后5分钟与空间 postclose 同口径，仍按双门槛判滞后
            if beijingMinutes(now) <= (market == .hk ? 960 : 900) {
                return isSameBeijingDay(qt, now) ? nil : "行情日期不是今天"
            }
            if !isSameBeijingDay(qt, now) { return "行情日期不是今天" }
            if now.timeIntervalSince(qt) > use.maxLagSeconds {
                return use == .display
                    ? "行情已过期（滞后超过15分钟，不可展示）"
                    : "行情滞后超过3分钟（15分钟内可展示、不可触发）"
            }
            return nil
        case .trading:
            if !isSameBeijingDay(qt, now) { return "行情日期不是今天" }
            if now.timeIntervalSince(qt) > use.maxLagSeconds {
                return use == .display
                    ? "行情已过期（滞后超过15分钟，不可展示）"
                    : "行情滞后超过3分钟（15分钟内可展示、不可触发）"
            }
            return nil
        }
    }

    /// 单条行情全校验：双源每条、单源、触发前复检都走这一处。
    /// 默认按触发口径（滞后≤3分钟）；展示口径传 use: .display（≤15分钟）。
    /// 返回问题说明；nil 表示在该用途下可信（冲突与否由 merge 另判）。
    static func problem(_ q: Quote, now: Date, expectedCode: String? = nil,
                        use: FreshnessUse = .trigger,
                        expectedMarket: StockMarket? = nil) -> String? {
        if q.fromCache { return "缓存行情（上次数据，仅供显示，不算本次来源）" }
        let wantCount = q.market == .hk ? 5 : 6
        if q.code.count != wantCount || !q.code.allSatisfy(\.isNumber) { return "代码异常" }
        if let expectedCode, q.code != expectedCode { return "代码与自选对不上" }
        if let expectedMarket, q.market != expectedMarket { return "市场与自选对不上" }
        if q.name.trimmingCharacters(in: .whitespaces).isEmpty { return "名称缺失" }
        if !q.price.isFinite || q.price <= 0 { return "现价缺失或异常" }
        guard let prev = q.prevClose, prev.isFinite, prev > 0 else { return "昨收缺失或异常" }
        guard let open = q.open, let high = q.high, let low = q.low,
              [open, high, low].allSatisfy({ $0.isFinite && $0 > 0 }) else {
            return "OHLC缺失或异常"
        }
        if (low > min(open, q.price) && !pricesAgree(low, min(open, q.price))) ||
           (high < max(open, q.price) && !pricesAgree(high, max(open, q.price))) {
            return "OHLC不自洽"
        }
        if !q.changePct.isFinite { return "涨跌幅异常" }
        let implied = (q.price - prev) / prev * 100
        if abs(q.changePct - implied) > 0.2 { return "涨跌幅与昨收对不上" }
        // 与空间现有保守异常筛查一致；不是官方交易制度判定。
        // 港股不使用A股涨跌幅阈值。
        if q.market == .a {
            let limit: Double
            if q.name.uppercased().contains("ST") { limit = 5 }
            else if q.code.hasPrefix("180") || q.code.hasPrefix("508") { limit = 30 }
            else if ["688", "689", "300", "301"].contains(where: { q.code.hasPrefix($0) }) { limit = 20 }
            else if ["4", "8", "920"].contains(where: { q.code.hasPrefix($0) }) { limit = 30 }
            else { limit = 10 }
            if abs(implied) > limit + 1 { return "涨跌幅超出现有板块异常筛查阈值，暂停待核对" }
        }
        guard let volume = q.volume, volume.isFinite else { return "成交量缺失，无法确认未停牌" }
        if volume <= 0 { return "停牌/无成交量" }
        if let qt = q.quoteTime, phase(now: now, market: q.market) == .lunch,
           q.source == "新浪", beijingMinutes(qt) > (q.market == .hk ? 720 : 690) {
            return "午休新浪时间晚于上午收盘"
        }
        return timeProblem(quoteTime: q.quoteTime, now: now, use: use, market: q.market)
    }

    /// 当前报价展示守卫；冲突、缓存及字段缺失只能进入独立参考区。
    static func currentPrice(_ quote: Quote?, now: Date = Date()) -> Double? {
        canDisplay(quote, now: now) ? quote?.price : nil
    }

    static func canDisplay(_ quote: Quote?, now: Date = Date()) -> Bool {
        guard let quote, quote.currentPriceValid, !quote.fromCache,
              quote.price.isFinite, quote.price > 0,
              problem(quote, now: now, use: .display) == nil else { return false }
        return timeProblem(quoteTime: quote.quoteTime, now: now, use: .display, market: quote.market) == nil
    }

    /// 是否可触发信号/模拟成交：合并结论可信，且此刻按触发口径复检仍通过
    /// （交易时段滞后≤3分钟；行情在两次刷新之间变旧、缓存留存都会被拦下）。
    static func canTrigger(_ quote: Quote?, now: Date = Date()) -> Bool {
        triggerProblem(quote, now: now) == nil
    }

    /// 不可触发的具体原因（可触发返回 nil）：供信号/成交拒绝文案用，
    /// 避免行情在刷新后变旧（>3分钟）时还只显示刷新时的「双源一致」。
    static func triggerProblem(_ quote: Quote?, now: Date = Date()) -> String? {
        guard let quote else { return "没拉到行情" }
        if !quote.currentPriceValid { return quote.crossNote.isEmpty ? "当前报价不可用" : quote.crossNote }
        if !quote.trusted {
            return quote.crossNote.isEmpty ? "行情不可信" : quote.crossNote
        }
        return problem(quote, now: now, use: .trigger)
    }

    /// 是否需要请东财第三源做诊断：双源在展示口径下一致、或已有单源过
    /// 展示全校验时不需要（滞后3–15分钟请诊断也不能放行触发）；
    /// 冲突或双源都不可用时才请，且诊断结果不改变暂停结论。
    static func needsDiagnostic(tencent: Quote?, sina: Quote?,
                                stock: StockRef, now: Date) -> Bool {
        let tOK = tencent.map { problem($0, now: now, expectedCode: stock.code, use: .display, expectedMarket: stock.market) == nil } ?? false
        let sOK = sina.map { problem($0, now: now, expectedCode: stock.code, use: .display, expectedMarket: stock.market) == nil } ?? false
        if tOK && sOK, let t = tencent, let s = sina {
            return !pricesAgree(t.price, s.price) || !pricesAgree(t.prevClose ?? 0, s.prevClose ?? 0)
        }
        return !tOK || !sOK
    }

    /// 合并双源（+可选东财诊断）为一条展示行情。先按展示口径（≤15分钟）
    /// 判每源是否可用、双源是否冲突；trusted（可触发）还要再过触发口径
    /// （≤3分钟）：滞后3–15分钟双源一致/单源也只展示、trusted=false。
    /// 第三源无论与谁一致都不把 trusted 改回 true。
    static func merge(stock: StockRef, tencent: Quote?, sina: Quote?,
                      eastmoneyDiagnostic: Quote?, now: Date) -> Quote? {
        // flatMap 后 nil 有两种来源（无数据/校验通过），用 tencent/sina 是否为 nil 区分
        let tProblem = tencent.flatMap { problem($0, now: now, expectedCode: stock.code, use: .display, expectedMarket: stock.market) }
        let sProblem = sina.flatMap { problem($0, now: now, expectedCode: stock.code, use: .display, expectedMarket: stock.market) }
        let tOK = tencent != nil && tProblem == nil
        let sOK = sina != nil && sProblem == nil
        // 触发口径：展示可用之外，交易时段滞后还要≤3分钟
        let tTriggerOK = tOK && (tencent.map {
            problem($0, now: now, expectedCode: stock.code, use: .trigger, expectedMarket: stock.market) == nil } ?? false)
        let sTriggerOK = sOK && (sina.map {
            problem($0, now: now, expectedCode: stock.code, use: .trigger, expectedMarket: stock.market) == nil } ?? false)
        let diagnostic = diagnosticNote(eastmoneyDiagnostic, stock: stock,
                                        tencent: tencent, sina: sina, now: now)
        let displayOnly = "行情滞后超过3分钟（15分钟内可展示、不可触发），暂停信号和模拟成交"

        func referenceOnly(_ raw: Quote, _ reason: String) -> Quote {
            var q = adopted(raw, source: "腾讯+新浪", note: reason + diagnostic, trusted: false)
            q.currentPriceValid = false
            q.referenceQuotes = [tencent, sina].compactMap { $0 }.map {
                QuoteReference(source: $0.source, price: $0.price, time: $0.quoteTime)
            }
            return q
        }
        func suspended(_ q: Quote?) -> Bool {
            guard let q, !q.fromCache, q.volume == 0, let prev = q.prevClose,
                  prev.isFinite, prev > 0, pricesAgree(q.price, prev),
                  q.code == stock.code, q.market == stock.market,
                  !q.name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            return timeProblem(quoteTime: q.quoteTime, now: now, use: .display,
                               market: stock.market) == nil
        }
        if (tOK && suspended(sina)) || (sOK && suspended(tencent)), let raw = tencent ?? sina {
            return referenceOnly(raw, "双源冲突：一源成交另一源停牌/无成交，暂停触发")
        }
        if tOK, sOK, let t = tencent, let s = sina {
            if let tp = t.prevClose, let sp = s.prevClose, !pricesAgree(tp, sp) {
                return referenceOnly(t, "双源冲突：昨收不一致，暂停触发")
            }
            if pricesAgree(t.price, s.price) {
                // 双源一致：用腾讯价（同空间）；行情时间取较旧一条保守口径
                //（午休腾讯时间戳随服务器走，取旧的新浪时间才不冒充成交时间）
                var q = t
                q.quoteTime = [t.quoteTime, s.quoteTime].compactMap { $0 }.min()
                if s.name.count > q.name.count { q.name = s.name }
                let triggerOK = tTriggerOK && sTriggerOK
                return adopted(q, source: "腾讯+新浪",
                               note: "双源一致（腾讯\(priceText(t.price)) · 新浪\(priceText(s.price))，价差在容忍\(priceText(tolerance(t.price, s.price)))\(stock.market.currencyName)内）" + (triggerOK ? "" : "；\(displayOnly)"),
                               trusted: triggerOK)
            }
            let newer = (t.quoteTime ?? .distantPast) >= (s.quoteTime ?? .distantPast) ? t : s
            return referenceOnly(newer, "双源冲突：现价不一致，暂停触发")
        }
        if tOK, let t = tencent {
            let other = sina == nil ? "新浪无数据" : "新浪校验未过：\(sProblem ?? "未知原因")"
            return adopted(t, source: "腾讯",
                           note: tTriggerOK
                               ? "仅腾讯源（\(other)），已通过全校验"
                               : "仅腾讯源（\(other)），已通过展示校验；\(displayOnly)",
                           trusted: tTriggerOK)
        }
        if sOK, let s = sina {
            let other = tencent == nil ? "腾讯无数据" : "腾讯校验未过：\(tProblem ?? "未知原因")"
            return adopted(s, source: "新浪",
                           note: sTriggerOK
                               ? "仅新浪源（\(other)），已通过全校验"
                               : "仅新浪源（\(other)），已通过展示校验；\(displayOnly)",
                           trusted: sTriggerOK)
        }
        // 双源在展示口径下都不可用：留一条仅供参考，第三源诊断不补位、不触发
        let reasons = [
            tencent == nil ? "腾讯无数据" : "腾讯校验未过：\(tProblem ?? "未知原因")",
            sina == nil ? "新浪无数据" : "新浪校验未过：\(sProblem ?? "未知原因")",
        ].joined(separator: "；")
        if let raw = [tencent, sina].compactMap({ $0 })
            .max(by: { ($0.quoteTime ?? .distantPast) < ($1.quoteTime ?? .distantPast) }) {
            return referenceOnly(raw, "双源都不可用（\(reasons)），暂停触发")
        }
        if let e = eastmoneyDiagnostic, isSaneDiagnostic(e, stock: stock, now: now) {
            return adopted(e, source: "东财（第三源·仅诊断）",
                           note: "腾讯/新浪无可用数据（\(reasons)），东财第三源仅诊断显示\(priceText(e.price))，不算报价来源，暂停信号和模拟成交",
                           trusted: false)
        }
        return nil
    }

    private static func adopted(_ q: Quote, source: String, note: String, trusted: Bool) -> Quote {
        var q = q
        q.source = source
        q.crossNote = note
        q.trusted = trusted
        q.currentPriceValid = !source.contains("仅诊断") && problem(q, now: q.fetchedAt, use: .display) == nil
        return q
    }

    /// 第三源诊断说明：只报告它与谁接近，明确不改变暂停结论
    private static func diagnosticNote(_ e: Quote?, stock: StockRef,
                                       tencent: Quote?, sina: Quote?, now: Date) -> String {
        guard let e else { return "" }
        guard isSaneDiagnostic(e, stock: stock, now: now) else {
            return "；东财第三源诊断也不可用，仍暂停触发"
        }
        var relation = "与双源都不一致"
        if let t = tencent, pricesAgree(e.price, t.price) {
            relation = "与腾讯一致"
        } else if let s = sina, pricesAgree(e.price, s.price) {
            relation = "与新浪一致"
        }
        return "；东财第三源仅诊断：\(priceText(e.price))（\(relation)），不裁决，冲突仍暂停信号和模拟成交"
    }

    private static func isSaneDiagnostic(_ e: Quote, stock: StockRef, now: Date) -> Bool {
        guard !e.fromCache, e.code == stock.code, e.market == stock.market,
              e.price.isFinite, e.price > 0 else { return false }
        if let qt = e.quoteTime {
            var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        if calendar.startOfDay(for: qt) > calendar.startOfDay(for: now) { return "行情日期在未来" }
        if qt.timeIntervalSince(now) > 120 { return false }
            if now.timeIntervalSince(qt) > 10 * 86400 { return false }
        }
        return true
    }

    private static func beijingMinutes(_ date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
    }

    private static func isSameBeijingDay(_ a: Date, _ b: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return cal.isDate(a, inSameDayAs: b)
    }

    static func priceText(_ p: Double) -> String {
        String(format: p < 10 ? "%.3f" : "%.2f", p)
    }
}

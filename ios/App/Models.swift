import Foundation

/// 股票所属市场：A股（人民币）与港股（港币）分开标识，
/// 代码必须带市场区分（A:510300 / HK:00700），防同号冲突。
/// 旧备份/旧本地数据没有 market 字段时默认 A股，向后兼容不丢数据。
enum StockMarket: String, Codable, Hashable {
    case a = "A"
    case hk = "HK"
    var displayName: String { self == .hk ? "港股" : "A股" }
    var badge: String { self == .hk ? "港股 · HKD" : "A股 · CNY" }
    var currencyName: String { self == .hk ? "港元" : "元" }
    var currencyCode: String { self == .hk ? "HKD" : "CNY" }
    /// 规则一句话（界面/信号/模拟共用，港股与A股分开说清）
    var rulesNote: String {
        self == .hk
            ? "港股规则：无涨跌停、T+0（当天买可当天卖）、港币计价；每手股数各股不同，未由你确认每手股数前暂停该股模拟成交和信号调仓（不按100股冒充），确认后按确认值成交。"
            : "A股规则：有涨跌停、T+1（当天买次日才可卖）、人民币计价，100股一手。"
    }
}

struct StockRef: Codable, Identifiable, Hashable {
    var code: String          // A股6位（如510300）；港股5位（如00700）
    var name: String
    var market: StockMarket = .a
    /// 带市场唯一标识：A:510300 / HK:00700，自选/行情/持仓都用它防冲突
    var id: String { "\(market.rawValue):\(code)" }
    var displayCode: String { market == .hk ? "\(code).HK" : code }
    /// 腾讯/新浪代码前缀：港股 hk；北交所 bj（43/83/87/92 开头），沪市 sh，深市 sz
    var marketPrefix: String {
        if market == .hk { return "hk" }
        if code.hasPrefix("43") || code.hasPrefix("83") || code.hasPrefix("87") || code.hasPrefix("92") {
            return "bj"
        }
        let sh = code.hasPrefix("5") || code.hasPrefix("6") || code.hasPrefix("9")
        return sh ? "sh" : "sz"
    }
    // 东财 secid（第三源/K线/专题用）：港股 116.，沪市 1.，深市/北交所 0.
    var secid: String {
        if market == .hk { return "116.\(code)" }
        return "\(marketPrefix == "sh" ? 1 : 0).\(code)"
    }
    enum CodingKeys: String, CodingKey { case code, name, market }
    init(code: String, name: String, market: StockMarket = .a) {
        self.code = code; self.name = name; self.market = market
    }
    // 旧JSON无 market 字段默认A股
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        name = try c.decode(String.self, forKey: .name)
        market = try c.decodeIfPresent(StockMarket.self, forKey: .market) ?? .a
    }
    static func infer(code: String) -> StockRef {
        let known = ["510300": "沪深300ETF", "600519": "贵州茅台", "000001": "平安银行",
                     "588000": "科创50ETF", "159915": "创业板ETF", "510500": "中证500ETF"]
        return StockRef(code: code, name: known[code] ?? code)
    }
    static func inferHK(code: String) -> StockRef {
        StockRef(code: code, name: StockCodeParser.knownHKNames[code] ?? code, market: .hk)
    }
}

/// 代码解析归一（搜索框/截图导入/备份校验共用）：
/// 港股接受 00700、700.HK、HK00700、hk700、00700.HK 等写法，归一为5位代码+市场HK；
/// A股接受6位代码（可带 sh/sz/bj 前缀或 .SH/.SZ 后缀）。纯5位/更短数字不猜市场，
/// 避免把金额/日期误认成港股——须带 HK 标记或由名称搜索确认。
enum StockCodeParser {
    static let knownHKNames: [String: String] = [
        "00700": "腾讯控股", "09988": "阿里巴巴-W", "03690": "美团-W",
        "01810": "小米集团-W", "00941": "中国移动", "01299": "友邦保险",
        "00005": "汇丰控股", "00883": "中国海洋石油", "02318": "中国平安",
        "00388": "香港交易所", "09618": "京东集团-SW", "01024": "快手-W",
    ]
    /// 名称直达（搜索框输「腾讯控股」等常见港股名，不用等网络搜索）
    static func knownHKByName(_ keyword: String) -> StockRef? {
        let k = keyword.trimmingCharacters(in: .whitespaces)
        guard let hit = knownHKNames.first(where: { $0.value == k || $0.value.hasPrefix(k) && k.count >= 2 })
        else { return nil }
        return StockRef(code: hit.key, name: hit.value, market: .hk)
    }
    /// 把用户输入解析成 (市场, 归一代码)；解析不了返回 nil（不猜）
    static func parse(_ raw: String) -> (market: StockMarket, code: String)? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        s = s.replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return nil }
        var hkMarked = false
        if s.hasSuffix(".HK") { hkMarked = true; s = String(s.dropLast(3)) }
        if s.hasPrefix("HK") { hkMarked = true; s = String(s.dropFirst(2)) }
        if hkMarked {
            guard s.allSatisfy(\.isNumber), (1...5).contains(s.count),
                  let n = Int(s), n > 0 else { return nil }
            return (.hk, String(format: "%05d", n))
        }
        for suffix in [".SH", ".SZ", ".BJ"] where s.hasSuffix(suffix) {
            s = String(s.dropLast(3))
        }
        for prefix in ["SH", "SZ", "BJ"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(2))
        }
        if s.count == 5, s.allSatisfy(\.isNumber), s.hasPrefix("0") {
            // 5位且0开头（如00700）A股不存在，按港股归一；纯700这类短码不猜
            return (.hk, s)
        }
        guard s.count == 6, s.allSatisfy(\.isNumber) else { return nil }
        return (.a, s)
    }
    static func ref(from raw: String) -> StockRef? {
        guard let parsed = parse(raw) else { return nil }
        return parsed.market == .hk ? .inferHK(code: parsed.code) : .infer(code: parsed.code)
    }
    /// 代码与市场是否匹配（备份导入/自选校验）：A股6位且前缀合法，港股5位数字
    static func isValid(code: String, market: StockMarket) -> Bool {
        switch market {
        case .hk:
            return code.count == 5 && code.allSatisfy(\.isNumber) && code != "00000"
        case .a:
            return WatchlistOCR.isValidCode(code)
        }
    }
}

/// 模拟费用口径（A股与港股分开，港股与空间同一详细口径）：
/// A股：佣金0.025%最低5元 + 过户费0.001%（ETF免）；卖出印花税0.05%（ETF免）。
/// 港股（每边）：佣金max(5港元, 0.025%)计至仙（四舍五入到分）+ 印花税0.1%
/// （买卖双边，向上取整至港元）+ 证监会交易征费0.0027% + 会计及财务汇报局
/// 征费0.00015% + 港交所交易费0.00565% + CCASS交收费0.0042%（四项各计至仙）。
/// 例：10万港元每边137.70港元（佣金25 + 印花税100 + 征费等12.70）。
/// 各券商佣金/平台费不同，真实费用以券商为准。不含滑点与汇率换算。
enum MarketRules {
    /// 情景估算一手股数（仓位风险未确认每手时用）：A股100股；
    /// 港股100股只是明确标注的情景假设，绝不驱动正式模拟成交。
    static func lotSize(market: StockMarket) -> Int { 100 }
    static func lotNote(market: StockMarket) -> String {
        market == .hk
            ? "港股每手股数各股不同，未确认前暂停模拟成交；100股只作情景估算假设，真实每手可能不同"
            : "100股一手"
    }
    /// 已确认每手股数时的一手说明；未确认返回暂停原因（不静默）
    static func lotNote(stock: StockRef, confirmedLotSize: Int?) -> String {
        if stock.market == .a { return "100股一手" }
        if let n = confirmedLotSize, n > 0 {
            return "每手\(n)股（已由你确认）"
        }
        return "交易单位待核实：\(stock.name)（\(stock.displayCode)）每手股数未确认，已暂停该股模拟成交和信号调仓；请在个股详情确认每手股数后再成交（100股只作情景估算，不进正式模拟账）"
    }
    static func hkFeeBreakdown(amount: Double) -> HKFeeBreakdown {
        func toCent(_ v: Double) -> Double { ((v + 1e-9) * 100).rounded() / 100 }
        let a = max(0, amount)
        return HKFeeBreakdown(
            amount: a,
            commission: toCent(max(5, a * 0.00025)),
            stamp: a > 0 ? (a * 0.001 - 1e-9).rounded(.up) : 0,
            sfc: toCent(a * 0.000027),
            afrc: toCent(a * 0.0000015),
            hkex: toCent(a * 0.0000565),
            ccass: toCent(a * 0.000042))
    }
    static func fee(amount: Double, buy: Bool, market: StockMarket, isETF: Bool) -> Double {
        switch market {
        case .a:
            let commission = max(5, amount * 0.00025)
            let transfer = isETF ? 0 : amount * 0.00001
            let stamp = (!buy && !isETF) ? amount * 0.0005 : 0
            return commission + transfer + stamp
        case .hk:
            return hkFeeBreakdown(amount: amount).total
        }
    }
    static func feeNote(market: StockMarket) -> String {
        market == .hk
            ? "港股费用（单边口径，买和卖各收一次）：佣金max(5港元, 0.025%)计至仙 + 印花税0.1%双边向上取整至港元 + 证监会0.0027%/会财局0.00015%/港交所0.00565%/CCASS0.0042%各计至仙。137.70港元只是10万港元单边模型示例、不是通用费率（小额如100港元单边6.01港元、1500港元单边7.18港元，最低佣金和印花税进位占比更高）；各券商佣金/平台费不同、以券商为准，不含滑点与汇率换算"
            : "佣金0.025%最低5元 + 过户费0.001%（ETF免），卖出印花税0.05%（ETF免），不含滑点"
    }
}

/// 港股单边费用分项（可核对）：每一项单独计至仙/向上取整后相加，
/// 与空间逐项一致。往返费用 = 买入单边 + 卖出单边（金额不同分别算）。
struct HKFeeBreakdown {
    var amount: Double
    var commission: Double  // max(5, 0.025%) 计至仙
    var stamp: Double       // 0.1% 双边，向上取整至港元
    var sfc: Double         // 证监会 0.0027% 计至仙
    var afrc: Double        // 会财局 0.00015% 计至仙
    var hkex: Double        // 港交所 0.00565% 计至仙
    var ccass: Double       // CCASS 0.0042% 计至仙
    var total: Double { commission + stamp + sfc + afrc + hkex + ccass }
    private func m(_ v: Double) -> String { String(format: "%.2f", v) }
    var lines: [String] {
        ["成交金额 \(m(amount))港元（单边）",
         "佣金 max(5港元, 0.025%) 计至仙：\(m(commission))港元",
         "印花税 0.1%（双边，向上取整至港元）：\(m(stamp))港元",
         "证监会交易征费 0.0027% 计至仙：\(m(sfc))港元",
         "会财局征费 0.00015% 计至仙：\(m(afrc))港元",
         "港交所交易费 0.00565% 计至仙：\(m(hkex))港元",
         "CCASS交收费 0.0042% 计至仙：\(m(ccass))港元",
         "单边合计：\(m(total))港元（买和卖各收一次，往返为两边相加）"]
    }
    var summary: String { lines.joined(separator: "；") }
}

struct QuoteReference {
    var source: String
    var price: Double
    var time: Date?
}

struct Quote: Identifiable {
    var code: String
    var name: String
    var price: Double
    var changePct: Double
    var changeKnown: Bool = true
    /// 昨收（全校验用：缺失/异常或涨跌幅与昨收对不上都不可触发）
    var open: Double? = nil
    var high: Double? = nil
    var low: Double? = nil
    var referenceQuotes: [QuoteReference] = []
    var currentPriceValid: Bool = true
    var prevClose: Double? = nil
    /// 成交量（源站原始单位，腾讯手/新浪股，只判缺失与是否为0）：
    /// 为0即停牌/无成交，不可触发信号/模拟成交
    var volume: Double? = nil
    /// 行情本身的时间（源站时间戳），不是抓取时间；拿不到为 nil，如实标注未知
    var quoteTime: Date? = nil
    /// 本机抓到这条行情的时间
    var fetchedAt: Date = Date()
    /// 采用来源：腾讯+新浪 / 腾讯 / 新浪 / 东财（第三源·仅诊断）
    var source: String = ""
    /// 交叉验证结论：双源一致 / 仅单源 / 双源冲突等，界面如实展示
    var crossNote: String = ""
    /// 是否可信到能触发信号/模拟成交：双源一致或单源过全校验、且交易时段
    /// 滞后≤3分钟才为 true；滞后3–15分钟只可展示、双源冲突（第三源诊断
    /// 与谁一致都不改）、停牌、过期、缓存时为 false
    var trusted: Bool = true
    /// 上次刷新留存的缓存行情：只供显示，不算本次一源，绝不可触发
    var fromCache: Bool = false
    /// 所属市场（港股价格为港币）；旧代码构造默认A股
    var market: StockMarket = .a
    var id: String { "\(market.rawValue):\(code)" }
    var isValid: Bool { price > 0 }
}

struct KLine: Identifiable {
    var date: String
    var close: Double
    var id: String { date }
}

struct Position: Codable, Identifiable {
    var code: String
    var name: String
    var shares: Int
    var cost: Double
    var market: StockMarket = .a
    var id: String { "\(market.rawValue):\(code)" }
    enum CodingKeys: String, CodingKey { case code, name, shares, cost, market }
    init(code: String, name: String, shares: Int, cost: Double, market: StockMarket = .a) {
        self.code = code; self.name = name; self.shares = shares
        self.cost = cost; self.market = market
    }
    // 旧JSON无 market 默认A股，旧持仓不丢
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        name = try c.decode(String.self, forKey: .name)
        shares = try c.decode(Int.self, forKey: .shares)
        cost = try c.decode(Double.self, forKey: .cost)
        market = try c.decodeIfPresent(StockMarket.self, forKey: .market) ?? .a
    }
}

/// 模拟成交记录：每笔可追溯（触发原因、采用价格、费用、行情时间、成交后现金）
struct TradeRecord: Codable, Identifiable {
    var id: UUID = UUID()
    var accountId: UUID
    var code: String
    var name: String
    var side: String            // 买入 / 卖出（模拟）
    var shares: Int
    var price: Double
    var amount: Double
    var fee: Double
    var cashAfter: Double
    var reason: String          // 触发原因，如手动模拟买卖
    var quoteTimeText: String   // 采用价格的行情时间，拿不到写未知
    var sourceText: String? = nil   // 采用价格的来源与交叉验证结论；旧记录没有此字段为 nil
    var market: StockMarket? = nil  // 旧记录没有此字段为 nil，按A股理解
    var signalAction: String? = nil // 成交当时信号（要买/要卖/不动）；旧流水为 nil=未记录
    var trendBias: String? = nil    // 成交当时趋势（偏强/偏弱）；旧流水为 nil=未记录
    var trendText: String? = nil    // 成交当时历史相似走势一句话；旧流水为 nil
    var createdAt: Date = Date()
}

struct PaperAccount: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var cash: Double
    var principal: Double
    var positions: [Position] = []
    var trades: [TradeRecord] = []

    enum CodingKeys: String, CodingKey {
        case id, name, cash, principal, positions, trades
    }
    init(id: UUID = UUID(), name: String, cash: Double, principal: Double,
         positions: [Position] = [], trades: [TradeRecord] = []) {
        self.id = id; self.name = name; self.cash = cash
        self.principal = principal; self.positions = positions; self.trades = trades
    }
    // 旧版本地数据没有 trades 字段，解码时给空数组，覆盖安装不丢账
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        cash = try c.decode(Double.self, forKey: .cash)
        principal = try c.decode(Double.self, forKey: .principal)
        positions = try c.decodeIfPresent([Position].self, forKey: .positions) ?? []
        trades = try c.decodeIfPresent([TradeRecord].self, forKey: .trades) ?? []
    }
}

/// 自定义价格提醒：高于/低于目标价，行情新鲜且双源校验通过才触发；
/// 触发后自动解除布防（armed=false），价格回到另一侧才重新布防，防刷屏。
/// 旧备份没有此结构；字段缺失时给默认值，向后兼容。
struct PriceAlert: Codable, Identifiable {
    var ruleVersion: Int = 1
    var id: UUID = UUID()
    var code: String
    var name: String
    var market: StockMarket = .a
    var direction: String       // 高于 / 低于
    var targetPrice: Double
    var condition: String = "price" // price / change；旧规则默认到价
    var targetChangePct: Double? = nil
    var repeatMode: String = "repeat" // once / repeat；旧规则保持重复
    var validRule: Bool {
        ruleVersion > 0 && ["高于", "低于"].contains(direction) && ["once", "repeat"].contains(repeatMode) && triggerCount >= 0 &&
        (condition == "price" ? targetPrice.isFinite && targetPrice > 0 :
            condition == "change" && targetChangePct.map { $0.isFinite && $0 >= -100 && $0 <= 10000 } == true)
    }
    var thresholdText: String { condition == "change" ? "\(targetChangePct.map { String(format: "%+.2f", $0) } ?? "未知")%" : "\(String(format: "%.3f", targetPrice))\(market.currencyName)" }
    var enabled: Bool = true
    var armed: Bool = true      // 是否布防中（触发后 false，回另一侧或重开才 true）
    var missingCondition: Bool = false
    var missingRepeatMode: Bool = false
    var triggerCount: Int = 0
    var expiresAt: Date? = nil       // 规则到期时间（nil=不过期）；旧备份无此字段
    var lastCheckedAt: Date? = nil   // 最近一次前台检查时间；旧备份无此字段
    var stateNote: String? = nil     // 最近状态原因（数据异常暂停/规则到期/条件不再满足）
    var stockId: String { "\(market.rawValue):\(code)" }
    var displayCode: String { market == .hk ? "\(code).HK" : code }
    enum CodingKeys: String, CodingKey {
        case ruleVersion
        case missingCondition, missingRepeatMode, id, code, name, market, direction, targetPrice, condition, targetChangePct, repeatMode, enabled, armed, triggerCount, expiresAt, lastCheckedAt, stateNote
    }
    init(id: UUID = UUID(), code: String, name: String, market: StockMarket = .a,
         direction: String, targetPrice: Double, enabled: Bool = true,
         armed: Bool = true, triggerCount: Int = 0,
         expiresAt: Date? = nil, lastCheckedAt: Date? = nil,
         stateNote: String? = nil, condition: String = "price", targetChangePct: Double? = nil, repeatMode: String = "repeat") {
        self.id = id; self.code = code; self.name = name; self.market = market
        self.direction = direction; self.targetPrice = targetPrice
        self.enabled = enabled; self.armed = armed; self.triggerCount = triggerCount
        self.expiresAt = expiresAt; self.lastCheckedAt = lastCheckedAt
        self.stateNote = stateNote
        self.condition = condition; self.targetChangePct = targetChangePct; self.repeatMode = repeatMode
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ruleVersion = try c.decodeIfPresent(Int.self, forKey: .ruleVersion) ?? 1
        id = try c.decode(UUID.self, forKey: .id)
        code = try c.decode(String.self, forKey: .code)
        name = try c.decode(String.self, forKey: .name)
        market = try c.decodeIfPresent(StockMarket.self, forKey: .market) ?? .a
        direction = try c.decode(String.self, forKey: .direction)
        targetPrice = try c.decode(Double.self, forKey: .targetPrice)
        missingCondition = try c.decodeIfPresent(Bool.self, forKey: .missingCondition) ?? !c.contains(.condition)
        missingRepeatMode = try c.decodeIfPresent(Bool.self, forKey: .missingRepeatMode) ?? !c.contains(.repeatMode)
        condition = try c.decodeIfPresent(String.self, forKey: .condition) ?? "price"
        targetChangePct = try c.decodeIfPresent(Double.self, forKey: .targetChangePct)
        repeatMode = try c.decodeIfPresent(String.self, forKey: .repeatMode) ?? "repeat"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        armed = try c.decodeIfPresent(Bool.self, forKey: .armed) ?? false
        triggerCount = try c.decodeIfPresent(Int.self, forKey: .triggerCount) ?? 0
        if !c.contains(.condition) || !c.contains(.repeatMode) || !c.contains(.triggerCount) {
            enabled = false; armed = false
        }
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        lastCheckedAt = try c.decodeIfPresent(Date.self, forKey: .lastCheckedAt)
        stateNote = try c.decodeIfPresent(String.self, forKey: .stateNote)
    }
}

/// 统一备份文件（带版本号）：自选、模拟账含成交记录、提醒、主题；
/// holdings（真实持仓导入）与 priceAlerts 为可选新字段，旧备份没有时为 nil，
/// 解码不丢数据；新备份含这两项。
struct BackupPayload: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var watchlist: [StockRef]
    var accounts: [PaperAccount]
    var reminders: [ReminderItem]
    var theme: String
    var holdings: [Position]? = nil
    var priceAlerts: [PriceAlert]? = nil
    /// 已确认港股每手股数（键 HK:00700）；旧备份无此字段=nil，全部按未确认处理
    var hkLotSizes: [String: Int]? = nil
    var ledger: AccountStatePackage? = nil
}

struct NewsItem: Identifiable {
    var id = UUID()
    var title: String
    var time: String
    var url: String = ""            // 公告原文链接（拿不到为空，不编造）
    var body: String? = nil         // 公告正文（专题源通常只给标题，拿不到为 nil）
    var stockName: String = ""
    var stockCode: String = ""
    var source: String = ""          // 来源标注（官方/专题），界面同显
    var official: Bool = false       // 巨潮/交易所官方披露
}

enum Store {
    #if DEBUG
    static var testDefaults: UserDefaults?
    #endif
    private static var defaults: UserDefaults {
        #if DEBUG
        if let testDefaults { return testDefaults }
        #endif
        return .standard
    }
    static func load<T: Decodable>(_ key: String, _ fallback: T) -> T {
        guard let d = defaults.data(forKey: key),
              let v = try? JSONDecoder().decode(T.self, from: d) else { return fallback }
        return v
    }
    static func save<T: Encodable>(_ key: String, _ value: T) {
        if let d = try? JSONEncoder().encode(value) {
            defaults.set(d, forKey: key)
        }
    }
}

struct SignalItem: Identifiable {
    var stock: StockRef
    var action: String      // 要买 / 要卖 / 不动
    var reason: String
    var rule: String = "双均线（5日上穿/下穿20日）"
    var asOf: String = ""           // 依据的K线最后日期
    var limitation: String = "均线信号会滞后，震荡市容易反复打脸；只作研究，不是买卖建议。"
    var id: String { stock.id }
}

struct ReminderItem: Codable, Identifiable {
    var id = UUID()
    var text: String
    var date: String
    var read: Bool = false
    var dedupKey: String? = nil  // 去重键（同股票同类型同日/同事件只一条）；旧数据为 nil
}

struct BoardItem: Identifiable {
    var name: String
    var changePct: Double
    var amountYi: Double? = nil   // 板块成交额（亿，新浪专题；不是主力净流入）
    var leader: String = ""       // 领涨股名称（新浪专题）
    var id: String { name }
}

struct BillItem: Identifiable {
    var code: String
    var name: String
    var date: String
    var reason: String
    var netAmt: Double
    var id: String { code + date + reason }
}

struct CalendarItem: Identifiable {
    var date: String
    var title: String
    var kind: String        // 数据 / 议息 / 解禁
    var announcementDate: String? = nil
    var id: String { date + title }
}

struct HealthCheck {
    var score: Int          // 0-100 五维平均
    var trend: Int
    var momentum: Int
    var valuation: Int
    var quality: Int
    var risk: Int
    var pe: Double?
    var pb: Double?
    var roe: Double?
    var note: String
}

struct MarketMood {
    var turnoverYi: Double? = nil     // 两市成交额（亿，新浪专题）
    var limitUp: Int? = nil           // 涨停家数（东财 push2ex 专题）
    var limitDown: Int? = nil
    var poolDate: String = ""         // 涨跌停池数据日期
    var marginYi: Double? = nil       // 融资余额（亿，东财数据中心专题）
    var marginDate: String = ""
    var upCount: Int? = nil           // 上涨家数（沪深合计，东财专题指数家数字段）
    var downCount: Int? = nil         // 下跌家数
    var flatCount: Int? = nil         // 平盘家数
    var northNote: String = ""
    var sourceNote: String = ""       // 实际来源标注
    var problemNote: String? = nil    // 哪几项暂取不到，如实上报不静默
}

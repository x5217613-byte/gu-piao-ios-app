import Foundation

struct StockRef: Codable, Identifiable, Hashable {
    var code: String          // 6位代码，如 510300
    var name: String
    var id: String { code }
    /// 腾讯/新浪代码前缀：北交所 bj（43/83/87/92 开头），沪市 sh，深市 sz
    var marketPrefix: String {
        if code.hasPrefix("43") || code.hasPrefix("83") || code.hasPrefix("87") || code.hasPrefix("92") {
            return "bj"
        }
        let sh = code.hasPrefix("5") || code.hasPrefix("6") || code.hasPrefix("9")
        return sh ? "sh" : "sz"
    }
    // 东财 secid（第三源/K线/专题用）：沪市 1.，深市/北交所 0.
    var secid: String { "\(marketPrefix == "sh" ? 1 : 0).\(code)" }
    static func infer(code: String) -> StockRef {
        let known = ["510300": "沪深300ETF", "600519": "贵州茅台", "000001": "平安银行",
                     "588000": "科创50ETF", "159915": "创业板ETF", "510500": "中证500ETF"]
        return StockRef(code: code, name: known[code] ?? code)
    }
}

struct Quote: Identifiable {
    var code: String
    var name: String
    var price: Double
    var changePct: Double
    /// 昨收（全校验用：缺失/异常或涨跌幅与昨收对不上都不可触发）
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
    var id: String { code }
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
    var id: String { code }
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
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        cash = try c.decode(Double.self, forKey: .cash)
        principal = try c.decode(Double.self, forKey: .principal)
        positions = try c.decodeIfPresent([Position].self, forKey: .positions) ?? []
        trades = try c.decodeIfPresent([TradeRecord].self, forKey: .trades) ?? []
    }
}

/// 统一备份文件（带版本号）：自选、模拟账含成交记录、提醒、主题
struct BackupPayload: Codable {
    var version: Int = 1
    var exportedAt: Date = Date()
    var watchlist: [StockRef]
    var accounts: [PaperAccount]
    var reminders: [ReminderItem]
    var theme: String
}

struct NewsItem: Identifiable {
    var id = UUID()
    var title: String
    var time: String
}

enum Store {
    static func load<T: Decodable>(_ key: String, _ fallback: T) -> T {
        guard let d = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode(T.self, from: d) else { return fallback }
        return v
    }
    static func save<T: Encodable>(_ key: String, _ value: T) {
        if let d = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(d, forKey: key)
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
    var id: String { stock.code }
}

struct ReminderItem: Codable, Identifiable {
    var id = UUID()
    var text: String
    var date: String
    var read: Bool = false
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
    var northNote: String = ""
    var sourceNote: String = ""       // 实际来源标注
    var problemNote: String? = nil    // 哪几项暂取不到，如实上报不静默
}

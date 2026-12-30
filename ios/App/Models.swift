import Foundation

struct StockRef: Codable, Identifiable, Hashable {
    var code: String          // 6位代码，如 510300
    var name: String
    var id: String { code }
    // 东财 secid：沪市 1.，深市 0.
    var secid: String {
        let sh = code.hasPrefix("5") || code.hasPrefix("6") || code.hasPrefix("9")
        return "\(sh ? 1 : 0).\(code)"
    }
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
    var id: String { code }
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

struct PaperAccount: Codable, Identifiable {
    var id: UUID = UUID()
    var name: String
    var cash: Double
    var principal: Double
    var positions: [Position] = []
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
    var inflow: Double      // 主力净流入（元）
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
    var turnoverYi: Double? = nil     // 两市成交额（亿）
    var upCount: Int? = nil
    var downCount: Int? = nil
    var limitUp: Int? = nil
    var limitDown: Int? = nil
    var marginYi: Double? = nil       // 融资余额（亿）
    var marginDate: String = ""
    var northNote: String = ""
}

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

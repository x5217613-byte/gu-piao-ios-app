import Foundation

/// 免费行情：东方财富公开接口（延迟，非逐笔）。失败如实抛错，界面保留上次数据并标注。
enum QuoteService {
    static func quotes(for stocks: [StockRef]) async throws -> [Quote] {
        guard !stocks.isEmpty else { return [] }
        let secids = stocks.map(\.secid).joined(separator: ",")
        let url = URL(string: "https://push2.eastmoney.com/api/qt/ulist.np/get?fltt=2&fields=f12,f14,f2,f3&secids=\(secids)")!
        let (data, _) = try await URLSession.shared.data(from: url)
        struct Resp: Decodable {
            struct Body: Decodable {
                struct Diff: Decodable { let f12: String; let f14: String; let f2: Double?; let f3: Double? }
                let diff: [Diff]?
            }
            let data: Body?
        }
        let resp = try JSONDecoder().decode(Resp.self, from: data)
        return (resp.data?.diff ?? []).map {
            Quote(code: $0.f12, name: $0.f14, price: $0.f2 ?? 0, changePct: $0.f3 ?? 0)
        }
    }

    /// 国际指数（消息面）：标普/纳指/恒生/日经/美元/离岸人民币/黄金/原油
    static func indices() async throws -> [Quote] {
        let pairs = [("100.SPX", "标普500"), ("100.NDX", "纳斯达克"), ("100.HSI", "恒生"),
                     ("100.N225", "日经225"), ("100.UDI", "美元指数"), ("133.USDCNH", "离岸人民币"),
                     ("101.GC00Y", "黄金"), ("102.CL00Y", "原油")]
        let secids = pairs.map(\.0).joined(separator: ",")
        let url = URL(string: "https://push2.eastmoney.com/api/qt/ulist.np/get?fltt=2&fields=f12,f14,f2,f3&secids=\(secids)")!
        let (data, _) = try await URLSession.shared.data(from: url)
        struct Resp: Decodable {
            struct Body: Decodable {
                struct Diff: Decodable { let f12: String; let f14: String; let f2: Double?; let f3: Double? }
                let diff: [Diff]?
            }
            let data: Body?
        }
        let resp = try JSONDecoder().decode(Resp.self, from: data)
        return (resp.data?.diff ?? []).map {
            Quote(code: $0.f12, name: $0.f14, price: $0.f2 ?? 0, changePct: $0.f3 ?? 0)
        }
    }

    static func klines(for stock: StockRef, limit: Int = 750) async throws -> [KLine] {
        let url = URL(string: "https://push2his.eastmoney.com/api/qt/stock/kline/get?secid=\(stock.secid)&fields1=f1&fields2=f51,f53&klt=101&fqt=1&beg=0&end=20500101")!
        let (data, _) = try await URLSession.shared.data(from: url)
        struct Resp: Decodable {
            struct Body: Decodable { let klines: [String]? }
            let data: Body?
        }
        let resp = try JSONDecoder().decode(Resp.self, from: data)
        let lines = (resp.data?.klines ?? []).compactMap { s -> KLine? in
            let p = s.split(separator: ",")
            guard p.count >= 2, let c = Double(p[1]) else { return nil }
            return KLine(date: String(p[0]), close: c)
        }
        return Array(lines.suffix(limit))
    }

    /// 财经快讯（东财公开接口）；失败返回空，界面如实标注。
    static func fastNews() async -> [NewsItem] {
        let url = URL(string: "https://np-weblist.eastmoney.com/comm/web/getFastNewsList?client=web&biz=web_724&fastColumn=102&pageSize=20&req_trace=1")!
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return [] }
        struct Resp: Decodable {
            struct Body: Decodable {
                struct Item: Decodable { let title: String?; let summary: String?; let showTime: String? }
                let fastNewsList: [Item]?
            }
            let data: Body?
        }
        guard let resp = try? JSONDecoder().decode(Resp.self, from: data) else { return [] }
        return (resp.data?.fastNewsList ?? []).compactMap {
            let t = $0.title ?? $0.summary ?? ""
            return t.isEmpty ? nil : NewsItem(title: t, time: $0.showTime ?? "")
        }
    }
}

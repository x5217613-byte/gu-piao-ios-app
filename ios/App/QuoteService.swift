import Foundation

/// 免费行情：东方财富公开接口（延迟，非逐笔）。失败如实抛错，界面保留上次数据并标注。
enum QuoteService {
    static func quotes(for stocks: [StockRef]) async throws -> [Quote] {
        guard !stocks.isEmpty else { return [] }
        let secids = stocks.map(\.secid).joined(separator: ",")
        let url = URL(string: "https://push2.eastmoney.com/api/qt/ulist.np/get?fltt=2&fields=f12,f14,f2,f3,f124&secids=\(secids)")!
        let (data, _) = try await URLSession.shared.data(from: url)
        struct Resp: Decodable {
            struct Body: Decodable {
                struct Diff: Decodable { let f12: String; let f14: String; let f2: Double?; let f3: Double?; let f124: Double? }
                let diff: [Diff]?
            }
            let data: Body?
        }
        let resp = try JSONDecoder().decode(Resp.self, from: data)
        let now = Date()
        return (resp.data?.diff ?? []).compactMap { d in
            // 价格缺失/为0视为无数据，不拿0价覆盖旧行情
            guard let price = d.f2, price > 0 else { return nil }
            let qt = (d.f124 ?? 0) > 0 ? Date(timeIntervalSince1970: d.f124 ?? 0) : nil
            return Quote(code: d.f12, name: d.f14, price: price,
                         changePct: d.f3 ?? 0, quoteTime: qt, fetchedAt: now)
        }
    }

    /// 国际指数（消息面）：标普/纳指/恒生/日经/美元/离岸人民币/黄金/原油
    static func indices() async throws -> [Quote] {
        let pairs = [("100.SPX", "标普500"), ("100.NDX", "纳斯达克"), ("100.HSI", "恒生"),
                     ("100.N225", "日经225"), ("100.UDI", "美元指数"), ("133.USDCNH", "离岸人民币"),
                     ("101.GC00Y", "黄金"), ("102.CL00Y", "原油")]
        let secids = pairs.map(\.0).joined(separator: ",")
        let url = URL(string: "https://push2.eastmoney.com/api/qt/ulist.np/get?fltt=2&fields=f12,f14,f2,f3,f124&secids=\(secids)")!
        let (data, _) = try await URLSession.shared.data(from: url)
        struct Resp: Decodable {
            struct Body: Decodable {
                struct Diff: Decodable { let f12: String; let f14: String; let f2: Double?; let f3: Double?; let f124: Double? }
                let diff: [Diff]?
            }
            let data: Body?
        }
        let resp = try JSONDecoder().decode(Resp.self, from: data)
        let now = Date()
        return (resp.data?.diff ?? []).compactMap { d in
            // 价格缺失/为0视为无数据，不拿0价覆盖旧行情
            guard let price = d.f2, price > 0 else { return nil }
            let qt = (d.f124 ?? 0) > 0 ? Date(timeIntervalSince1970: d.f124 ?? 0) : nil
            return Quote(code: d.f12, name: d.f14, price: price,
                         changePct: d.f3 ?? 0, quoteTime: qt, fetchedAt: now)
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

extension QuoteService {
    static func json(_ urlString: String) async -> [String: Any]? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        req.setValue("https://quote.eastmoney.com/", forHTTPHeaderField: "Referer")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { return nil }
        return dict
    }

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// 板块轮动：行业板块涨幅前10 / 跌幅前5（东财，延迟）
    static func boards() async -> (top: [BoardItem], bottom: [BoardItem]) {
        func fetch(po: Int, pz: Int) async -> [BoardItem] {
            let u = "https://push2.eastmoney.com/api/qt/clist/get?pn=1&pz=\(pz)&po=\(po)&np=1&fltt=2&invt=2&fid=f3&fs=m:90+t:2&fields=f14,f3,f62"
            guard let root = await json(u),
                  let data = root["data"] as? [String: Any],
                  let diff = data["diff"] as? [[String: Any]] else { return [] }
            return diff.compactMap { d in
                guard let name = d["f14"] as? String else { return nil }
                return BoardItem(name: name, changePct: num(d["f3"]) ?? 0, inflow: num(d["f62"]) ?? 0)
            }
        }
        async let top = fetch(po: 1, pz: 10)
        async let bottom = fetch(po: 0, pz: 5)
        return await (top, bottom)
    }

    /// 龙虎榜：最近交易日净买入靠前（东财数据中心）
    static func billboard() async -> [BillItem] {
        let u = "https://datacenter-web.eastmoney.com/api/data/v1/get?reportName=RPT_DAILYBILLBOARD_DETAILSNEW&columns=SECURITY_CODE,SECURITY_NAME_ABBR,TRADE_DATE,EXPLANATION,BILLBOARD_NET_AMT&pageSize=60&sortColumns=TRADE_DATE,BILLBOARD_NET_AMT&sortTypes=-1,-1"
        guard let root = await json(u),
              let result = root["result"] as? [String: Any],
              let rows = result["data"] as? [[String: Any]] else { return [] }
        let latest = (rows.first?["TRADE_DATE"] as? String) ?? ""
        return rows.filter { ($0["TRADE_DATE"] as? String) == latest }.prefix(15).map { r in
            BillItem(code: r["SECURITY_CODE"] as? String ?? "",
                     name: r["SECURITY_NAME_ABBR"] as? String ?? "",
                     date: String(latest.prefix(10)),
                     reason: r["EXPLANATION"] as? String ?? "",
                     netAmt: num(r["BILLBOARD_NET_AMT"]) ?? 0)
        }
    }

    /// 资金面与情绪：两市成交/涨跌家数/涨跌停家数/融资余额
    static func mood() async -> MarketMood {
        var m = MarketMood()
        let idx = "https://push2.eastmoney.com/api/qt/ulist.np/get?fltt=2&fields=f6,f104,f105&secids=1.000001,0.399001"
        if let root = await json(idx),
           let data = root["data"] as? [String: Any],
           let diff = data["diff"] as? [[String: Any]], !diff.isEmpty {
            m.turnoverYi = diff.reduce(0) { $0 + (num($1["f6"]) ?? 0) } / 1e8
            m.upCount = diff.reduce(0) { $0 + Int(num($1["f104"]) ?? 0) }
            m.downCount = diff.reduce(0) { $0 + Int(num($1["f105"]) ?? 0) }
        }
        let fmt = DateFormatter(); fmt.dateFormat = "yyyyMMdd"
        for back in 0...4 {
            let day = fmt.string(from: Date().addingTimeInterval(Double(-back) * 86400))
            let zt = "https://push2ex.eastmoney.com/getTopicZTPool?ut=7eea3edcaed734bea9cbfc24409ed989&dpt=wz.ztzt&Pageindex=0&pagesize=1&sort=fbt:asc&date=\(day)"
            if let root = await json(zt), let data = root["data"] as? [String: Any],
               let tc = num(data["tc"]), tc > 0 {
                m.limitUp = Int(tc)
                let dt = "https://push2ex.eastmoney.com/getTopicDTPool?ut=7eea3edcaed734bea9cbfc24409ed989&dpt=wz.ztzt&Pageindex=0&pagesize=1&sort=fund:asc&date=\(day)"
                if let r2 = await json(dt), let d2 = r2["data"] as? [String: Any] {
                    m.limitDown = Int(num(d2["tc"]) ?? 0)
                }
                break
            }
        }
        let rz = "https://datacenter-web.eastmoney.com/api/data/v1/get?reportName=RPTA_RZRQ_LSHJ&columns=DIM_DATE,RZYE&pageSize=1&sortColumns=DIM_DATE&sortTypes=-1"
        if let root = await json(rz), let result = root["result"] as? [String: Any],
           let row = (result["data"] as? [[String: Any]])?.first {
            m.marginYi = (num(row["RZYE"]) ?? 0) / 1e8
            m.marginDate = String(((row["DIM_DATE"] as? String) ?? "").prefix(10))
        }
        m.northNote = "北向资金已改为季度披露，不再公布每日净买入"
        return m
    }

    /// 个股估值字段：PE/PB/ROE（ETF 无此数据，如实返回 nil）
    static func valuation(for stock: StockRef) async -> (pe: Double?, pb: Double?, roe: Double?) {
        let u = "https://push2.eastmoney.com/api/qt/stock/get?secid=\(stock.secid)&fields=f162,f167,f173"
        guard let root = await json(u), let data = root["data"] as? [String: Any] else {
            return (nil, nil, nil)
        }
        return (num(data["f162"]), num(data["f167"]), num(data["f173"]))
    }

    /// 自选公告（东财）
    static func announcements(for stock: StockRef) async -> [NewsItem] {
        let u = "https://np-anotice-stock.eastmoney.com/api/security/ann?sr=-1&page_size=10&page_index=1&ann_type=A&client_source=web&stock_list=\(stock.code)"
        guard let root = await json(u), let data = root["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let title = item["title"] as? String else { return nil }
            return NewsItem(title: title, time: String(((item["notice_date"] as? String) ?? "").prefix(10)))
        }
    }

    /// 未来解禁（自选优先展示由界面过滤；这里取全市场近期大额）
    static func liftCalendar(days: Int = 30) async -> [CalendarItem] {
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        let today = fmt.string(from: Date())
        let u = "https://datacenter-web.eastmoney.com/api/data/v1/get?reportName=RPT_LIFT_STAGE&columns=SECURITY_CODE,SECURITY_NAME_ABBR,FREE_DATE,LIFT_MARKET_CAP&pageSize=200&sortColumns=FREE_DATE,LIFT_MARKET_CAP&sortTypes=1,-1&filter=(FREE_DATE%3E%3D%27\(today)%27)"
        guard let root = await json(u), let result = root["result"] as? [String: Any],
              let rows = result["data"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        var out: [CalendarItem] = []
        for r in rows {
            let date = String(((r["FREE_DATE"] as? String) ?? "").prefix(10))
            guard !seen.contains(date) else { continue }
            seen.insert(date)
            let name = r["SECURITY_NAME_ABBR"] as? String ?? ""
            let capWan = num(r["LIFT_MARKET_CAP"]) ?? 0   // 万元
            out.append(CalendarItem(date: date,
                                    title: "解禁：\(name)等，市值约\(String(format: "%.0f", capWan / 10000))亿",
                                    kind: "解禁"))
            if out.count >= 10 { break }
        }
        return out
    }

    /// 按名称搜股票（东财公开搜索接口）：截图只有名称时反查代码。查不到返回 nil。
    static func searchStock(_ keyword: String) async -> StockRef? {
        let kw = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let u = "https://searchapi.eastmoney.com/api/suggest/get?input=\(kw)&type=14&token=D43BF722C8E33BDC906FB84D85E326E8&count=8"
        guard let root = await json(u),
              let table = root["QuotationCodeTable"] as? [String: Any],
              let rows = table["Data"] as? [[String: Any]] else { return nil }
        let valid = rows.compactMap { r -> StockRef? in
            guard let code = r["Code"] as? String, WatchlistOCR.isValidCode(code),
                  let name = r["Name"] as? String, !name.isEmpty else { return nil }
            return StockRef(code: code, name: name)
        }
        // 名称完全一致的优先，其次名称包含关键词的第一个
        return valid.first { $0.name == keyword }
            ?? valid.first { $0.name.contains(keyword) || keyword.contains($0.name) }
    }

    /// 重要日历：按惯例窗口生成（标预计），不编造具体数值
    static func macroCalendar() -> [CalendarItem] {
        var items: [CalendarItem] = []
        let cal = Calendar.current
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        for offset in 0..<45 {
            guard let day = cal.date(byAdding: .day, value: offset, to: Date()) else { continue }
            let d = cal.component(.day, from: day)
            let wd = cal.component(.weekday, from: day)   // 1=周日
            let s = fmt.string(from: day)
            if d == 9 || d == 10 { items.append(CalendarItem(date: s, title: "预计公布 CPI/PPI（惯例窗口）", kind: "数据")) }
            if d == 20 { items.append(CalendarItem(date: s, title: "LPR 报价日", kind: "数据")) }
            if d >= 1 && d <= 7 && wd == 6 { items.append(CalendarItem(date: s, title: "预计美国非农就业（惯例窗口）", kind: "海外")) }
            if d >= 10 && d <= 14 && wd == 4 { items.append(CalendarItem(date: s, title: "预计美国 CPI（惯例窗口）", kind: "海外")) }
        }
        return items
    }
}

import Foundation

/// 一次报价刷新结果：逐只行情 + 来源汇总 + 问题说明（缺失/冲突/过期如实上报，不静默）
struct QuoteBatch {
    var quotes: [Quote] = []
    var sourceSummary: String = ""
    var problemNote: String? = nil
}

/// 免费行情（延迟，非逐笔）：报价走腾讯+新浪双源互备、交叉验证，
/// 校验与合并口径统一在 QuoteValidation（价差容忍 max(0.01元, 两源较低价×0.1%) 同空间，不用均价；
/// 东财第三源只诊断不裁决不补位，冲突仍暂停信号/模拟成交；单源过全校验
/// 才可触发；新鲜度分开：交易时段可展示滞后≤15分钟、可触发滞后≤3分钟，
/// 3–15分钟只展示暂停触发；缓存不算一源）。专题与空间对齐：国际/两市成交额/板块走新浪，东财只作第三源诊断及
/// K线/快讯/公告/数据中心/涨停池等专题（延迟、许可未确认）。
/// 2026-12-31 实测：腾讯 web.sqt.gtimg.cn、新浪 hq.sinajs.cn 均返回 GBK 文本；
/// 东财 push2 当时 502，故报价不再以东财为唯一来源。
enum QuoteService {
    static func quotes(for stocks: [StockRef]) async throws -> QuoteBatch {
        guard !stocks.isEmpty else { return QuoteBatch() }
        let now = Date()
        // 双源并发拉取，任一源挂了另一源照常工作（互备）；请求绕开 HTTP 缓存，
        // 缓存响应不算一源（见 fetchGBK / eastmoneyQuotes 的 cachePolicy）
        async let tencentTask = tencentQuotes(for: stocks, now: now)
        async let sinaTask = sinaQuotes(for: stocks, now: now)
        let tencent = await tencentTask
        let sina = await sinaTask

        // 东财第三源只在双源冲突/双源都不可用时请来诊断，诊断不改变暂停结论；
        // 双源一致或单源已过全校验时不请求，它也不算报价来源
        let needDiagnostic = stocks.filter {
            QuoteValidation.needsDiagnostic(tencent: tencent[$0.id], sina: sina[$0.id],
                                            stock: $0, now: now)
        }
        var eastmoney: [String: Quote] = [:]
        if !needDiagnostic.isEmpty {
            eastmoney = (try? await eastmoneyQuotes(for: needDiagnostic, now: now)) ?? [:]
        }

        var merged: [String: Quote] = [:]
        for stock in stocks {
            if let q = QuoteValidation.merge(stock: stock,
                                             tencent: tencent[stock.id],
                                             sina: sina[stock.id],
                                             eastmoneyDiagnostic: eastmoney[stock.id],
                                             now: now) {
                merged[stock.id] = q
            }
        }

        let out = stocks.compactMap { merged[$0.id] }
        guard !out.isEmpty else { throw URLError(.badServerResponse) }
        var parts: [String] = []
        let verified = out.filter { $0.source == "腾讯+新浪" && $0.trusted }.count
        let single = out.filter { ($0.source == "腾讯" || $0.source == "新浪") && $0.trusted }.count
        let diagnostic = out.filter { $0.source.contains("仅诊断") }.count
        let displayOnly = out.filter { !$0.trusted && $0.crossNote.contains("可展示、不可触发") }.count
        let untrusted = out.filter { !$0.trusted }.count - displayOnly
        if verified > 0 { parts.append("腾讯+新浪双源一致 \(verified)只") }
        if single > 0 { parts.append("单源过全校验 \(single)只") }
        if diagnostic > 0 { parts.append("东财第三源仅诊断 \(diagnostic)只（不触发）") }
        if displayOnly > 0 { parts.append("滞后超过3分钟仅展示暂停触发 \(displayOnly)只") }
        if untrusted > 0 { parts.append("不可信暂停触发 \(untrusted)只") }
        let missing = stocks.filter { merged[$0.id] == nil }
        var problems: [String] = []
        if !missing.isEmpty { problems.append("双源都没拉到可用行情：\(missing.map(\.name).joined(separator: "、"))，显示上次缓存（仅供参考，暂停触发）") }
        problems += out.filter { !$0.trusted }.map { "\($0.name)\($0.crossNote)" }
        return QuoteBatch(quotes: out,
                          sourceSummary: parts.joined(separator: " · "),
                          problemNote: problems.isEmpty ? nil : problems.joined(separator: "；"))
    }

    private static func beijingFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = format
        return f
    }

    /// GBK 文本接口通用抓取（腾讯/新浪都是 GBK）；失败/非200返回 nil，由另一源互备。
    /// 绕开 HTTP 缓存：缓存响应不算一源，不能拿它过单源全校验。
    private static func fetchGBK(_ urlString: String, referer: String) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        // 真机 5G 下源站偶发超时/拦截：浏览器式请求头 + 失败重试一次（仍限频、不绕过限流）
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 12)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
            req.setValue(referer, forHTTPHeaderField: "Referer")
            req.setValue("*/*", forHTTPHeaderField: "Accept")
            req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { continue }
            let gbk = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            if let text = String(data: data, encoding: gbk), !text.isEmpty { return text }
        }
        return nil
    }

    /// 腾讯报价：v_sh510300="1~名称~510300~现价~昨收~今开~成交量~...~20261231114614~涨跌~涨跌幅~..."
    /// 字段：1名称 2代码 3现价 4昨收 6成交量(手) 30时间(yyyyMMddHHmmss) 32涨跌幅；无效代码整行不返回。
    /// 停牌时现价可能为0、成交量为0：保留该行（显示昨收），由全校验判停牌暂停触发，不静默当缺失。
    /// 节点用 web.sqt.gtimg.cn（2026-12-31 实测可达；qt.gtimg.cn 当时超时）。
    private static func tencentQuotes(for stocks: [StockRef], now: Date) async -> [String: Quote] {
        let list = stocks.map { "\($0.marketPrefix)\($0.code)" }.joined(separator: ",")
        var out: [String: Quote] = [:]
        if let text = await fetchGBK("https://web.sqt.gtimg.cn/q=\(list)",
                                     referer: "https://gu.qq.com/") {
            out = parseTencentQuotes(text, stocks: stocks, now: now)
        }
        // 真机实测批量响应偶发只回 ETF、个股行缺失：缺的逐只补拉（备用节点 qt.gtimg.cn）
        for stock in stocks where out[stock.id] == nil {
            let key = "\(stock.marketPrefix)\(stock.code)"
            for host in ["web.sqt.gtimg.cn", "qt.gtimg.cn"] {
                if let text = await fetchGBK("https://\(host)/q=\(key)",
                                             referer: "https://gu.qq.com/"),
                   let q = parseTencentQuotes(text, stocks: [stock], now: now)[stock.id] {
                    out[stock.id] = q; break
                }
            }
        }
        return out
    }

    /// 腾讯报价解析（A股与港股字段同位：1名称 2代码 3现价 4昨收 6成交量 30时间；
    /// 港股时间可能是 yyyy/MM/dd HH:mm:ss，两种格式都认，认不出时间未知不可触发）。
    /// 按请求的自选逐只对号（带市场），源站多给/串行不进结果。
    static func parseTencentQuotes(_ text: String, stocks: [StockRef], now: Date) -> [String: Quote] {
        let wanted = Dictionary(uniqueKeysWithValues: stocks.map { ("\($0.marketPrefix)\($0.code)", $0) })
        let fmtA = beijingFormatter("yyyyMMddHHmmss")
        let fmtHK = beijingFormatter("yyyy/MM/dd HH:mm:ss")
        let fmtHK2 = beijingFormatter("yyyy-MM-dd HH:mm:ss")
        var out: [String: Quote] = [:]
        for line in text.split(separator: ";") {
            guard let eq = line.firstIndex(of: "="),
                  let payload = quotedPayload(String(line)) else { continue }
            // 变量名 v_sh510300 / v_hk00700，去掉 v_ 前缀对号
            var key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            if key.hasPrefix("v_") { key = String(key.dropFirst(2)) }
            guard let stock = wanted[key] else { continue }
            let f = payload.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 33, f[2] == stock.code,
                  let rawPrice = Double(f[3]), rawPrice >= 0,
                  let prev = Double(f[4]) else { continue }
            let price = rawPrice > 0 ? rawPrice : prev
            guard price > 0 else { continue }
            let pct = prev > 0 ? (price - prev) / prev * 100 : (Double(f[32]) ?? 0)
            let qt = fmtA.date(from: f[30]) ?? fmtHK.date(from: f[30]) ?? fmtHK2.date(from: f[30])
            var q = Quote(code: stock.code, name: f[1], price: price, changePct: pct,
                          open: Double(f[5]), high: f.count > 33 ? Double(f[33]) : nil,
                          low: f.count > 34 ? Double(f[34]) : nil,
                          prevClose: prev, volume: Double(f[6]),
                          quoteTime: qt, fetchedAt: now, source: "腾讯")
            q.market = stock.market
            out[stock.id] = q
        }
        return out
    }

    /// 新浪报价：var hq_str_sh510300="名称,今开,昨收,现价,最高,最低,...,2026-12-31,11:30:00,00,";
    /// 字段：0名称 2昨收 3现价 8成交量(股) 30日期 31时间；无效代码返回空串。须带新浪 Referer。
    /// 停牌时现价为0、成交量为0：保留该行（显示昨收），由全校验判停牌暂停触发。
    private static func sinaQuotes(for stocks: [StockRef], now: Date) async -> [String: Quote] {
        let list = stocks.map { "\($0.marketPrefix)\($0.code)" }.joined(separator: ",")
        var out: [String: Quote] = [:]
        if let text = await fetchGBK("https://hq.sinajs.cn/list=\(list)",
                                     referer: "https://finance.sina.com.cn/") {
            out = parseSinaQuotes(text, stocks: stocks, now: now)
        }
        // 批量缺行时逐只补拉（同腾讯口径），不让整批缺失冒充个股无数据
        for stock in stocks where out[stock.id] == nil {
            let key = "\(stock.marketPrefix)\(stock.code)"
            if let text = await fetchGBK("https://hq.sinajs.cn/list=\(key)",
                                         referer: "https://finance.sina.com.cn/"),
               let q = parseSinaQuotes(text, stocks: [stock], now: now)[stock.id] {
                out[stock.id] = q
            }
        }
        return out
    }

    /// 新浪报价解析：A股 0名称 2昨收 3现价 8成交量(股) 30日期 31时间；
    /// 港股 0英文名 1中文名 2今开 3昨收 6现价 12成交量，日期/时间在尾部字段，
    /// 按 yyyy-MM-dd 与 HH:mm:ss 形状扫描提取，扫不到时间未知不可触发。
    /// 按请求的自选逐只对号（带市场）。
    static func parseSinaQuotes(_ text: String, stocks: [StockRef], now: Date) -> [String: Quote] {
        let wanted = Dictionary(uniqueKeysWithValues: stocks.map { ("\($0.marketPrefix)\($0.code)", $0) })
        let fmt = beijingFormatter("yyyy-MM-dd HH:mm:ss")
        var out: [String: Quote] = [:]
        for line in text.split(separator: ";") {
            guard let eq = line.firstIndex(of: "="),
                  let payload = quotedPayload(String(line)), !payload.isEmpty else { continue }
            var key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            if key.hasPrefix("var hq_str_") { key = String(key.dropFirst("var hq_str_".count)) }
            guard let stock = wanted[key] else { continue }
            let f = payload.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            if stock.market == .hk {
                guard f.count >= 13, !f[1].isEmpty,
                      let rawPrice = Double(f[6]), rawPrice >= 0,
                      let prev = Double(f[3]) else { continue }
                let price = rawPrice > 0 ? rawPrice : prev
                guard price > 0 else { continue }
                let pct = prev > 0 ? (price - prev) / prev * 100 : 0
                let datePart = f.first { $0.count == 10 && $0.filter { $0 == "-" }.count == 2 }
                let timePart = f.first { $0.count == 8 && $0.filter { $0 == ":" }.count == 2 }
                let qt = (datePart != nil && timePart != nil)
                    ? fmt.date(from: "\(datePart!) \(timePart!)") : nil
                var q = Quote(code: stock.code, name: f[1], price: price, changePct: pct,
                              open: Double(f[2]), high: Double(f[4]), low: Double(f[5]),
                              prevClose: prev, volume: Double(f[12]),
                              quoteTime: qt, fetchedAt: now, source: "新浪")
                q.market = .hk
                out[stock.id] = q
            } else {
                guard f.count >= 32, !f[0].isEmpty,
                      let rawPrice = Double(f[3]), rawPrice >= 0,
                      let prev = Double(f[2]) else { continue }
                let price = rawPrice > 0 ? rawPrice : prev
                guard price > 0 else { continue }
                let pct = prev > 0 ? (price - prev) / prev * 100 : 0
                out[stock.id] = Quote(code: stock.code, name: f[0], price: price, changePct: pct,
                                      open: Double(f[1]), high: Double(f[4]), low: Double(f[5]),
                                      prevClose: prev, volume: Double(f[8]),
                                      quoteTime: fmt.date(from: "\(f[30]) \(f[31])"),
                                      fetchedAt: now, source: "新浪")
            }
        }
        return out
    }

    /// 东财报价（第三源·仅诊断）：只在双源冲突/双源都不可用时调用，
    /// 结果只写进说明供排查，不裁决、不补位、不触发信号/模拟成交
    private static func eastmoneyQuotes(for stocks: [StockRef], now: Date) async throws -> [String: Quote] {
        let secids = stocks.map(\.secid).joined(separator: ",")
        // push2 主节点实测 502/302，编号节点 82/1/2 优先、主节点兜底（同涨跌家数口径）
        var data: Data? = nil
        for host in breadthHosts {
            if let d = await fetchData("https://\(host)/api/qt/ulist.np/get?fltt=2&fields=f12,f14,f2,f3,f5,f124&secids=\(secids)",
                                       referer: "https://quote.eastmoney.com/",
                                       eastmoney: true, timeout: 12) {
                data = d; break
            }
        }
        guard let data else { throw URLError(.badServerResponse) }
        struct Resp: Decodable {
            struct Body: Decodable {
                struct Diff: Decodable { let f12: String; let f14: String; let f2: Double?; let f3: Double?; let f5: Double?; let f124: Double? }
                let diff: [Diff]?
            }
            let data: Body?
        }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        var out: [String: Quote] = [:]
        for d in decoded.data?.diff ?? [] {
            guard let price = d.f2, price > 0,
                  let stock = stocks.first(where: { $0.code == d.f12 }) else { continue }
            let qt = (d.f124 ?? 0) > 0 ? Date(timeIntervalSince1970: d.f124 ?? 0) : nil
            var q = Quote(code: d.f12, name: d.f14, price: price,
                          changePct: d.f3 ?? 0, volume: d.f5,
                          quoteTime: qt, fetchedAt: now, source: "东财")
            q.market = stock.market
            out[stock.id] = q
        }
        return out
    }

    /// 取一行里第一对引号内的内容
    private static func quotedPayload(_ line: String) -> String? {
        guard let first = line.firstIndex(of: "\""),
              let last = line.lastIndex(of: "\""), first < last else { return nil }
        return String(line[line.index(after: first)..<last])
    }

    /// 国际指数（消息面，新浪专题，与空间同口径）：标普/纳指/恒生/日经/美元/离岸人民币/黄金/原油。
    /// 新浪 hq.sinajs.cn GBK 文本；取不到抛错，由界面保留旧值并标注失败，不静默当新数据。
    static func indices() async throws -> [Quote] {
        let list = "int_sp500,int_nasdaq,int_hangseng,int_nikkei,DINIW,fx_susdcnh,hf_GC,hf_CL"
        guard let text = await fetchGBK("https://hq.sinajs.cn/list=\(list)",
                                        referer: "https://finance.sina.com.cn/") else {
            throw URLError(.badServerResponse)
        }
        let out = parseSinaIndices(text, fetchedAt: Date())
        guard !out.isEmpty else { throw URLError(.badServerResponse) }
        return out
    }

    /// 新浪变量文本解析：var hq_str_xxx="a,b,c";（与空间 parseSinaVars 同口径，空值跳过）
    static func parseSinaVars(_ text: String) -> [String: [String]] {
        var out: [String: [String]] = [:]
        guard let regex = try? NSRegularExpression(
            pattern: #"hq_str_([A-Za-z0-9_]+)="([^"]*)""#) else { return out }
        let ns = text as NSString
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let key = ns.substring(with: m.range(at: 1))
            let val = ns.substring(with: m.range(at: 2))
            if !key.isEmpty && !val.isEmpty {
                out[key] = val.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            }
        }
        return out
    }

    /// 国际指数解析（字段口径同空间 INTL_DEFS）：
    /// int_*：名称,点位,涨跌,涨跌幅%；hf_*：现价在0、昨收在8；fx_*：时间,现价,...,涨跌幅%在10；
    /// DINIW：时间,现价（源站不给涨跌幅，界面显示「—」，不编造 0%）。
    static func parseSinaIndices(_ text: String, fetchedAt: Date) -> [Quote] {
        let vars = parseSinaVars(text)
        let defs: [(key: String, name: String, kind: String)] = [
            ("int_sp500", "标普500", "int"), ("int_nasdaq", "纳斯达克", "int"),
            ("int_hangseng", "恒生指数", "int"), ("int_nikkei", "日经225", "int"),
            ("DINIW", "美元指数", "diniw"), ("fx_susdcnh", "离岸人民币", "fx"),
            ("hf_GC", "黄金", "hf"), ("hf_CL", "原油", "hf"),
        ]
        return defs.compactMap { def in
            guard let f = vars[def.key] else { return nil }
            func num(_ i: Int) -> Double? { f.indices.contains(i) ? Double(f[i]) : nil }
            let value: Double?
            var pct: Double? = nil
            switch def.kind {
            case "int": value = num(1); pct = num(3)
            case "hf":
                value = num(0)
                if let v = value, let prev = num(8), prev > 0 { pct = (v - prev) / prev * 100 }
            case "fx": value = num(1); pct = num(10)
            default: value = num(1)
            }
            guard let price = value, price.isFinite, price > 0 else { return nil }
            var q = Quote(code: def.key, name: def.name, price: price,
                          changePct: pct ?? 0, quoteTime: nil, fetchedAt: fetchedAt,
                          source: "新浪专题")
            q.crossNote = pct == nil ? "延迟数据，涨跌幅暂无" : "延迟数据"
            q.changeKnown = pct?.isFinite == true
            q.trusted = false   // 专题展示，不参与信号/模拟触发
            return q
        }
    }

    /// 港币兑人民币汇率（新浪专题 fx_，延迟）：优先直盘 fx_shkdcny，
    /// 拿不到用美元兑离岸人民币/美元兑港币交叉；字段口径同 fx_*（时间,现价,...）。
    /// 解析不出或数值不合理（不在0.5–1.5）返回 nil，界面不显示AH溢价，不编造。
    static func hkdToCnyRate(now: Date = Date()) async -> FXRate? {
        let list = "fx_shkdcny,fx_susdcnh,fx_susdhkd"
        guard let text = await fetchGBK("https://hq.sinajs.cn/list=\(list)",
                                        referer: "https://finance.sina.com.cn/")
        else { return nil }
        return parseHkdToCny(text, fetchedAt: now)
    }

    static func parseHkdToCny(_ text: String, fetchedAt: Date) -> FXRate? {
        let vars = parseSinaVars(text)
        func fxValue(_ key: String) -> (rate: Double, time: String)? {
            guard let f = vars[key], f.count > 1, let v = Double(f[1]), v > 0
            else { return nil }
            return (v, f[0])
        }
        let timeText = DataFreshness.timeText(fetchedAt)
        if let direct = fxValue("fx_shkdcny"), direct.rate > 0.5, direct.rate < 1.5 {
            return FXRate(hkdToCny: direct.rate,
                          sourceText: "新浪专题港币兑人民币直盘（延迟），源站时间 \(direct.time.isEmpty ? "未知" : direct.time)，抓取于 \(timeText)，许可未确认",
                          observationTimes: AHPremium.observationDate(direct.time).map { [$0] } ?? [])
        }
        if let cnh = fxValue("fx_susdcnh"), let hkd = fxValue("fx_susdhkd"),
           cnh.rate > 5, cnh.rate < 9, hkd.rate > 7, hkd.rate < 8.5 {
            let rate = cnh.rate / hkd.rate
            guard rate > 0.5, rate < 1.5 else { return nil }
            return FXRate(hkdToCny: rate,
                          sourceText: "新浪专题美元兑离岸人民币/美元兑港币交叉估算（延迟），两个源站时间 \(cnh.time.isEmpty ? "未知" : cnh.time) / \(hkd.time.isEmpty ? "未知" : hkd.time)，抓取于 \(timeText)，许可未确认",
                          observationTimes: {
                              guard let a = AHPremium.observationDate(cnh.time), let b = AHPremium.observationDate(hkd.time) else { return [] }
                              return [a, b]
                          }())
        }
        return nil
    }

    /// 两市成交额（亿）：新浪 s_ 指数格式 名称,点位,涨跌,涨跌幅%,成交量(手),成交额(万元)，
    /// 沪深合计（与空间 fetchIntlAndAmount 同口径）；任一缺失返回 nil，不拿单市冒充两市。
    static func parseSinaTurnoverYi(_ text: String) -> Double? {
        let vars = parseSinaVars(text)
        func amountYi(_ key: String) -> Double? {
            guard let f = vars[key], f.indices.contains(5), let wan = Double(f[5]) else { return nil }
            return wan / 10000
        }
        guard let sh = amountYi("s_sh000001"), let sz = amountYi("s_sz399001") else { return nil }
        return sh + sz
    }

    /// 两市成交额备用源（腾讯指数）：v_sh000001 字段37=成交额(万元)，与新浪 s_ 同值实测一致；
    /// 新浪拉不到时用它，任一市缺失返回 nil，不拿单市冒充两市。
    static func parseTencentTurnoverYi(_ text: String) -> Double? {
        func amountYi(_ key: String) -> Double? {
            for line in text.split(separator: ";") {
                guard line.contains("v_\(key)="), let payload = quotedPayload(String(line)) else { continue }
                let f = payload.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
                guard f.indices.contains(37), let wan = Double(f[37]), wan > 0 else { return nil }
                return wan / 10000
            }
            return nil
        }
        guard let sh = amountYi("sh000001"), let sz = amountYi("sz399001") else { return nil }
        return sh + sz
    }

    /// 涨跌家数节点：push2 主节点实测 502，编号节点 82/1/2 正常，依次尝试（同空间）
    static let breadthHosts = ["82.push2.eastmoney.com", "1.push2.eastmoney.com",
                               "2.push2.eastmoney.com", "push2.eastmoney.com"]

    /// 日K（东财专题，前复权长数据；港股 secid 116.00700 同接口）：报价主源已切腾讯/新浪，K线仍用东财 push2his，
    /// 三个负载节点依次尝试（同空间），限频、查 HTTP 状态、校验返回代码一致。
    static func klines(for stock: StockRef, limit: Int = 750) async throws -> [KLine] {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.path = "/api/qt/stock/kline/get"
        comps.queryItems = [
            URLQueryItem(name: "secid", value: stock.secid),
            URLQueryItem(name: "fields1", value: "f1,f2,f3,f4,f5,f6"),
            URLQueryItem(name: "fields2", value: "f51,f52,f53,f54,f55,f56,f57,f58,f59,f60,f61"),
            URLQueryItem(name: "klt", value: "101"),
            URLQueryItem(name: "fqt", value: "1"),
            URLQueryItem(name: "beg", value: "0"),
            URLQueryItem(name: "end", value: "20500101"),
        ]
        struct Resp: Decodable {
            struct Body: Decodable { let code: String?; let klines: [String]? }
            let data: Body?
        }
        for host in ["push2his.eastmoney.com", "1.push2his.eastmoney.com", "2.push2his.eastmoney.com"] {
            comps.host = host
            guard let url = comps.url else { continue }
            guard let data = await fetchData(url.absoluteString,
                                             referer: "https://quote.eastmoney.com/",
                                             eastmoney: true, timeout: 15),
                  let resp = try? JSONDecoder().decode(Resp.self, from: data),
                  let body = resp.data, body.code == nil || body.code == stock.code,
                  let raw = body.klines, !raw.isEmpty else { continue }
            let lines = raw.compactMap { s -> KLine? in
                let p = s.split(separator: ",")
                guard p.count >= 3, let c = Double(p[2]), c > 0 else { return nil }
                return KLine(date: String(p[0]), close: c)
            }
            if !lines.isEmpty { return Array(lines.suffix(limit)) }
        }
        throw URLError(.badServerResponse)
    }

    /// 财经快讯（东财专题）：失败返回 nil（与「暂无快讯」区分），界面保留旧值并标注。
    static func fastNews() async -> [NewsItem]? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "np-weblist.eastmoney.com"
        comps.path = "/comm/web/getFastNewsList"
        comps.queryItems = [
            URLQueryItem(name: "client", value: "web"),
            URLQueryItem(name: "biz", value: "web_724"),
            URLQueryItem(name: "fastColumn", value: "102"),
            URLQueryItem(name: "sortEnd", value: ""),
            URLQueryItem(name: "pageSize", value: "30"),
            URLQueryItem(name: "req_trace", value: String(Int(Date().timeIntervalSince1970 * 1000))),
        ]
        guard let url = comps.url,
              let data = await fetchData(url.absoluteString,
                                         referer: "https://kuaixun.eastmoney.com/",
                                         eastmoney: true, timeout: 15) else { return nil }
        struct Resp: Decodable {
            struct Body: Decodable {
                struct Item: Decodable { let title: String?; let summary: String?; let showTime: String? }
                let fastNewsList: [Item]?
            }
            let data: Body?
        }
        guard let resp = try? JSONDecoder().decode(Resp.self, from: data),
              let list = resp.data?.fastNewsList else { return nil }
        return list.compactMap { item in
            let title = (item.title?.isEmpty == false) ? item.title! : (item.summary ?? "")
            guard !title.isEmpty else { return nil }
            return NewsItem(title: title, time: item.showTime ?? "")
        }
    }
}

/// 东财专题限频：相邻请求开始时间至少间隔 800ms（同空间 throttledEastmoney 口径），
/// 避免全页刷新时一串专题请求把公开接口打到限流/封禁；被限流即停、不绕过。
actor EastmoneyThrottle {
    static let shared = EastmoneyThrottle()
    private var nextAllowed: Date? = nil
    func reserve() -> TimeInterval {
        let now = Date()
        let start = max(now, nextAllowed ?? now)
        nextAllowed = start.addingTimeInterval(0.8)
        return start.timeIntervalSince(now)
    }
}

extension QuoteService {
    static func waitEastmoneySlot() async {
        let delay = await EastmoneyThrottle.shared.reserve()
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }

    /// 通用抓取：查 HTTP 状态、带超时与正确 Referer；东财专题先过限频槽。
    /// 失败/非 2xx 返回 nil，由调用方如实标注缺失，不拿错误页当数据解析。
    static func fetchData(_ urlString: String, referer: String,
                          eastmoney: Bool, timeout: TimeInterval = 15) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        // 失败重试一次（每次都过东财限频槽）；502/超时在真机与主节点都实测出现过
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 600_000_000) }
            if eastmoney { await waitEastmoneySlot() }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
            req.setValue(referer, forHTTPHeaderField: "Referer")
            req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode), !data.isEmpty else { continue }
            return data
        }
        return nil
    }

    static func json(_ urlString: String, referer: String = "https://quote.eastmoney.com/",
                     eastmoney: Bool = true, timeout: TimeInterval = 15) async -> [String: Any]? {
        guard let data = await fetchData(urlString, referer: referer,
                                         eastmoney: eastmoney, timeout: timeout),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any] else { return nil }
        return dict
    }

    static func num(_ v: Any?) -> Double? {
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty {
            return Double(s)
        }
        return nil
    }

    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = num(v) { return String(format: "%g", n) }
        return ""
    }

    /// 北京时间日期串（push2ex 涨停池/解禁/日历用，时区固定 Asia/Shanghai，不随设备时区漂移）
    static func beijingDayString(offsetDays: Int = 0, now: Date = Date(),
                                 format: String = "yyyyMMdd") -> String {
        beijingFormatter(format).string(from: now.addingTimeInterval(Double(offsetDays) * 86400))
    }

    // MARK: 东财数据中心（datacenter，与空间同口径：source/client 参数、data Referer、限频）

    static func datacenterURLString(host: String, reportName: String, columns: String,
                                    filter: String, sortColumns: String,
                                    sortTypes: String, pageSize: Int) -> String? {
        // 手工百分号编码：filter 里的引号/括号/空格不能原样进 URL
        // （URLComponents 默认不编码单引号，真机上容易被接口拒）
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func enc(_ v: String) -> String {
            v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
        }
        let items: [(String, String)] = [
            ("reportName", reportName), ("columns", columns), ("filter", filter),
            ("sortColumns", sortColumns), ("sortTypes", sortTypes),
            ("pageSize", String(pageSize)), ("pageNumber", "1"),
            ("source", "WEB"), ("client", "WEB"),
        ]
        let query = items.map { "\(enc($0.0))=\(enc($0.1))" }.joined(separator: "&")
        return "https://\(host)/api/data/v1/get?\(query)"
    }

    /// 数据中心响应解析：success=false 或无 result 视为失败（nil），与「成功但零行」区分
    static func parseDatacenterRows(_ root: [String: Any]) -> [[String: Any]]? {
        if let success = root["success"] as? Bool, !success { return nil }
        guard let result = root["result"] as? [String: Any],
              let rows = result["data"] as? [[String: Any]] else { return nil }
        return rows
    }

    static let datacenterHosts = ["datacenter-web.eastmoney.com", "datacenter.eastmoney.com"]

    /// 数据中心旧版接口 URL（/api/data/get?type=&sty=，2026-12-31 实测两节点均可达）：
    /// v1 接口真机偶发失败时作备用路径，返回结构与 v1 相同（result.data）。
    /// 编号子域（1./82.datacenter-web）实测断连，不用。
    static func datacenterLegacyURLString(host: String, reportName: String, columns: String,
                                          filter: String, sortColumns: String,
                                          sortTypes: String, pageSize: Int) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func enc(_ v: String) -> String {
            v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
        }
        let firstSort = sortColumns.split(separator: ",").first.map(String.init) ?? sortColumns
        let firstType = sortTypes.split(separator: ",").first.map(String.init) ?? sortTypes
        let items: [(String, String)] = [
            ("type", reportName), ("sty", columns), ("filter", filter),
            ("st", firstSort), ("sr", firstType),
            ("ps", String(pageSize)), ("p", "1"),
        ]
        let query = items.map { "\(enc($0.0))=\(enc($0.1))" }.joined(separator: "&")
        return "https://\(host)/api/data/get?\(query)"
    }

    /// 数据中心取数：v1 两节点依次试，都失败再试旧版接口两节点（同空间）；
    /// 全失败或零行返回 nil，由调用方标注暂取不到、保留旧值。
    static func datacenterRows(reportName: String, columns: String, filter: String = "",
                               sortColumns: String, sortTypes: String = "-1",
                               pageSize: Int) async -> [[String: Any]]? {
        for host in datacenterHosts {
            guard let url = datacenterURLString(host: host, reportName: reportName,
                                                columns: columns, filter: filter,
                                                sortColumns: sortColumns,
                                                sortTypes: sortTypes, pageSize: pageSize),
                  let root = await json(url, referer: "https://data.eastmoney.com/"),
                  let rows = parseDatacenterRows(root) else { continue }
            if !rows.isEmpty { return rows }
        }
        for host in datacenterHosts {
            guard let url = datacenterLegacyURLString(host: host, reportName: reportName,
                                                      columns: columns, filter: filter,
                                                      sortColumns: sortColumns,
                                                      sortTypes: sortTypes, pageSize: pageSize),
                  let root = await json(url, referer: "https://data.eastmoney.com/"),
                  let rows = parseDatacenterRows(root) else { continue }
            if !rows.isEmpty { return rows }
        }
        return nil
    }

    // MARK: 板块轮动（新浪行业板块，与空间 fetchSectors 同口径）

    /// 新浪板块文本解析：var ... = {"code":"代码,名称,...,涨跌幅%在5,成交额(元)在7,领涨股在12",...}
    /// 返回按涨跌幅降序的全部板块；成交额是成交额，不冒充主力净流入。
    static func parseSinaBoards(_ text: String) -> [BoardItem] {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: String] else { return [] }
        let rows = dict.values.compactMap { raw -> BoardItem? in
            let f = raw.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count > 5, !f[1].isEmpty, let pct = Double(f[5]) else { return nil }
            let amount = f.indices.contains(7) ? Double(f[7]) : nil
            return BoardItem(name: f[1], changePct: pct,
                             amountYi: amount.map { $0 / 1e8 },
                             leader: f.indices.contains(12) ? f[12] : "")
        }
        return rows.sorted { $0.changePct > $1.changePct }
    }

    /// 板块接口节点（2026-12-31 实测四条均可达、字段同位）：
    /// vip/money 两主机 × newSinaHy/newFLJK(industry)，真机单节点失败时依次备用。
    static let boardURLs = [
        "https://vip.stock.finance.sina.com.cn/q/view/newSinaHy.php",
        "https://money.finance.sina.com.cn/q/view/newSinaHy.php",
        "https://vip.stock.finance.sina.com.cn/q/view/newFLJK.php?param=industry",
        "https://money.finance.sina.com.cn/q/view/newFLJK.php?param=industry",
    ]

    /// 板块轮动：行业板块涨幅前10 / 跌幅前5（新浪专题，延迟）；全节点失败返回 nil。
    static func boards() async -> (top: [BoardItem], bottom: [BoardItem])? {
        for url in boardURLs {
            guard let text = await fetchGBK(url, referer: "https://finance.sina.com.cn/")
            else { continue }
            let rows = parseSinaBoards(text)
            if rows.count >= 5 {
                return (Array(rows.prefix(10)), Array(rows.suffix(5).reversed()))
            }
        }
        return nil
    }

    // MARK: 龙虎榜（东财数据中心）

    /// 龙虎榜解析：只留最近交易日；同一股票多条上榜原因合并成一条展示
    /// （原因去重拼接）。各原因的净买额口径不同（窗口/席位不同，实测同股
    /// 多条金额各异、也有完全重复行），相加会误导，故净额取绝对值最大
    /// 一条、不相加，界面明示。按净额降序取前15只。
    static func parseBillboardRows(_ rows: [[String: Any]]) -> [BillItem] {
        let latest = rows.map { String(str($0["TRADE_DATE"]).prefix(10)) }.max() ?? ""
        var byCode: [String: BillItem] = [:]
        var reasonsByCode: [String: [String]] = [:]
        for r in rows where String(str(r["TRADE_DATE"]).prefix(10)) == latest {
            let code = str(r["SECURITY_CODE"])
            guard !code.isEmpty else { continue }
            let reason = str(r["EXPLANATION"])
            if !reason.isEmpty, !(reasonsByCode[code]?.contains(reason) ?? false) {
                reasonsByCode[code, default: []].append(reason)
            }
            let net = num(r["BILLBOARD_NET_AMT"]) ?? 0
            if let prev = byCode[code], abs(prev.netAmt) >= abs(net) { continue }
            byCode[code] = BillItem(code: code,
                                    name: str(r["SECURITY_NAME_ABBR"]),
                                    date: latest, reason: "", netAmt: net)
        }
        return byCode.values
            .map { item in
                var merged = item
                merged.reason = (reasonsByCode[item.code] ?? []).joined(separator: "；")
                return merged
            }
            .sorted { $0.netAmt > $1.netAmt }
            .prefix(15)
            .map { $0 }
    }

    /// 龙虎榜：最近交易日净买入靠前（东财数据中心专题）；失败返回 nil。
    static func billboard() async -> [BillItem]? {
        guard let rows = await datacenterRows(
            reportName: "RPT_DAILYBILLBOARD_DETAILSNEW",
            columns: "SECURITY_CODE,SECURITY_NAME_ABBR,TRADE_DATE,EXPLANATION,BILLBOARD_NET_AMT",
            sortColumns: "TRADE_DATE,BILLBOARD_NET_AMT", sortTypes: "-1,-1",
            pageSize: 60) else { return nil }
        let out = parseBillboardRows(rows)
        return out.isEmpty ? nil : out
    }

    // MARK: 资金面与情绪（两市成交额新浪 + 涨跌停池 push2ex + 融资余额数据中心）

    static func parseLimitPoolCount(_ root: [String: Any]) -> Int? {
        guard let data = root["data"] as? [String: Any] else { return nil }
        if let tc = num(data["tc"]) { return Int(tc) }
        if let pool = data["pool"] as? [Any] { return pool.count }
        return nil
    }

    /// 涨跌家数解析：ulist diff 每行 f104上涨/f105下跌/f106平盘，沪深两行合计；
    /// 缺任一行或字段返回 nil，不拿单市冒充两市。
    static func parseBreadth(_ root: [String: Any]) -> (up: Int, down: Int, flat: Int)? {
        guard let data = root["data"] as? [String: Any],
              let diff = data["diff"] as? [[String: Any]], diff.count >= 2 else { return nil }
        var up = 0, down = 0, flat = 0
        for row in diff.prefix(2) {
            guard let u = num(row["f104"]), let d = num(row["f105"]),
                  let f = num(row["f106"]) else { return nil }
            up += Int(u); down += Int(d); flat += Int(f)
        }
        return (up, down, flat)
    }

    static func mood(now: Date = Date()) async -> MarketMood {
        // 四项并行拉取（旧版串行+逐日试涨停池，真机超时叠加易全挂）；任一项失败只标该项
        async let turnoverTask = moodTurnover()
        async let poolTask = moodLimitPool(now: now)
        async let breadthTask = moodBreadth()
        async let marginTask = moodMargin()
        let turnover = await turnoverTask
        let pool = await poolTask
        let breadth = await breadthTask
        let margin = await marginTask
        var m = MarketMood()
        var problems: [String] = []
        if let turnover {
            m.turnoverYi = turnover.value
        } else { problems.append("两市成交额拉取失败（新浪/腾讯专题）") }
        if let pool {
            m.limitUp = pool.up; m.limitDown = pool.down; m.poolDate = pool.date
        } else { problems.append("涨跌停家数拉取失败（东财专题）") }
        if let breadth {
            m.upCount = breadth.up; m.downCount = breadth.down; m.flatCount = breadth.flat
        } else { problems.append("涨跌家数拉取失败（东财专题）") }
        if let margin {
            m.marginYi = margin.value; m.marginDate = margin.date
        } else { problems.append("融资余额拉取失败（东财专题）") }
        m.sourceNote = "两市成交额：\(turnover?.source ?? "新浪/腾讯专题") · 涨跌家数/涨跌停/融资：东财专题（延迟）"
        m.problemNote = problems.isEmpty ? nil : problems.joined(separator: "；")
        m.northNote = "北向资金已改为季度披露，不再公布每日净买入"
        return m
    }

    /// 两市成交额：新浪 s_ 指数优先，拉不到用腾讯指数备用（同值口径，来源如实标注）
    private static func moodTurnover() async -> (value: Double, source: String)? {
        if let text = await fetchGBK("https://hq.sinajs.cn/list=s_sh000001,s_sz399001",
                                     referer: "https://finance.sina.com.cn/"),
           let total = parseSinaTurnoverYi(text) {
            return (total, "新浪专题")
        }
        if let text = await fetchGBK("https://web.sqt.gtimg.cn/q=sh000001,sz399001",
                                     referer: "https://gu.qq.com/"),
           let total = parseTencentTurnoverYi(text) {
            return (total, "腾讯专题（新浪暂取不到）")
        }
        return nil
    }

    /// 涨停/跌停家数：东财 push2ex，日期按北京时间往前找最近有数据的一天
    private static func moodLimitPool(now: Date) async -> (up: Int, down: Int?, date: String)? {
        for back in 0...4 {
            let day = beijingDayString(offsetDays: -back, now: now)
            let zt = "https://push2ex.eastmoney.com/getTopicZTPool?ut=7eea3edcaed734bea9cbfc24409ed989&dpt=wz.ztzt&Pageindex=0&pagesize=1&sort=fbt:asc&date=\(day)"
            guard let root = await json(zt), let tc = parseLimitPoolCount(root), tc > 0 else { continue }
            let dt = "https://push2ex.eastmoney.com/getTopicDTPool?ut=7eea3edcaed734bea9cbfc24409ed989&dpt=wz.ztzt&Pageindex=0&pagesize=1&sort=fund:asc&date=\(day)"
            var down: Int? = nil
            if let r2 = await json(dt) { down = parseLimitPoolCount(r2) }
            return (tc, down, "\(day.prefix(4))-\(day.dropFirst(4).prefix(2))-\(day.suffix(2))")
        }
        return nil
    }

    /// 涨跌家数：东财编号节点依次尝试（主节点 push2 实测 502），上证+深证合计
    private static func moodBreadth() async -> (up: Int, down: Int, flat: Int)? {
        for host in breadthHosts {
            let url = "https://\(host)/api/qt/ulist.np/get?fltt=2&fields=f12,f104,f105,f106&secids=1.000001,0.399001"
            if let root = await json(url), let breadth = parseBreadth(root) {
                let total = breadth.up + breadth.down + breadth.flat
                if total >= 1000 && total <= 12000 { return breadth }
            }
        }
        return nil
    }

    /// 融资余额：东财数据中心双节点（datacenterRows 内依次尝试）
    private static func moodMargin() async -> (value: Double, date: String)? {
        guard let rows = await datacenterRows(reportName: "RPTA_RZRQ_LSHJ",
                                              columns: "DIM_DATE,RZYE",
                                              sortColumns: "DIM_DATE", pageSize: 1),
              let row = rows.first, let bal = num(row["RZYE"]) else { return nil }
        return (bal / 1e8, String(str(row["DIM_DATE"]).prefix(10)))
    }

    // MARK: 个股估值（东财数据中心，与空间基本面同源；不再走 push2）

    /// 东财财报接口 SECUCODE：沪市 .SH，深市 .SZ，北交所 .BJ
    static func secucode(for code: String) -> String? {
        guard code.count == 6, code.allSatisfy(\.isNumber), let first = code.first else { return nil }
        if "69".contains(first) { return "\(code).SH" }
        if "03".contains(first) { return "\(code).SZ" }
        if "48".contains(first) || code.hasPrefix("920") { return "\(code).BJ" }
        return nil
    }

    static func isETFCode(_ code: String) -> Bool {
        ["51", "52", "53", "56", "58", "15", "16", "18"].contains(String(code.prefix(2)))
    }

    /// 估值/ROE 解析：PE(TTM)/PB 取估值表最新一行；ROE 近似 TTM 同空间口径
    /// （最新累计 + 上年年报 − 上年同期累计，凑不齐取最近年报）。
    static func parseFundamentals(valuationRows: [[String: Any]],
                                  financeRows: [[String: Any]],
                                  code: String, secucode: String)
        -> (pe: Double?, pb: Double?, roe: Double?) {
        var pe: Double? = nil, pb: Double? = nil, roe: Double? = nil
        let vRows = valuationRows
            .filter { str($0["SECURITY_CODE"]) == code }
            .sorted { str($0["TRADE_DATE"]) < str($1["TRADE_DATE"]) }
        if let last = vRows.last {
            pe = num(last["PE_TTM"]); pb = num(last["PB_MRQ"])
        }
        let fRows = financeRows
            .filter { str($0["SECUCODE"]) == secucode }
            .sorted { str($0["REPORT_DATE"]) > str($1["REPORT_DATE"]) }
        if let latest = fRows.first {
            let date = String(str(latest["REPORT_DATE"]).prefix(10))
            if date.hasSuffix("-12-31") {
                roe = num(latest["ROEJQ"])
            } else if date.count == 10, let year = Int(date.prefix(4)),
                      let cur = num(latest["ROEJQ"]),
                      let prevAnnual = fRows.first(where: {
                          String(str($0["REPORT_DATE"]).prefix(10)) == "\(year - 1)-12-31"
                      }).flatMap({ num($0["ROEJQ"]) }),
                      let samePrev = fRows.first(where: {
                          String(str($0["REPORT_DATE"]).prefix(10)) == "\(year - 1)\(date.dropFirst(4))"
                      }).flatMap({ num($0["ROEJQ"]) }) {
                roe = cur + prevAnnual - samePrev
            } else {
                roe = fRows.first(where: {
                    String(str($0["REPORT_DATE"]).prefix(10)).hasSuffix("-12-31")
                        && num($0["ROEJQ"]) != nil
                }).flatMap { num($0["ROEJQ"]) }
            }
        }
        return (pe, pb, roe)
    }

    /// 个股估值字段：PE(TTM)/PB/ROE（ETF 无个股基本面，如实返回 nil）
    static func valuation(for stock: StockRef) async -> (pe: Double?, pb: Double?, roe: Double?) {
        // 港股估值专题未接入，如实返回缺失（界面按中性分并标注），不拿A股口径套港股
        guard stock.market == .a, !isETFCode(stock.code), let secu = secucode(for: stock.code) else {
            return (nil, nil, nil)
        }
        let vRows = await datacenterRows(
            reportName: "RPT_VALUEANALYSIS_DET",
            columns: "SECURITY_CODE,TRADE_DATE,PE_TTM,PB_MRQ",
            filter: "(SECURITY_CODE=\"\(stock.code)\")",
            sortColumns: "TRADE_DATE", pageSize: 1) ?? []
        let fRows = await datacenterRows(
            reportName: "RPT_F10_FINANCE_MAINFINADATA",
            columns: "SECUCODE,REPORT_DATE,REPORT_TYPE,ROEJQ",
            filter: "(SECUCODE=\"\(secu)\")",
            sortColumns: "REPORT_DATE", pageSize: 12) ?? []
        return parseFundamentals(valuationRows: vRows, financeRows: fRows,
                                 code: stock.code, secucode: secu)
    }

    // MARK: 公告 / 解禁 / 搜索（东财专题）

    static func parseAnnouncementRows(_ rows: [[String: Any]],
                                      stock: StockRef? = nil) -> [NewsItem] {
        rows.compactMap { item in
            let title = str(item["title"])
            guard !title.isEmpty else { return nil }
            // 原文链接：有 art_code 才拼东财公告详情页，没有就留空不编造
            let art = str(item["art_code"])
            let code = stock?.code ?? str(item["stock_code"])
            let url = (!art.isEmpty && !code.isEmpty)
                ? "https://data.eastmoney.com/notices/detail/\(code)/\(art).html" : ""
            return NewsItem(title: title,
                            time: String(str(item["notice_date"]).prefix(10)),
                            url: url, body: nil,
                            stockName: stock?.name ?? "", stockCode: code,
                            source: "东财专题（延迟）", official: false)
        }
    }

    /// 官方公告（巨潮）：先 topSearch 查 orgId，再 hisAnnouncement 查列表。
    /// 任一步失败/解析不出返回 nil，调用方保留现有专题源并标注，不编造。
    /// 本机网络实测巨潮返回网页而非JSON，未实测通过前只作尝试、失败即回退。
    static func officialAnnouncements(for stock: StockRef) async -> [NewsItem]? {
        guard stock.market == .a else { return nil }
        func post(_ urlString: String, _ form: [String: String]) async -> [String: Any]? {
            guard let url = URL(string: urlString) else { return nil }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 12)
            req.httpMethod = "POST"
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
            req.setValue("https://www.cninfo.com.cn/", forHTTPHeaderField: "Referer")
            req.setValue("application/x-www-form-urlencoded",
                         forHTTPHeaderField: "Content-Type")
            req.httpBody = form.map { "\($0.key)=\($0.value)" }
                .joined(separator: "&").data(using: .utf8)
            guard let (data, resp) = try? await URLSession.shared.data(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
            if let dict = obj as? [String: Any] { return dict }
            if let arr = obj as? [[String: Any]] { return ["list": arr] }
            return nil
        }
        guard let search = await post(
                "https://www.cninfo.com.cn/new/information/topSearch/query",
                ["keyWord": stock.code, "maxNum": "5"]),
              let hits = search["list"] as? [[String: Any]],
              let hit = hits.first(where: { str($0["code"]) == stock.code }),
              !str(hit["orgId"]).isEmpty else { return nil }
        let column = stock.marketPrefix == "sh" ? "sse" : "szse"
        guard let root = await post(
                "https://www.cninfo.com.cn/new/hisAnnouncement/query",
                ["pageNum": "1", "pageSize": "10", "column": column,
                 "tabName": "fulltext", "stock": "\(stock.code),\(str(hit["orgId"]))",
                 "searchkey": "", "secid": "", "plate": "", "category": "",
                 "trade": "", "seDate": "", "sortName": "", "sortType": "",
                 "isHLtitle": "true"]),
              let rows = root["announcements"] as? [[String: Any]] else { return nil }
        let items = OfficialAnnouncements.parseCninfoRows(rows, stock: stock)
        return items.isEmpty ? nil : items
    }

    /// 自选公告：优先官方（巨潮），拿不到回退东财专题；失败返回 nil 与「暂无」区分。
    static func announcements(for stock: StockRef) async -> [NewsItem]? {
        if let official = await officialAnnouncements(for: stock) { return official }
        // 港股公告当前专题源未接入：返回 nil，界面如实标注「港股公告暂无」，不拿A股公告冒充
        guard stock.market == .a else { return nil }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "np-anotice-stock.eastmoney.com"
        comps.path = "/api/security/ann"
        comps.queryItems = [
            URLQueryItem(name: "sr", value: "-1"),
            URLQueryItem(name: "page_size", value: "10"),
            URLQueryItem(name: "page_index", value: "1"),
            URLQueryItem(name: "ann_type", value: "A"),
            URLQueryItem(name: "client_source", value: "web"),
            URLQueryItem(name: "stock_list", value: stock.code),
        ]
        guard let url = comps.url,
              let root = await json(url.absoluteString,
                                    referer: "https://data.eastmoney.com/"),
              let data = root["data"] as? [String: Any],
              let list = data["list"] as? [[String: Any]] else { return nil }
        return parseAnnouncementRows(list, stock: stock)
    }

    static func parseLiftRows(_ rows: [[String: Any]]) -> [CalendarItem] {
        var seen = Set<String>()
        var out: [CalendarItem] = []
        for r in rows.sorted(by: { str($0["FREE_DATE"]) < str($1["FREE_DATE"]) }) {
            let date = String(str(r["FREE_DATE"]).prefix(10))
            guard date.count == 10, !seen.contains(date) else { continue }
            seen.insert(date)
            let name = str(r["SECURITY_NAME_ABBR"])
            let capWan = num(r["LIFT_MARKET_CAP"]) ?? 0   // 万元
            out.append(CalendarItem(
                date: date,
                title: "解禁：\(name)等，市值约\(String(format: "%.0f", capWan / 10000))亿（东财专题）",
                kind: "解禁"))
            if out.count >= 10 { break }
        }
        return out
    }

    /// 未来解禁（东财数据中心专题）；失败返回 nil。
    static func liftCalendar(days: Int = 30) async -> [CalendarItem]? {
        let today = beijingDayString(format: "yyyy-MM-dd")
        let until = beijingDayString(offsetDays: days, format: "yyyy-MM-dd")
        guard let rows = await datacenterRows(
            reportName: "RPT_LIFT_STAGE",
            columns: "SECURITY_CODE,SECURITY_NAME_ABBR,FREE_DATE,LIFT_MARKET_CAP",
            filter: "(FREE_DATE>='\(today)')(FREE_DATE<='\(until)')",
            sortColumns: "FREE_DATE,LIFT_MARKET_CAP", sortTypes: "1,-1",
            pageSize: 200) else { return nil }
        return parseLiftRows(rows)
    }

    /// 搜股票（东财专题搜索）：支持名称（腾讯控股）、A股6位、港股写法
    /// （00700/700.HK/HK00700 归一为5位+HK）。代码写法本地先归一，
    /// 常见港股名本地直达，其余走搜索接口并放开港股分类（与A股分开标市场）。
    /// 查不到/失败返回 nil。
    static func searchStock(_ keyword: String) async -> StockRef? {
        let k = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return nil }
        if let ref = StockCodeParser.ref(from: k) {
            // A股代码还要过前缀合法性，港股5位直接认
            if ref.market == .hk || WatchlistOCR.isValidCode(ref.code) { return ref }
            return nil
        }
        if let known = StockCodeParser.knownHKByName(k) { return known }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "searchapi.eastmoney.com"
        comps.path = "/api/suggest/get"
        comps.queryItems = [
            URLQueryItem(name: "input", value: k),
            URLQueryItem(name: "type", value: "14"),
            URLQueryItem(name: "count", value: "8"),
        ]
        guard let url = comps.url,
              let root = await json(url.absoluteString,
                                    referer: "https://quote.eastmoney.com/"),
              let table = root["QuotationCodeTable"] as? [String: Any],
              let rows = table["Data"] as? [[String: Any]] else { return nil }
        return parseSearchRows(rows, keyword: k)
    }

    /// 搜索结果解析：A股/场内基金与港股都认，美股/三板等不进自选口径。
    /// 港股判定：Classify 含 HK/港，或5位数字代码；归一为5位+市场HK。
    static func parseSearchRows(_ rows: [[String: Any]], keyword: String) -> StockRef? {
        let valid = rows.compactMap { r -> StockRef? in
            let code = str(r["Code"]), name = str(r["Name"])
            guard !name.isEmpty else { return nil }
            let classify = str(r["Classify"])
            let isHK = classify.uppercased().contains("HK") || classify.contains("港")
                || (code.count == 5 && code.allSatisfy(\.isNumber))
            if isHK {
                guard code.count <= 5, code.allSatisfy(\.isNumber),
                      let n = Int(code), n > 0 else { return nil }
                return StockRef(code: String(format: "%05d", n), name: name, market: .hk)
            }
            guard WatchlistOCR.isValidCode(code) else { return nil }
            if !classify.isEmpty && classify != "AStock" && classify != "Fund" { return nil }
            return StockRef(code: code, name: name)
        }
        return valid.first { $0.name == keyword }
            ?? valid.first { $0.name.contains(keyword) || keyword.contains($0.name) }
    }

    /// 重要日历：按惯例窗口生成（标预计，北京时间），不编造具体数值
    static func macroCalendar(now: Date = Date()) -> [CalendarItem] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let fmt = beijingFormatter("yyyy-MM-dd")
        var seen = Set<String>()
        var items: [CalendarItem] = []
        func add(_ date: String, _ title: String, _ kind: String) {
            let key = date + title
            guard !seen.contains(key) else { return }
            seen.insert(key)
            items.append(CalendarItem(date: date, title: title, kind: kind))
        }
        for offset in 0..<45 {
            guard let day = cal.date(byAdding: .day, value: offset, to: now) else { continue }
            let d = cal.component(.day, from: day)
            let wd = cal.component(.weekday, from: day)   // 1=周日
            let s = fmt.string(from: day)
            if d == 9 { add(s, "预计公布 CPI/PPI（惯例窗口，以官方公告为准）", "数据") }
            if d == 20 { add(s, "LPR 报价日（节假日顺延，以央行公告为准）", "数据") }
            if d >= 1 && d <= 7 && wd == 6 { add(s, "预计美国非农就业（惯例窗口）", "海外") }
            if d >= 10 && d <= 14 && wd == 4 { add(s, "预计美国 CPI（惯例窗口）", "海外") }
        }
        return items
    }
}

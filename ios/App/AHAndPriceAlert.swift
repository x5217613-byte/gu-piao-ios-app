import SwiftUI

// MARK: - AH溢价：只用内置可靠对应表，汇率拿不到/对应不确定就不显示溢价率
// 溢价率 = A股价(人民币) / (H股价(港币)×港币兑人民币汇率) - 1，正数=A股更贵。

struct AHPair {
    var aCode: String
    var hkCode: String
    var name: String
}

enum AHPremium {
    /// 内置 A/H 对应表共44对（与空间同一名单，同一公司双重上市）；
    /// 子公司（如中国建筑国际03311）与已合并退市的海通证券06837不在表内。
    /// 不在表里的股票不显示 AH 溢价，不按名称猜对应。
    static let pairs: [AHPair] = [
        AHPair(aCode: "600036", hkCode: "03968", name: "招商银行"),
        AHPair(aCode: "601318", hkCode: "02318", name: "中国平安"),
        AHPair(aCode: "601398", hkCode: "01398", name: "工商银行"),
        AHPair(aCode: "601939", hkCode: "00939", name: "建设银行"),
        AHPair(aCode: "601288", hkCode: "01288", name: "农业银行"),
        AHPair(aCode: "601988", hkCode: "03988", name: "中国银行"),
        AHPair(aCode: "600030", hkCode: "06030", name: "中信证券"),
        AHPair(aCode: "601688", hkCode: "06886", name: "华泰证券"),
        AHPair(aCode: "601211", hkCode: "02611", name: "国泰海通"),
        AHPair(aCode: "601628", hkCode: "02628", name: "中国人寿"),
        AHPair(aCode: "601601", hkCode: "02601", name: "中国太保"),
        AHPair(aCode: "601336", hkCode: "01336", name: "新华保险"),
        AHPair(aCode: "600585", hkCode: "00914", name: "海螺水泥"),
        AHPair(aCode: "601088", hkCode: "01088", name: "中国神华"),
        AHPair(aCode: "601857", hkCode: "00857", name: "中国石油"),
        AHPair(aCode: "600028", hkCode: "00386", name: "中国石化"),
        AHPair(aCode: "601390", hkCode: "00390", name: "中国中铁"),
        AHPair(aCode: "601186", hkCode: "01186", name: "中国铁建"),
        AHPair(aCode: "601766", hkCode: "01766", name: "中国中车"),
        AHPair(aCode: "600011", hkCode: "00902", name: "华能国际"),
        AHPair(aCode: "601991", hkCode: "00991", name: "大唐发电"),
        AHPair(aCode: "600027", hkCode: "01071", name: "华电国际"),
        AHPair(aCode: "000002", hkCode: "02202", name: "万科A"),
        AHPair(aCode: "601888", hkCode: "01880", name: "中国中免"),
        AHPair(aCode: "603259", hkCode: "02359", name: "药明康德"),
        AHPair(aCode: "600196", hkCode: "02196", name: "复星医药"),
        AHPair(aCode: "002594", hkCode: "01211", name: "比亚迪"),
        AHPair(aCode: "601633", hkCode: "02333", name: "长城汽车"),
        AHPair(aCode: "601238", hkCode: "02238", name: "广汽集团"),
        AHPair(aCode: "688981", hkCode: "00981", name: "中芯国际"),
        AHPair(aCode: "601899", hkCode: "02899", name: "紫金矿业"),
        AHPair(aCode: "600547", hkCode: "01787", name: "山东黄金"),
        AHPair(aCode: "601600", hkCode: "02600", name: "中国铝业"),
        AHPair(aCode: "600362", hkCode: "00358", name: "江西铜业"),
        AHPair(aCode: "601898", hkCode: "01898", name: "中煤能源"),
        AHPair(aCode: "600188", hkCode: "01171", name: "兖矿能源"),
        AHPair(aCode: "003816", hkCode: "01816", name: "中广核电力"),
        AHPair(aCode: "601111", hkCode: "00753", name: "中国国航"),
        AHPair(aCode: "600029", hkCode: "01055", name: "中国南方航空"),
        AHPair(aCode: "600115", hkCode: "00670", name: "中国东方航空"),
        AHPair(aCode: "601919", hkCode: "01919", name: "中远海控"),
        AHPair(aCode: "601800", hkCode: "01800", name: "中国交建"),
        AHPair(aCode: "603993", hkCode: "03993", name: "洛阳钼业"),
        AHPair(aCode: "600016", hkCode: "01988", name: "民生银行"),
    ]

    /// 查对应关系：不在内置表返回 nil（不显示，不猜）
    static func pair(for stock: StockRef) -> AHPair? {
        stock.market == .hk
            ? pairs.first { $0.hkCode == stock.code }
            : pairs.first { $0.aCode == stock.code }
    }

    static func counterpart(of stock: StockRef) -> StockRef? {
        guard let pair = pair(for: stock) else { return nil }
        return stock.market == .hk
            ? StockRef(code: pair.aCode, name: pair.name, market: .a)
            : StockRef(code: pair.hkCode, name: pair.name, market: .hk)
    }

    /// 溢价率%：任一价格/汇率缺失或不合理返回 nil，不编造
    static func premiumPct(aPriceCNY: Double?, hkPriceHKD: Double?,
                           hkdToCny: Double?) -> Double? {
        guard let a = aPriceCNY, let h = hkPriceHKD, let fx = hkdToCny,
              a > 0, h > 0, fx > 0.5, fx < 1.5 else { return nil }
        return (a / (h * fx) - 1) * 100
    }
    static func synchronized(times: [Date?], now: Date = Date()) -> Bool {
        guard times.count >= 3, times.allSatisfy({ time in
            guard let time else { return false }
            return now.timeIntervalSince(time) <= 900 && time.timeIntervalSince(now) <= 120
        }) else { return false }
        let known = times.compactMap { $0 }
        guard let first = known.min(), let last = known.max() else { return false }
        return last.timeIntervalSince(first) <= 900
    }
    static func observationDate(_ text: String) -> Date? {
        guard text.range(of: #"^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2})?$"#, options: .regularExpression) != nil else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai"); f.isLenient = false
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss"] {
            f.dateFormat = format
            if let date = f.date(from: text) { return date }
        }
        return nil
    }
}

/// 港币兑人民币汇率（新浪专题，延迟）：拿不到为 nil，界面不显示溢价
struct FXRate {
    var hkdToCny: Double
    var sourceText: String   // 来源与时间标注
    var observationTimes: [Date] = [] // Source times only; never fill from fetch time.
}

// MARK: - 自定义价格提醒引擎：新鲜且校验通过才触发，触发后解除布防

enum PriceAlertEngine {
    /// 评估一次行情。freshAndTrusted=false（过期/冲突/时间未知/缓存）时
    /// 不触发也不重新布防，原样返回。返回更新后的提醒与是否本次触发。
    static func evaluate(alert: PriceAlert, price: Double,
                         freshAndTrusted: Bool) -> (alert: PriceAlert, triggered: Bool) {
        var a = alert
        guard a.enabled, freshAndTrusted, price > 0, a.targetPrice > 0 else {
            return (a, false)
        }
        let crossed = a.direction == "高于" ? price >= a.targetPrice
                                            : price <= a.targetPrice
        if a.armed && crossed {
            a.armed = false
            a.triggerCount += 1
            return (a, true)
        }
        // 已触发过：价格回到另一侧才重新布防，避免在提醒价附近反复刷屏
        if !a.armed && !crossed {
            a.armed = true
        }
        return (a, false)
    }

    /// 失效/未触发三类原因分开说：数据异常暂停 / 规则到期 / 条件不再满足。
    /// 前两类在评估时写入 stateNote；这里处理行情正常时的第三类与布防状态。
    static func stateNote(alert: PriceAlert, price: Double) -> String {
        if !alert.enabled { return "已关闭" }
        let crossed = alert.direction == "高于" ? price >= alert.targetPrice
                                                : price <= alert.targetPrice
        if alert.armed && crossed { return "已触发，进提醒中心" }
        if !alert.armed && crossed {
            return "条件不再满足布防要求：已触发过且价格还在提醒价另一侧外，回到另一侧才重新布防"
        }
        if !alert.armed && !crossed { return "已重新布防，等价格再次到提醒价" }
        return "布防中：条件还没满足（现价还没\(alert.direction)提醒价）"
    }
    static let foregroundNote = "价格提醒仅在App前台刷新/检查时触发（盘中前台约每分钟查一次，下拉刷新也会查）；App在后台或被关掉时可能不提醒，不保证即时送达。"

    static func reminderText(alert: PriceAlert, price: Double) -> String {
        "价格提醒：\(alert.name)（\(alert.displayCode)）现价 \(String(format: "%.3f", price))\(alert.market.currencyName)，已\(alert.direction)你设的 \(String(format: "%.3f", alert.targetPrice))\(alert.market.currencyName)。只是提醒，不作买卖建议。"
    }
}

// MARK: - AH溢价卡（收进个股详情；无可靠对应不显示整卡）

struct AHPremiumCard: View {
    @EnvironmentObject var vm: AppViewModel
    let stock: StockRef
    @State private var counterpartQuote: Quote? = nil
    @State private var fx: FXRate? = nil
    @State private var loaded = false

    var body: some View {
        if let pair = AHPremium.pair(for: stock),
           let counterpart = AHPremium.counterpart(of: stock) {
            SpaceCard {
                CardTitle(title: "AH溢价",
                          sub: "内置对应表：\(pair.name) A股\(pair.aCode) / H股\(pair.hkCode).HK")
                content(pair: pair, counterpart: counterpart)
            }
            .task { await load(counterpart: counterpart) }
        }
    }

    @ViewBuilder
    private func content(pair: AHPair, counterpart: StockRef) -> some View {
        let mine = vm.quotes[stock.id]
        let other = counterpartQuote ?? vm.quotes[counterpart.id]
        let aQuote = stock.market == .hk ? other : mine
        let hkQuote = stock.market == .hk ? mine : other
        let times = [aQuote?.quoteTime, hkQuote?.quoteTime] + (fx?.observationTimes.map { Optional($0) } ?? [])
        let synchronized = AHPremium.synchronized(times: times)
        let premium = AHPremium.premiumPct(
            aPriceCNY: usable(aQuote) ? aQuote?.price : nil,
            hkPriceHKD: usable(hkQuote) ? hkQuote?.price : nil,
            hkdToCny: synchronized ? fx?.hkdToCny : nil)
        if let premium, let aQuote, let hkQuote, let fx {
            Text("A股比H股\(premium >= 0 ? "贵" : "便宜") \(String(format: "%.1f%%", abs(premium)))（溢价率 \(pctText(premium))）")
                .font(.headline)
            Text("A股 \(String(format: "%.3f", aQuote.price))元（\(aQuote.source)，行情截至 \(DataFreshness.timeText(aQuote.quoteTime))）；H股 \(String(format: "%.3f", hkQuote.price))港元（\(hkQuote.source)，行情截至 \(DataFreshness.timeText(hkQuote.quoteTime))）；汇率 1港元≈\(String(format: "%.4f", fx.hkdToCny))元（\(fx.sourceText)）。")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("溢价高低不代表哪边会涨会跌，两地流动性、投资者结构不同；只作对照，不作买卖建议。")
                .font(.caption).foregroundStyle(.secondary)
        } else if !loaded {
            Text("正在取对应股行情和汇率…").foregroundStyle(.secondary)
        } else {
            // 拿不到汇率/对应行情过期冲突：不显示溢价率，如实说明；卡内可重试
            Text("暂不显示溢价率：\(missingReason(aQuote: aQuote, hkQuote: hkQuote))。")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("重试") {
                loaded = false
                Task { await load(counterpart: counterpart) }
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    private func usable(_ q: Quote?) -> Bool {
        guard let q else { return false }
        return !q.fromCache && DataFreshness.canDisplay(q)
            && !q.crossNote.contains("双源冲突")
    }

    private func missingReason(aQuote: Quote?, hkQuote: Quote?) -> String {
        if fx == nil { return "港币兑人民币汇率拉取失败（新浪专题），不拿旧汇率或猜的汇率算" }
        if !usable(aQuote) { return "A股行情没拉到，或已过期/冲突（旧行情不算）" }
        if !usable(hkQuote) { return "H股行情没拉到，或已过期/冲突（旧行情不算）" }
        return "A/H或FX完整来源时刻缺失、过期或不同步，不用抓取时间补日期"
    }

    private func load(counterpart: StockRef) async {
        guard vm.allowsNetwork else { loaded = true; return }
        if vm.quotes[counterpart.id] == nil,
           let batch = try? await QuoteService.quotes(for: [counterpart]) {
            counterpartQuote = batch.quotes.first
        }
        fx = await QuoteService.hkdToCnyRate()
        loaded = true
    }
}

// MARK: - 自定义价格提醒卡（个股详情内设置；提醒中心也可管理全部）

struct PriceAlertsCard: View {
    @EnvironmentObject var vm: AppViewModel
    var stock: StockRef? = nil   // nil=全部提醒（提醒中心）
    @State private var direction = "高于"
    @State private var targetText = ""
    @State private var msg = ""

    private var mine: [PriceAlert] {
        guard let stock else { return vm.priceAlerts }
        return vm.priceAlerts.filter { $0.stockId == stock.id }
    }

    var body: some View {
        SpaceCard {
            CardTitle(title: "自定义价格提醒",
                      sub: "仅App前台刷新/检查时触发，后台可能不提醒")
            Text(PriceAlertEngine.foregroundNote)
                .font(.caption).foregroundStyle(Color.warningGPT)
                .fixedSize(horizontal: false, vertical: true)
            Text("最近检查：\(DataFreshness.timeText(vm.priceAlertLastCheckedAt ?? mine.compactMap(\.lastCheckedAt).max()))（没检查过显示未知）。没触发分三类：数据异常暂停（行情过期/冲突/没拉到，恢复后自动再查、不用重建）/ 规则到期（到设定到期时间自动结束）/ 条件不再满足（已触发过、价格没回到另一侧重新布防）。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if mine.isEmpty {
                Text(stock == nil
                     ? "还没有价格提醒。去自选个股详情里设高于/低于提醒价。"
                     : "还没设提醒。设一个高于/低于提醒价，到了进提醒中心。")
                    .foregroundStyle(.secondary)
            }
            ForEach(mine) { alert in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(alert.name)（\(alert.displayCode)）\(alert.direction) \(String(format: "%.3f", alert.targetPrice))\(alert.market.currencyName)")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(alert.stateNote ?? (alert.enabled
                             ? (alert.armed ? "布防中" : "条件不再满足布防要求：已触发过，价格回到另一侧后重新布防")
                             : "已关闭"))
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("最近检查：\(DataFreshness.timeText(alert.lastCheckedAt))\(alert.expiresAt.map { " · 到期 \(DataFreshness.timeText($0))" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(
                        get: { alert.enabled },
                        set: { on in
                            _ = vm.commitLedger { state in
                                if let i = state.priceAlerts.firstIndex(where: { $0.id == alert.id }) {
                                    state.priceAlerts[i].enabled = on
                                    if on { state.priceAlerts[i].armed = true }
                                }
                            }
                        }))
                        .labelsHidden()
                    Button("删除", role: .destructive) {
                        _ = vm.commitLedger { state in state.priceAlerts.removeAll { $0.id == alert.id } }
                    }.font(.caption)
                }
                .padding(.vertical, 2)
            }
            if let stock {
                HStack(spacing: 8) {
                    Picker("", selection: $direction) {
                        Text("高于").tag("高于")
                        Text("低于").tag("低于")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                    TextField("提醒价（\(stock.market.currencyName)）", text: $targetText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                    Button("添加") { add(stock: stock) }.font(.body.bold())
                }
                if let q = vm.quotes[stock.id], DataFreshness.canDisplay(q) {
                    Text("现价 \(String(format: "%.3f", q.price))\(stock.market.currencyName)（\(q.source) · \(q.crossNote)，行情截至 \(DataFreshness.timeText(q.quoteTime))）。仅App前台刷新/检查时触发，后台可能不提醒；触发后不重复提醒，价格回到另一侧重新布防；可关可删。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !msg.isEmpty { Text(msg).font(.caption).foregroundStyle(Color.warningGPT) }
            }
        }
    }

    private func add(stock: StockRef) {
        guard let target = Double(targetText), target > 0, target.isFinite else {
            msg = "提醒价填大于0的数字"
            return
        }
        let alert = PriceAlert(code: stock.code, name: stock.name, market: stock.market,
                               direction: direction, targetPrice: target)
        if vm.commitLedger(change: { $0.priceAlerts.append(alert) }) { targetText = ""; msg = "" }
        else { msg = vm.ledgerError ?? "未保存" }
    }
}

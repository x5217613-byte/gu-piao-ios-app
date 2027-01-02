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
              a.isFinite, h.isFinite, fx.isFinite, a > 0, h > 0, fx > 0.5, fx < 1.5 else { return nil }
        let value = (a / (h * fx) - 1) * 100
        return value.isFinite ? value : nil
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
                         freshAndTrusted: Bool, changePct: Double? = nil) -> (alert: PriceAlert, triggered: Bool) {
        var a = alert
        if a.repeatMode == "once" && a.triggerCount > 0 { a.enabled = false; a.armed = false; return (a, false) }
        guard a.enabled, a.validRule, freshAndTrusted, price.isFinite, price > 0 else {
            return (a, false)
        }
        guard let value = a.condition == "change" ? changePct : price,
              value.isFinite, let threshold = a.condition == "change" ? a.targetChangePct : a.targetPrice else { return (a, false) }
        let crossed = a.direction == "高于" ? value >= threshold : value <= threshold
        if a.armed && crossed {
            a.armed = false
            a.triggerCount += 1
            if a.repeatMode == "once" { a.enabled = false }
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
    static func stateNote(alert: PriceAlert, price: Double, changePct: Double? = nil) -> String {
        if alert.repeatMode == "once" && alert.triggerCount > 0 { return "一次提醒已完成，请新建规则才能再次提醒" }
        if !alert.enabled { return "已关闭" }
        guard alert.validRule, let value = alert.condition == "change" ? changePct : price, value.isFinite,
              let threshold = alert.condition == "change" ? alert.targetChangePct : alert.targetPrice else { return "数据异常暂停：条件所需数据缺失或规则无效" }
        let crossed = alert.direction == "高于" ? value >= threshold : value <= threshold
        if alert.armed && crossed { return "已触发，进提醒中心" }
        if !alert.armed && crossed {
            return "条件不再满足布防要求：已触发过且价格还在提醒价另一侧外，回到另一侧才重新布防"
        }
        if !alert.armed && !crossed { return "已重新布防，等价格再次到提醒价" }
        return "布防中：条件还没满足（现价还没\(alert.direction)提醒价）"
    }
    static let foregroundNote = "价格提醒仅在App前台刷新/检查时触发（盘中前台约每分钟查一次，下拉刷新也会查）；App在后台或被关掉时可能不提醒，不保证即时送达。"

    static func reminderText(alert: PriceAlert, price: Double, changePct: Double? = nil) -> String {
        let observed = alert.condition == "change" ? "当日涨跌幅 \(changePct.map { String(format: "%+.2f%%", $0) } ?? "未知")" : "现价 \(String(format: "%.3f", price))\(alert.market.currencyName)"
        return "价格提醒：\(alert.name)（\(alert.displayCode)）\(observed)，已\(alert.direction)阈值 \(alert.thresholdText)。只是提醒，不作买卖建议。"
    }
}

// MARK: - AH溢价卡（收进个股详情；无可靠对应不显示整卡）

struct AHResearchEntry: View {
    let stock: StockRef
    var body: some View {
        if let pair = AHPremium.pair(for: stock) {
            NavigationLink {
                AppPage(title: "AH对照") {
                    Text("\(stock.name) · \(stock.displayCode) · \(stock.market.currencyCode)")
                        .accessibilityIdentifier("research-ah-stock-context")
                    AHPremiumCard(stock: stock)
                }
            } label: {
                IconRow(icon: "arrow.left.arrow.right", title: "AH对照", sub: "A股\(pair.aCode) / H股\(pair.hkCode).HK · 核对来源时刻")
            }.frame(minHeight: 44).accessibilityIdentifier("research-ah-entry")
        } else {
            Text("AH对照不适用：此标的不在已有配对表中，不按名称猜配对。")
                .font(.subheadline).foregroundStyle(.secondary)
                .accessibilityIdentifier("research-ah-not-applicable")
        }
    }
}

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
                NavigationLink("查看已有配对库") { AHPairLibraryPage() }
                    .accessibilityIdentifier("ah-pair-library")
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
        quoteRow("A股", code: pair.aCode, currency: "CNY", quote: aQuote)
        Divider()
        quoteRow("H股", code: pair.hkCode + ".HK", currency: "HKD", quote: hkQuote)
        Divider()
        if let premium, let aQuote, let hkQuote, let fx {
            Text("A股比H股\(premium >= 0 ? "贵" : "便宜") \(String(format: "%.1f%%", abs(premium)))（溢价率 \(pctText(premium))）")
                .font(.headline)
            Text("A股 \(String(format: "%.3f", aQuote.price))元（\(aQuote.source)，行情截至 \(DataFreshness.timeText(aQuote.quoteTime))）；H股 \(String(format: "%.3f", hkQuote.price))港元（\(hkQuote.source)，行情截至 \(DataFreshness.timeText(hkQuote.quoteTime))）；汇率 1港元≈\(String(format: "%.4f", fx.hkdToCny))元（\(fx.sourceText)）。")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("溢价高低不代表哪边会涨会跌，两地流动性、投资者结构不同；只作对照，不作买卖建议。")
                .font(.caption).foregroundStyle(.secondary)
            Text("分币展示：A股 CNY / H股 HKD；同币比较：H股折人民币 \(String(format: "%.3f", hkQuote.price * fx.hkdToCny))元。未将两币种原值直接相加。")
                .font(.caption).accessibilityIdentifier("ah-currency-basis")
            DisclosureGroup("展开计算公式") {
                Text("A股价 ÷（H股价 × 每港元人民币汇率）− 1")
                Text(String(format: "%.3f CNY ÷（%.3f HKD × %.4f CNY/HKD）− 1 = %.2f%%", aQuote.price, hkQuote.price, fx.hkdToCny, premium))
                Text("FX来源：\(fx.sourceText)。仅比较完整来源时刻相差不超过900秒的有效值；不参与交易或提醒触发。")
            }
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

    private func quoteRow(_ title: String, code: String, currency: String, quote: Quote?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("\(title) · \(code)", systemImage: "chart.bar").font(.headline)
                Spacer()
                Text(usable(quote) ? String(format: "%.3f %@", quote!.price, currency) : "— \(currency)").monospacedDigit()
            }
            Text(usable(quote) ? "\(quote!.source) · 来源时刻 \(DataFreshness.timeText(quote!.quoteTime))" : "有效行情缺失/过期/冲突，不用旧值补当前价")
                .font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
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
        #if DEBUG
        if UIEvidenceFixtures.research {
            counterpartQuote = vm.quotes[counterpart.id]; fx = UIEvidenceFixtures.fx; loaded = true; return
        }
        #endif
        guard vm.allowsNetwork else { loaded = true; return }
        if vm.quotes[counterpart.id] == nil,
           let batch = try? await QuoteService.quotes(for: [counterpart]) {
            counterpartQuote = batch.quotes.first
        }
        fx = await QuoteService.hkdToCnyRate()
        loaded = true
    }
}

struct AHPairLibraryPage: View {
    var body: some View {
        AppPage(title: "已有AH配对库") {
            Text("内置对应关系\(AHPremium.pairs.count)对；仅展示代码映射，不按名称猜配对，不代表行情或汇率已取得。")
            ForEach(AHPremium.pairs, id: \.aCode) { pair in
                SpaceCard {
                    Text(pair.name).font(.headline)
                    LabeledContent("A股 · CNY", value: pair.aCode)
                    LabeledContent("H股 · HKD", value: pair.hkCode + ".HK")
                }
            }
        }
    }
}

// MARK: - 自定义价格提醒卡（个股详情内设置；提醒中心也可管理全部）

struct PriceAlertsCard: View {
    @EnvironmentObject var vm: AppViewModel
    var stock: StockRef? = nil
    @State private var filter = "全部"
    @State private var deleting: UUID?
    private var mine: [PriceAlert] {
        guard let stock else { return vm.priceAlerts }
        return vm.priceAlerts.filter { $0.stockId == stock.id }
    }
    private func status(_ alert: PriceAlert) -> String {
        if alert.expiresAt.map({ $0 <= Date() }) == true || (alert.repeatMode == "once" && alert.triggerCount > 0) { return "已结束" }
        if alert.triggerCount > 0 && !alert.armed { return "已触发" }
        return alert.enabled ? "生效" : "暂停"
    }
    private func explanation(_ alert: PriceAlert) -> String {
        if alert.repeatMode == "once" && alert.triggerCount > 0 {
            return "一次提醒已完成，不能再次开启；如需下一次提醒，请新建规则。"
        }
        if alert.expiresAt.map({ $0 <= Date() }) == true {
            return "规则已到期，不能再次开启；如仍需提醒，请新建规则。"
        }
        if !alert.enabled { return "规则由用户暂停；恢复后仅在有效行情通过检查时运行，不补发暂停期间提醒。" }
        return alert.stateNote ?? (alert.armed ? "等待有效行情检查" : "已触发，等待有效数据回到阈值另一侧")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("提醒状态筛选", selection: $filter) { ForEach(["全部", "生效", "暂停", "已触发", "已结束"], id: \.self) { Text($0).tag($0) } }.pickerStyle(.menu).accessibilityIdentifier("alert-state-filter")
            Text("最近检查：\(DataFreshness.timeText(vm.priceAlertLastCheckedAt)) · 仅前台检查").font(.caption).foregroundStyle(.secondary)
            if mine.isEmpty { DataStateView(state: .empty, title: "还没有价格提醒", detail: "选择明确市场和代码的标的后创建。") }
            ForEach(mine.filter { filter == "全部" || status($0) == filter }) { alert in
                SpaceCard(compact: true) {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(alert.name).font(.headline)
                            Text("\(alert.displayCode) · \(alert.condition == "change" ? "当日涨跌幅" : "价格")\(alert.direction) \(alert.thresholdText)").font(.subheadline)
                        }
                        Spacer()
                        Toggle("启用\(alert.name)提醒", isOn: Binding(get: { alert.enabled }, set: { on in
                            _ = vm.setPriceAlertEnabled(alert.id, enabled: on)
                        })).labelsHidden().disabled((alert.repeatMode == "once" && alert.triggerCount > 0) || alert.expiresAt.map { $0 <= Date() } == true)
                    }
                    Text(alert.repeatMode == "once" && alert.triggerCount > 0 ? "一次提醒已完成" : alert.expiresAt.map({ $0 <= Date() }) == true ? "规则已到期" : alert.enabled ? "规则已开启" : "规则已暂停").font(.subheadline.weight(.semibold))
                    Text(explanation(alert))
                        .font(.caption).foregroundStyle(.secondary)
                    if status(alert) == "已结束" {
                        NavigationLink("新建下一条提醒") {
                            PriceAlertCreationPage(stock: StockRef(code: alert.code, name: alert.name, market: alert.market))
                        }.frame(minHeight: 44)
                    }
                    Text("\(alert.repeatMode == "once" ? "一次" : "重复") · 最近检查 \(DataFreshness.timeText(alert.lastCheckedAt))").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        NavigationLink("编辑") { PriceAlertCreationPage(stock: StockRef(code: alert.code, name: alert.name, market: alert.market), editing: alert) }
                        Spacer()
                        Button("删除", role: .destructive) { deleting = alert.id }
                    }.frame(minHeight: 44)
                }
            }
            if !mine.isEmpty && mine.filter({ filter == "全部" || status($0) == filter }).isEmpty { Text("此筛选没有提醒，不生成示例规则") }
            if let stock { NavigationLink("创建价格提醒") { PriceAlertCreationPage(stock: stock) }.buttonStyle(PrimaryPageButtonStyle()) }
            DisclosureGroup("检查与重复规则") { Text(PriceAlertEngine.foregroundNote + "过期、冲突、时间未知或条件数据缺失时不触发，也不重新布防。重复提醒须回到阈值另一侧；一次提醒触发后结束。") .font(.caption).foregroundStyle(.secondary) }
        }
        .alert("删除此价格提醒？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("取消", role: .cancel) { deleting = nil }
            Button("确认删除提醒", role: .destructive) {
                if let id = deleting { _ = vm.commitLedger { $0.priceAlerts.removeAll { $0.id == id } } }
                deleting = nil
            }
        } message: { Text("仅删除所选规则，不更改账户账目；取消保留原规则。") }
    }
}

import SwiftUI
import Charts
import UniformTypeIdentifiers

struct LegacyStockDetailView: View {
    @EnvironmentObject var vm: AppViewModel
    let stock: StockRef
    @State private var health: HealthCheck? = nil
    @State private var healthNote: String? = nil   // 空/失败/不支持分开写
    @State private var showHealthDetail = false
    @State private var trend: TrendAssessment? = nil
    @State private var trendNote: String? = nil
    @State private var showTrend = false
    @State private var anns: [NewsItem] = []
    @State private var annNote: String? = nil
    @State private var loading = true
    @State private var lotText = ""
    @State private var lotMsg = ""
    @State private var detailTab = 0
    @State private var chartMode = 0
    @State private var klines: [KLine] = []
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    var body: some View {
        let t = AppTheme.current(raw)
        PageScroll {
            // 照稿：名称/市场居中在导航下，价格大字+涨跌，时间一行
            VStack(alignment: .leading, spacing: 6) {
                Text(stock.name).font(.title2.weight(.semibold))
                Text("\(stock.market.badge) · \(stock.displayCode) · \(stock.market.currencyName)")
                    .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                if let q = vm.quotes[stock.id], DataFreshness.canDisplay(q) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(String(format: q.price < 10 ? "%.3f" : "%.2f", q.price))
                            .font(.system(size: 40, weight: .bold).monospacedDigit())
                            .foregroundStyle(t.changeColor(q.changePct))
                        Text(pctText(q.changePct))
                            .font(.system(size: 20, weight: .semibold).monospacedDigit())
                            .foregroundStyle(t.changeColor(q.changePct))
                    }
                    Text("\(DataFreshness.timeText(q.quoteTime)) · \(q.crossNote) · \(q.source)（延迟）")
                        .font(UIStyle.secondaryFont)
                        .foregroundStyle(q.trusted ? t.dim : t.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    if !q.trusted {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.circle")
                                .foregroundStyle(t.warningText)
                            Text("行情不可触发，已暂停信号和模拟成交，细节看查看依据")
                                .font(UIStyle.secondaryFont.weight(.medium))
                                .foregroundStyle(t.warningText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(t.warningBg).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                } else if vm.quotes[stock.id] != nil {
                    Text("—").font(.system(size: 40, weight: .bold))
                    DataStateView(state: vm.quotes[stock.id]?.crossNote.contains("冲突") == true ? .conflict : .expired,
                        title: "当前价不可用", detail: "来源冲突、过期或时间未知；旧参考单列，不用于估值和成交。")
                } else {
                    Text("—").font(.system(size: 40, weight: .bold))
                    DataStateView(state: loading ? .loading : .empty, title: loading ? "正在读取行情" : "尚未取得行情", detail: "下拉刷新，不以成本或示例值填充当前价。")
                }
            }
            if let q = vm.quotes[stock.id], !q.referenceQuotes.isEmpty {
                SpaceCard {
                    Text("来源参考值（不可成交，不取平均）").font(.headline)
                    ForEach(Array(q.referenceQuotes.enumerated()), id: \.offset) { _, ref in
                        Text("\(ref.source)：\(QuoteValidation.priceText(ref.price)) · \(DataFreshness.timeText(ref.time))")
                    }
                }
            }
            // 结论信息条：一句规则描述+局限
            HStack(spacing: 12) {
                Image(systemName: "info.circle").font(.system(size: 22)).foregroundStyle(t.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(trend?.headlineText ?? health.map { "个股体检综合 \($0.score) 分" } ?? "正在汇总这只股票的现状")
                        .font(UIStyle.bodySemibold).foregroundStyle(t.infoText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("规则描述，不代表后续涨跌。\(stock.market.rulesNote)")
                        .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.infoBg).clipShape(RoundedRectangle(cornerRadius: 16))
            // 走势图卡：日K/周K真实收盘线（非蜡烛不冒充K线）
            SpaceCard {
                Picker("走势", selection: $chartMode) {
                    Text("日线").tag(0)
                    Text("周线").tag(1)
                }.pickerStyle(.segmented)
                if klines.count >= 2 {
                    let pts = chartPoints
                    Chart(Array(pts.enumerated()), id: \.offset) { i, v in
                        LineMark(x: .value("期", i), y: .value("收盘", v))
                            .foregroundStyle(t.accent)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                        AreaMark(x: .value("期", i), y: .value("收盘", v))
                            .foregroundStyle(t.accent.opacity(0.10))
                    }
                    .chartXAxis(.hidden)
                    .frame(height: 200)
                    HStack {
                        Text(klines.first?.date ?? "").font(UIStyle.metaFont).foregroundStyle(t.dim)
                        Spacer()
                        Text("\(chartMode == 0 ? "日线" : "周线")走势 · 前复权收盘 · 东财专题（延迟）")
                            .font(UIStyle.metaFont).foregroundStyle(t.dim)
                        Spacer()
                        Text(klines.last?.date ?? "").font(UIStyle.metaFont).foregroundStyle(t.dim)
                    }
                } else {
                    IconRow(icon: "chart.line.uptrend.xyaxis", title: loading ? "走势加载中…" : "暂无走势数据",
                            sub: "日K拉到后这里显示真实收盘线", chevron: false)
                }
            }
            Picker("详情", selection: $detailTab) {
                Text("概览").tag(0)
                Text("公告").tag(1)
                Text("研究").tag(2)
            }.pickerStyle(.segmented)

            if detailTab == 0 {
            SpaceCard {
                CardTitle(title: "个股体检", sub: "五维，只翻译不预测 · 日K/估值东财专题（延迟）")
                if loading && health == nil { Text("体检中…").foregroundStyle(.secondary) }
                else if let h = health {
                    // 默认只显结论与限制，五维/估值细节折叠，详情不超长
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("综合").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                        Text("\(h.score)").font(UIStyle.keyNumberFont)
                        Text("分").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                    }
                    Text(healthExplain(h)).font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(h.note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let healthNote {
                        Text(healthNote).font(.caption).foregroundStyle(Color.warningGPT)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(showHealthDetail ? "收起五维细节" : "查看依据（五维与估值）") {
                        showHealthDetail.toggle()
                    }
                    .font(.subheadline.weight(.semibold))
                    if showHealthDetail {
                        LabeledContent("趋势", value: "\(h.trend)")
                        LabeledContent("动量", value: "\(h.momentum)")
                        LabeledContent("估值", value: "\(h.valuation)")
                        LabeledContent("质量", value: "\(h.quality)")
                        LabeledContent("风险", value: "\(h.risk)")
                        if let pe = h.pe { LabeledContent("市盈率 PE", value: String(format: "%.1f", pe)) }
                        if let pb = h.pb { LabeledContent("市净率 PB", value: String(format: "%.2f", pb)) }
                        if let roe = h.roe { LabeledContent("ROE", value: String(format: "%.1f%%", roe)) }
                    }
                } else {
                    Text(healthNote ?? "还没有体检数据（暂无），下拉刷新")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("重试") { Task { await load() } }
                        .font(.subheadline.weight(.semibold)).disabled(loading)
                }
            }
                SpaceCard {
                    Button { detailTab = 1 } label: {
                        IconRow(icon: "doc.text", title: "最新公告",
                                sub: anns.first.map { AnnouncementInterpreter.read(title: $0.title, body: $0.body, stockName: stock.name, date: $0.time).oneLine }
                                    ?? (stock.market == .hk ? "港股公告暂未接入" : "暂无公告"),
                                badge: anns.isEmpty ? nil : "新")
                    }.buttonStyle(.plain)
                    Divider().overlay(t.border)
                    Button { detailTab = 2 } label: {
                        IconRow(icon: "chart.line.uptrend.xyaxis", title: "历史相似走势",
                                sub: trend?.headlineText ?? "样本不足或数据受限时不给占比",
                                badge: "实验")
                    }.buttonStyle(.plain)
                    Divider().overlay(t.border)
                    Button { detailTab = 2 } label: {
                        IconRow(icon: "bell", title: "提醒状态",
                                sub: vm.priceAlerts.contains { $0.code == stock.code && $0.market == stock.market } ? "已设置价格提醒" : "尚未设置价格提醒")
                    }.buttonStyle(.plain)
                }
            }
            if detailTab == 1 {
            SpaceCard {
                CardTitle(title: "公告", sub: stock.market == .hk
                    ? "暂不支持：港股公告未接入"
                    : "优先巨潮官方披露，拿不到保留东财专题 · 点开看解读")
                if stock.market != .hk, !anns.isEmpty,
                   !anns.contains(where: { $0.official }) {
                    Text(OfficialAnnouncements.fallbackNote)
                        .font(.caption).foregroundStyle(Color.warningGPT)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(stock.market.rulesNote).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let annNote, stock.market != .hk {
                    Button("重试公告") { Task { await load() } }
                        .font(.subheadline.weight(.semibold)).disabled(loading)
                }
                if stock.market == .hk {
                    Text("暂不支持：当前数据源未接入港股公告，拿不到原文，不拿A股公告冒充。重要事项请以港交所披露为准。")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let annNote { Text(annNote).font(.caption).foregroundStyle(Color.warningGPT) }
                else if anns.isEmpty && !loading { Text("暂无公告（还没有数据）").foregroundStyle(.secondary) }
                ForEach(anns) { a in
                    AnnouncementRow(item: a, stockName: stock.name)
                }
            }
            }
            if detailTab == 2 {
            Button("查看报告") {}.disabled(true)
            Text("独立个股研究报告尚未建立；下方仅展示已有数据和规则依据。")
                .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
            if stock.market == .hk {
                SpaceCard {
                    CardTitle(title: "港股每手股数", sub: "确认后才驱动模拟成交")
                    if let n = vm.confirmedLotSize(for: stock) {
                        Text("已确认：每手\(n)股，模拟按此成交。填新数字可修改，清空确认后重新暂停。")
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("交易单位待核实：每手未确认，已暂停该股模拟成交和信号调仓。100股只作仓位风险情景估算，不进正式模拟账。\(HKLotAutoVerify.notConnectedNote)请按港交所/券商资料填每手股数确认。")
                            .foregroundStyle(Color.warningGPT)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        TextField("每手股数，如 100", text: $lotText)
                            .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                            .frame(minHeight: UIStyle.buttonHeight)
                        Button("确认") {
                            lotMsg = vm.confirmLotSize(stock: stock, shares: Int(lotText))
                        }.font(UIStyle.bodyFont.weight(.semibold))
                            .frame(minHeight: UIStyle.buttonHeight)
                        if vm.confirmedLotSize(for: stock) != nil {
                            Button("清除确认", role: .destructive) {
                                lotMsg = vm.confirmLotSize(stock: stock, shares: nil); lotText = ""
                            }.frame(minHeight: UIStyle.buttonHeight)
                        }
                    }
                    if !lotMsg.isEmpty { Text(lotMsg).font(.caption).foregroundStyle(t.dim) }
                    Text("费用分项（单边口径）：\(MarketRules.feeNote(market: .hk))")
                        .font(.caption).foregroundStyle(t.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(MarketRules.hkFeeBreakdown(
                        amount: vm.quotes[stock.id].map { $0.price * Double(vm.confirmedLotSize(for: stock) ?? 100) } ?? 100000).lines,
                        id: \.self) { line in
                        Text(line).font(.caption).foregroundStyle(t.dim)
                    }
                    if vm.confirmedLotSize(for: stock) == nil {
                        Text("上面金额按情景假设100股估算，只看费用量级，不代表可成交股数。")
                            .font(.caption).foregroundStyle(Color.warningGPT)
                    }
                }
            }
            SpaceCard {
                CardTitle(title: "历史相似走势", sub: "实验 · 之后5个交易日 · 样本<20不给占比")
                if let trend {
                    // 结论、样本数与限制默认同显；只折叠计算细节（分桶口径/失效条件）
                    Text(trend.headlineText).font(.system(size: 17, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    if let trendNote {
                        Text(trendNote).font(.caption).foregroundStyle(Color.warningGPT)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(HistoryCrossCheck.check(primary: [], secondary: nil).note)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(showTrend ? "收起计算细节" : "查看依据（分桶口径与失效条件）") {
                        showTrend.toggle()
                    }
                    .font(.subheadline.weight(.semibold))
                    if showTrend {
                        Text(trend.summaryText).font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("口径：类似情况按当时收盘价与20日均线、5日与20日均线、近10日涨跌分桶，只用当时以前数据；统计之后5个交易日。样本<20或行情过期/冲突时不给占比。")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(HistoryCrossCheck.check(primary: [], secondary: nil).note)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(loading ? "计算中…" : (trendNote ?? "还没有历史相似走势数据（暂无），下拉刷新"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !loading {
                        Button("重试") { Task { await load() } }
                            .font(.subheadline.weight(.semibold))
                    }
                }
            }
            PositionSizerCard(stock: stock)
            AHPremiumCard(stock: stock)
            PriceAlertsCard(stock: stock)
            }
        }
        .themeBackground()
        .navigationTitle("个股详情")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button(vm.watchlist.contains { $0.id == stock.id } ? "已在自选" : "加入自选") {
                    if !vm.watchlist.contains(where: { $0.id == stock.id }) {
                        _ = vm.commitLedger { $0.watchlist.append(stock) }
                    }
                }
                .font(UIStyle.bodySemibold).foregroundStyle(t.accent)
                .frame(maxWidth: .infinity, minHeight: UIStyle.buttonHeight)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.accent.opacity(0.6)))
                .background(t.surface).clipShape(RoundedRectangle(cornerRadius: 12))
                Button("设价格提醒") { detailTab = 2 }
                    .font(UIStyle.bodySemibold).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: UIStyle.buttonHeight)
                    .background(t.accent).clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal, UIStyle.pagePadding).padding(.vertical, 10)
            .background(t.surface.opacity(0.96))
        }
        .task { await load() }
        .refreshable { await load() }
    }
    private var chartPoints: [Double] {
        let closes = klines.map(\.close)
        if chartMode == 0 { return Array(closes.suffix(120)) }
        var weekly: [Double] = []
        for i in stride(from: 4, to: closes.count, by: 5) { weekly.append(closes[i]) }
        if let last = closes.last, weekly.last != last { weekly.append(last) }
        return Array(weekly.suffix(60))
    }
    private func load() async {
        guard vm.allowsNetwork else { loading = false; return }
        loading = true
        defer { loading = false }
        if let fresh = await QuoteService.announcements(for: stock) {
            anns = fresh; annNote = nil
            // 重要公告进提醒中心（去重在 addReminder 里），只提醒事实不作买卖信号
            for a in fresh {
                let reading = AnnouncementInterpreter.read(
                    title: a.title, body: a.body, stockName: stock.name, date: a.time)
                if reading.important {
                    vm.addReminder("重要公告：\(reading.oneLine)（\(a.time)）",
                                   dedupKey: "ann:\(stock.id):\(a.time):\(a.title)")
                }
            }
        } else {
            annNote = anns.isEmpty ? "公告拉取失败（东财专题），点重试或下拉刷新"
                                   : "公告本次更新失败（东财专题），显示上次数据"
        }
        let lines: [KLine]
        do {
            lines = try await QuoteService.klines(for: stock, limit: 250)
        } catch {
            // 失败不清空：旧体检/走势保留并标注是上次的，卡内可重试
            healthNote = health == nil
                ? "体检拉取失败（日K，东财专题），点重试或下拉刷新"
                : "体检本次更新失败（日K，东财专题），上面是上次结果；点重试或下拉刷新"
            trendNote = trend == nil
                ? "历史相似走势拉取失败（日K，东财专题），点重试或下拉刷新"
                : "历史相似走势本次更新失败，上面是上次结果；点重试或下拉刷新"
            return
        }
        klines = lines
        let closes = lines.map(\.close)
        if lines.count >= 21 {
            trend = TrendProbability.assess(
                closes: closes, asOf: lines.last?.date ?? "",
                blockedReason: TrendProbability.blockReason(quote: vm.quotes[stock.id]))
            trendNote = trend == nil ? "日K数据异常，历史相似走势暂不支持计算" : nil
        } else {
            trend = nil
            trendNote = "日K只有\(lines.count)个交易日（不足21个），历史相似走势暂不支持计算"
        }
        guard lines.count >= 60 else {
            health = nil
            healthNote = "日K只有\(lines.count)个交易日（不足60个），体检暂不支持计算"
            return
        }
        healthNote = nil
        let last = closes.last ?? 0
        let ma20 = closes.suffix(20).reduce(0, +) / 20
        let ma60 = closes.suffix(60).reduce(0, +) / 60
        let trendScore = last > ma20 && ma20 > ma60 ? 80 : (last > ma60 ? 60 : 35)
        let mom60 = closes.count > 60 ? (last / closes[closes.count - 61] - 1) * 100 : 0
        let momentum = max(10, min(90, 50 + Int(mom60)))
        var rets: [Double] = []
        for i in 1..<closes.count where closes[i - 1] > 0 { rets.append(closes[i] / closes[i - 1] - 1) }
        let mean = rets.reduce(0, +) / Double(max(1, rets.count))
        let squaredDeviations: [Double] = rets.map { value in
            let delta = value - mean
            return delta * delta
        }
        let variance: Double = squaredDeviations.reduce(0, +) / Double(max(1, rets.count))
        let vol: Double = sqrt(variance) * sqrt(250.0) * 100.0
        let risk = max(10, min(90, 90 - Int(vol)))
        let v = await QuoteService.valuation(for: stock)
        let valuation: Int
        if let pe = v.pe, pe > 0 { valuation = pe < 15 ? 80 : (pe < 30 ? 60 : (pe < 60 ? 40 : 25)) }
        else { valuation = 50 }
        let quality: Int
        if let roe = v.roe { quality = roe > 15 ? 85 : (roe > 8 ? 65 : (roe > 0 ? 45 : 25)) }
        else { quality = 50 }
        let score = (trendScore + momentum + valuation + quality + risk) / 5
        let note = stock.market == .hk
            ? "暂不支持：港股估值/ROE专题未接入，估值/质量按中性50分；日K为港币前复权。分数只帮你看懂现状，不是买卖建议。"
            : (v.pe == nil
            ? "ETF无个股基本面或估值数据缺失，估值/质量按中性50分。分数只帮你看懂现状，不是买卖建议。"
            : "估值 PE(TTM)/PB、ROE 近似TTM来自东财专题（延迟）。分数只帮你看懂现状，不是买卖建议。估值高不等于会跌，低不等于会涨。")
        health = HealthCheck(score: score, trend: trendScore, momentum: momentum,
                             valuation: valuation, quality: quality, risk: risk,
                             pe: v.pe, pb: v.pb, roe: v.roe, note: note)
    }
}



/// 公告一行：一句话结论先行，点开大白话解读（发生了什么/金额日期/影响/风险），保留原文链接
struct AnnouncementRow: View {
    let item: NewsItem
    let stockName: String
    @State private var expanded = false
    var body: some View {
        let reading = AnnouncementInterpreter.read(
            title: item.title, body: item.body, stockName: stockName, date: item.time)
        VStack(alignment: .leading, spacing: 4) {
            Button { expanded.toggle() } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(reading.oneLine)
                        .font(.subheadline.weight(reading.important ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        if !item.source.isEmpty {
                            Text(item.source).font(.caption).foregroundStyle(.secondary)
                        }
                        if !item.time.isEmpty {
                            Text(item.time).font(.caption).foregroundStyle(.secondary)
                        }
                        if reading.important {
                            Text("重要 · 已进提醒").font(.caption).foregroundStyle(Color.warningGPT)
                        }
                        Text(expanded ? "收起解读" : "点开大白话解读")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            if expanded && item.official && (item.body ?? "").isEmpty {
                // 官方原文未解析：只给标题/日期/原文链接，不补写解读
                Text("官方公告原文未解析，只显示标题与日期，点原文看全文。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let url = URL(string: item.url), !item.url.isEmpty {
                    Link("看公告原文 ›", destination: url).font(.subheadline)
                } else {
                    Text("原文链接未提供，以交易所/公司披露为准。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if expanded {
                Text(reading.what).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(reading.amountsDates).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(reading.impact).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(reading.risk).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(reading.basis).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let url = URL(string: item.url), !item.url.isEmpty {
                    Link("看公告原文 ›", destination: url).font(.subheadline)
                } else {
                    Text("原文链接未提供（专题源没给，暂不支持直达），以交易所/公司披露为准。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 体检讲人话：哪项强、哪项拖后腿、哪项缺数据
func healthExplain(_ h: HealthCheck) -> String {
    let dims = [("趋势", h.trend), ("动量", h.momentum), ("估值", h.valuation),
                ("质量", h.quality), ("风险", h.risk)]
    let strong = dims.max { $0.1 < $1.1 }
    let weak = dims.min { $0.1 < $1.1 }
    var text = ""
    if let strong { text += "相对强的是\(strong.0)（\(strong.1)分）" }
    if let weak { text += "，拖后腿的是\(weak.0)（\(weak.1)分）" }
    if h.pe == nil || h.roe == nil { text += "；估值/质量数据缺失，按中性50分算" }
    return text + "。综合分只帮你看懂现状，不是买卖结论。"
}

struct LegacyMoodView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "资金面与情绪", sub: "成交额新浪/腾讯专题 · 涨跌停/融资东财专题（延迟）")
                if let t = vm.mood.turnoverYi {
                    LabeledContent("两市成交额", value: String(format: "%.0f亿", t))
                }
                if let up = vm.mood.upCount, let down = vm.mood.downCount {
                    LabeledContent("涨跌家数（沪深）",
                                   value: "涨\(up) · 跌\(down)\(vm.mood.flatCount.map { " · 平\($0)" } ?? "")")
                }
                if let lu = vm.mood.limitUp {
                    LabeledContent("涨停家数\(vm.mood.poolDate.isEmpty ? "" : "（\(vm.mood.poolDate)）")",
                                   value: "\(lu)")
                }
                if let ld = vm.mood.limitDown { LabeledContent("跌停家数", value: "\(ld)") }
                if let lu = vm.mood.limitUp, let ld = vm.mood.limitDown {
                    Text(lu > ld ? "涨停比跌停多，短线情绪偏暖" : "跌停不比涨停少，短线情绪偏冷")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let m = vm.mood.marginYi {
                    LabeledContent("融资余额", value: String(format: "%.0f亿（%@）", m, vm.mood.marginDate))
                }
                if vm.mood.turnoverYi == nil && vm.mood.limitUp == nil && vm.mood.marginYi == nil {
                    Text("资金面数据拉取失败（新浪/腾讯/东财专题），没有旧数据可显示；下拉重试")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = vm.mood.problemNote {
                    Text(problem).font(.caption).foregroundStyle(Color.warningGPT)
                }
                if !vm.mood.sourceNote.isEmpty {
                    Text(vm.mood.sourceNote).font(.caption).foregroundStyle(.secondary)
                }
                Text(vm.mood.northNote).font(.caption).foregroundStyle(.secondary)
            }
        }
        .themeBackground()
        .navigationTitle("资金面与情绪")
        .task { await vm.refreshMood() }
        .refreshable { await vm.refreshMood() }
    }
}

struct BoardsView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var market: StockMarket = .a
    @State private var showGainers = true
    var body: some View {
        AppPage(title: "板块轮动") {
            Picker("市场", selection: $market) { Text("A股").tag(StockMarket.a); Text("港股").tag(StockMarket.hk) }.pickerStyle(.segmented)
            Text("分类来源：新浪专题；历史成分与来源日期未单独提供。").font(.caption).foregroundStyle(.secondary)
            if market == .hk { DataStateView(state: .empty, title: "港股板块序列尚未接入", detail: "不使用A股板块替代。") }
            else {
                HStack { Text("今日来源快照").font(.subheadline.weight(.semibold)); Spacer(); Button("近5日（资料未接入）") {}.disabled(true) }.frame(minHeight: 44)
                Picker("排序", selection: $showGainers) { Text("涨幅靠前").tag(true); Text("跌幅靠前").tag(false) }.pickerStyle(.segmented)
                if let note = vm.boardsNote { DataStateView(state: .failed, title: "本次板块资料未全部取得", detail: note) }
                let rows = showGainers ? vm.boardsTop : vm.boardsBottom
                if rows.isEmpty { DataStateView(state: .empty, title: "当前范围暂无板块资料", detail: "未取得资料不补排名。") }
                SpaceCard {
                    ForEach(rows) { board in
                        NavigationLink {
                            AppPage(title: board.name) {
                                SpaceCard { BoardRow(b: board) }
                                DataStateView(state: .empty, title: "成分列表尚未接入", detail: "不以领涨股冒充完整成分。当前数据源未保留可核对的成分日期与代码列表。")
                                Text("历史成分未核实时，历史成分回测暂停。").foregroundStyle(.secondary)
                            }
                        } label: { HStack { BoardRow(b: board); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }.frame(minHeight: 64) }.buttonStyle(.plain)
                        Divider()
                    }
                }
                Text("最近抓取 \(DataFreshness.timeText(vm.boardsUpdatedAt))；不能替代行情源时间。").font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard { Text("板块涨跌和成交额变化不等于资金净流入，也不代表之后排序。近5日序列和历史成分未接入，历史成分回测暂不可用。").font(.caption).foregroundStyle(.secondary) }
            Button("刷新本页资料") { Task { await vm.refreshBoards() } }.buttonStyle(PrimaryPageButtonStyle())
        }.task { await vm.refreshBoards() }.refreshable { await vm.refreshBoards() }
    }
}

struct BoardRow: View {
    let b: BoardItem
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 0) {
                Text(b.name).fixedSize(horizontal: false, vertical: true)
                if !b.leader.isEmpty {
                    Text("领涨 \(b.leader)").font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let amount = b.amountYi {
                Text(String(format: "成交%.0f亿", amount))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(pctText(b.changePct))
                .foregroundStyle(b.changePct >= 0 ? .red : .green)
                .frame(width: 76, alignment: .trailing)
        }
    }
}

struct BillboardView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        AppPage(title: "龙虎榜") {
            SpaceCard {
                CardTitle(title: "龙虎榜净买入靠前",
                          sub: "东财专题（延迟）\(vm.billboard.first.map { " · \($0.date)" } ?? "") · 同股多原因已合并，净额取最大一条不相加")
                if let note = vm.billboardNote {
                    Text(note).font(.caption).foregroundStyle(Color.warningGPT)
                } else if vm.billboard.isEmpty { Text("还没有龙虎榜数据（暂无），下拉刷新").foregroundStyle(.secondary) }
                ForEach(vm.billboard) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("\(item.name) \(item.code)")
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            Text(String(format: "净%@%.0f万", item.netAmt >= 0 ? "买" : "卖", abs(item.netAmt) / 10000))
                                .foregroundStyle(item.netAmt >= 0 ? .red : .green)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        Text("披露交易日：\(item.date) · \(item.reason)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            SpaceCard {
                Text("只展示来源返回的上榜披露信息，不能代表全市场机构动向或后续涨跌。原始披露链接未提供时，不伪造原文入口。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .themeBackground()
        .navigationTitle("龙虎榜").navigationBarTitleDisplayMode(.inline)
        .task { await vm.refreshBillboard() }
        .refreshable { await vm.refreshBillboard() }
    }
}

struct LegacyCalendarView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "未来重要事件", sub: "预计为惯例窗口 · 解禁东财专题（延迟）")
                if let note = vm.calendarNote {
                    Text(note).font(.caption).foregroundStyle(Color.warningGPT)
                } else if vm.calendar.isEmpty { Text("还没有日历数据（暂无），下拉刷新").foregroundStyle(.secondary) }
                ForEach(vm.calendar) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.date).font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1).fixedSize()
                            Text(item.kind).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).fixedSize()
                            Spacer(minLength: 0)
                        }
                        Text(item.title)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .themeBackground()
        .navigationTitle("重要日历")
        .task { await vm.refreshCalendar() }
        .refreshable { await vm.refreshCalendar() }
    }
}

struct LegacyRemindersView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "提醒中心", sub: "未读 \(vm.reminders.filter { !$0.read }.count) 条")
                Text("\(PriceAlertEngine.foregroundNote)最近检查：\(DataFreshness.timeText(vm.priceAlertLastCheckedAt))。失效分三类：数据异常暂停 / 规则到期 / 条件不再满足，原因写在每条价格提醒下面。")
                    .font(.caption).foregroundStyle(Color.warningGPT)
                    .fixedSize(horizontal: false, vertical: true)
                if vm.reminders.isEmpty { Text("暂无提醒（空）。").foregroundStyle(.secondary) }
                if vm.reminders.isEmpty { Text("暂无提醒。历史相似走势失效、重要公告、数据冲突/过期、价格提醒会出现在这里。").foregroundStyle(.secondary) }
                ForEach(vm.reminders) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text).foregroundStyle(r.read ? .secondary : .primary)
                        Text(r.date).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if vm.reminders.contains(where: { !$0.read }) {
                    Button("全部标为已读") {
                        _ = vm.commitLedger { state in
                            for i in state.reminders.indices { state.reminders[i].read = true }
                        }
                    }
                }
            }
            PriceAlertsCard()
        }
        .themeBackground()
        .navigationTitle("提醒中心")
    }
}

// MARK: 备份与恢复：导出带版本号 JSON，导入先预览再确认覆盖

struct BackupView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var exportURL: URL? = nil
    @State private var exportIntegrity: BackupFileIntegrity?
    @State private var importIntegrity: BackupFileIntegrity?
    @State private var showImporter = false
    @State private var pending: BackupPayload? = nil
    @State private var restorePlan: LedgerRestorePlan? = nil
    @State private var restoreMode = "merge"
    @AppStorage("lastBackupGeneratedGPT") private var lastGenerated = 0.0
    @State private var msg = ""
    @State private var preImport: BackupPayload? = Store.load("backupBeforeImport", nil)
    @State private var history: [LocalBackupRecord] = []
    @State private var clearConfirmation = false
    private let backupHistory = LocalBackupHistory()

    var body: some View {
        AppPage(title: "备份与恢复") {
            SpaceCard {
                Label("备份版本v2", systemImage: "doc.text").font(.title3.weight(.semibold))
                Text("包含账户、基线、暂停边界、提醒去重和主题设置；本地文件不上传。").font(.subheadline).foregroundStyle(.secondary)
                Text(lastGenerated > 0 ? "最近生成：\(DataFreshness.timeText(Date(timeIntervalSince1970: lastGenerated)))；是否另存请自行核对" : "尚无本机备份生成记录").font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("查看备份内容数量") {
                    Text("自选 \(vm.watchlist.count) 只 · 模拟账户 \(vm.accounts.count) 户（含成交记录） · 独立持仓 \(vm.holdings.count) 只")
                    Text("价格提醒 \(vm.priceAlerts.count) 条 · 港股每手已确认 \(vm.hkLotSizes.count) 只 · 提醒 \(vm.reminders.count) 条 · 当前主题")
                }.font(.subheadline).foregroundStyle(.secondary)
                Button(action: makeExport) {
                    Label("导出备份", systemImage: "square.and.arrow.up")
                }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
                Text("先生成本地文件，再分享或保存。").font(.caption).foregroundStyle(.secondary)
                if let url = exportURL {
                    ShareLink(item: url) {
                        Label("分享/保存备份文件", systemImage: "square.and.arrow.up")
                            .font(.body.bold())
                    }
                }
                if let exportIntegrity { BackupFileIntegrityView(integrity: exportIntegrity, prefix: "backup-export") }
                Divider()
                Picker("恢复方式", selection: $restoreMode) {
                    Text("覆盖（保留安全边界）").tag("replace")
                    Text("合并（同ID冲突拒绝）").tag("merge")
                }.accessibilityIdentifier("backup-restore-mode")
                Button { showImporter = true } label: { CompactMenuRow(icon: "doc.badge.arrow.up", title: "选择备份恢复", subtitle: "先看预览，确认后才写入") }.buttonStyle(.plain)
                Text("按所选合并或覆盖方式生成预览，确认后原子写入。v1按安全基线导入，账户与旧每手确认待核对；数据异常与暂停边界保留。请先导出当前备份。")
                    .font(.caption).foregroundStyle(.secondary)
                if let pre = preImport {
                    Button("恢复导入前的数据（\(pre.accounts.count) 户 · \(pre.watchlist.count) 只自选）") {
                        importIntegrity = nil
                        do { restorePlan = try vm.previewRestore(pre, mode: "replace"); pending = pre }
                        catch { msg = "未生成恢复预览：\(error.localizedDescription)" }
                    }
                    .font(.body.bold())
                }
                if !msg.isEmpty { Text(msg).font(.subheadline) }
            }
            SpaceCard {
                Label("最近备份记录", systemImage: "clock.arrow.circlepath").font(.title3.weight(.semibold))
                if history.isEmpty { Text(backupHistory.indexIsReadable ? "尚无本机生成记录，不填示例备份。" : "本机历史目录无法读取，未清除副本；请先核对本地文件。").foregroundStyle(.secondary) }
                ForEach(history) { record in
                    VStack(alignment: .leading, spacing: 8) {
                        Label("备份版本v\(record.version)", systemImage: "doc.text").font(.headline)
                        Text(record.createdAt.formatted(date: .numeric, time: .standard))
                        Text("\(record.bytes)字节 · \(FileManager.default.fileExists(atPath: backupHistory.url(record).path) ? "本机文件已生成；未确认外部另存" : "本机文件缺失，不能恢复")").font(.caption)
                        Button("预览恢复此备份") {
                            importIntegrity = nil
                            do {
                                let payload = try backupHistory.payload(record)
                                restorePlan = try vm.previewRestore(payload, mode: restoreMode); pending = payload
                            } catch { msg = "无法预览此本地备份，原账未改；请核对文件及所选恢复方式。" }
                        }.disabled(!FileManager.default.fileExists(atPath: backupHistory.url(record).path))
                    }.padding(.vertical, 8)
                    Divider()
                }
                Button("清除本机备份记录", role: .destructive) { clearConfirmation = true }.disabled(history.isEmpty)
            }
        }
        .onAppear { history = backupHistory.records() }
        .alert("清除本机生成的备份副本？", isPresented: $clearConfirmation) {
            Button("取消", role: .cancel) {}
            Button("确认清除副本", role: .destructive) {
                do { try backupHistory.clearGeneratedCopies(); history = backupHistory.records(); exportURL = nil; exportIntegrity = nil; lastGenerated = 0; msg = "本机生成副本已清除，当前账本和账户未改变。" }
                catch { history = backupHistory.records(); msg = "部分副本无法清除；当前账本和账户未改变，请核对本机文件。" }
            }
        } message: { Text("仅删除这些本机生成副本与历史记录；不删除当前账本、账户、导入前恢复点或您已另存到外部的文件。请先确认需要的副本已另存。") }
        .themeBackground()
        .navigationTitle("备份与恢复")
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
        .sheet(isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil; restorePlan = nil; importIntegrity = nil } })) {
            NavigationStack {
                if let payload = pending, let plan = restorePlan {
                    RestorePreviewPage(payload: payload, plan: plan, fileIntegrity: importIntegrity) {
                        if vm.confirmRestore(plan) {
                            msg = "恢复完成；安全暂停保留，不补过去成交"
                            restorePlan = nil; pending = nil
                        } else { msg = vm.ledgerError ?? "结果未确认，保留同一计划以便重试" }
                    } cancel: { restorePlan = nil; pending = nil }
                    if !msg.isEmpty { Text(msg).font(.subheadline).padding() }
                }
            }
        }
    }

    private func makeExport() {
        let payload = vm.makeBackup(theme: raw)
        if let problem = AppViewModel.backupProblem(payload) { msg = "未导出：\(problem)"; return }
        do {
            let record = try backupHistory.generate(payload)
            let url = backupHistory.url(record)
            let data = try Data(contentsOf: url)
            exportURL = url; exportIntegrity = BackupFileIntegrity(url: url, data: data, version: payload.version)
            lastGenerated = record.createdAt.timeIntervalSince1970
            history = backupHistory.records()
            msg = "备份文件已在本机生成；打开分享不代表已另存，请自行核对外部文件。"
        } catch {
            msg = "备份写入失败：\(error.localizedDescription)"
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        importIntegrity = nil
        guard case .success(let url) = result else {
            msg = "没选到文件"
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 8 * 1024 * 1024,
              let data = try? Data(contentsOf: url), data.count <= 8 * 1024 * 1024 else {
            msg = "文件无法读取或超过8MB，未生成恢复计划"
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let payload = try? dec.decode(BackupPayload.self, from: data) else {
            msg = "这不是股票量化的备份文件，或文件已损坏"
            return
        }
        if let problem = AppViewModel.backupProblem(payload) {
            msg = problem
            return
        }
        importIntegrity = BackupFileIntegrity(url: url, data: data, version: payload.version)
        do {
            restorePlan = try vm.previewRestore(payload, mode: restoreMode)
            pending = payload
        } catch { msg = "未恢复，预览失败或同ID冲突：\(error.localizedDescription)" }
    }
}


/// 仓位风险计算（收进个股详情，点开算）：最多股数与金额，费用计入，不作买卖建议
struct PositionSizerCard: View {
    @EnvironmentObject var vm: AppViewModel
    let stock: StockRef
    @State private var expanded = false
    @State private var capitalText = "100000"
    @State private var riskPctText = "1"
    @State private var riskAmountText = ""
    @State private var entryText = ""
    @State private var invalidText = ""
    @State private var volatilityText = "5"
    @State private var useVolatility = false
    var body: some View {
        SpaceCard {
            CardTitle(title: "仓位风险计算",
                      sub: "最多买多少不超风险预算 · 不是买卖建议")
            Button(expanded ? "收起计算" : "展开计算（总资金/可接受亏损/失效价或波动）") {
                expanded.toggle()
                if expanded, entryText.isEmpty, let q = vm.quotes[stock.id] {
                    entryText = String(format: "%.3f", q.price)
                }
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            if expanded {
                field("总资金（\(stock.market.currencyName)）", $capitalText)
                field("可接受亏损比例 %（与金额二选一，金额优先）", $riskPctText)
                field("可接受亏损金额（\(stock.market.currencyName)，可空）", $riskAmountText)
                field("计划买入价（\(stock.market.currencyName)）", $entryText)
                Toggle("用波动估算失效距离", isOn: $useVolatility)
                if useVolatility {
                    field("波动 %（失效价=买入价×(1-波动)）", $volatilityText)
                } else {
                    field("失效价（\(stock.market.currencyName)，低于买入价）", $invalidText)
                }
                if let result = result {
                    Text(result.lots > 0
                         ? "最多 \(result.lots) 手（\(result.shares)股），金额约 \(currencyText(result.amount, market: stock.market))，买入费用约 \(currencyText(result.buyFee, market: stock.market))，合计占用 \(currencyText(result.totalCost, market: stock.market))；到失效价预计亏损约 \(currencyText(result.lossAtInvalidation, market: stock.market))（预算 \(currencyText(result.riskBudget, market: stock.market))）。"
                         : "按这个预算连一手都装不下。")
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(result.note).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(invalidNote)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    private func field(_ label: String, _ text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer(minLength: 8)
            TextField("", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 120)
                .padding(8)
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.secondary.opacity(0.4)))
        }
    }
    /// 失效价不合理如实提示、不给股数
    private var invalidNote: String {
        if !useVolatility, let entry = Double(entryText), entry > 0,
           let invalid = Double(invalidText), invalid >= entry {
            return "失效价不合理：买入方向失效价（\(invalidText)）须低于买入价（\(entryText)），现在这样不给股数，改好再算。"
        }
        return "把总资金、可接受亏损、买入价和失效价（或波动）填好，这里自动算。失效价须低于买入价。"
    }
    private var result: PositionSizeResult? {
        PositionSizer.calculate(
            totalCapital: Double(capitalText) ?? 0,
            riskAmount: Double(riskAmountText),
            riskPct: Double(riskPctText),
            entryPrice: Double(entryText) ?? 0,
            invalidationPrice: useVolatility ? nil : Double(invalidText),
            volatilityPct: useVolatility ? Double(volatilityText) : nil,
            market: stock.market,
            isETF: stock.market == .a && QuoteService.isETFCode(stock.code),
            confirmedLotSize: vm.confirmedLotSize(for: stock))
    }
}

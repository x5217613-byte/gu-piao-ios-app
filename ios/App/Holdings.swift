import SwiftUI
import PhotosUI
import UIKit

// MARK: - 持仓导入：截图 OCR（Vision 本地识别不上传）+ 手动增改删
// 识别结果逐只核对、勾选确认才导入，绝不直接落库；识别不到股数/成本价的
// 留空让用户手填。不登券商、不连真实账户、不自动下单，只是本地记账。
// A股人民币与港股港币分开小计，无汇率不合并、不混算。

/// OCR 识别出的持仓候选（待用户核对，未确认前不落库）
struct HoldingCandidate: Identifiable {
    var id = UUID()
    var code: String            // 可能为空（只有名称），须用户手填/核对
    var name: String
    var market: StockMarket = .a
    var sharesText: String = "" // 识别不到为空，用户手填
    var costText: String = ""
    var selected: Bool = false
    var duplicate: Bool = false // 已在持仓里，导入将更新股数/成本
    var note: String = ""
    var stockId: String { "\(market.rawValue):\(code)" }
    var displayCode: String { market == .hk ? "\(code).HK" : code }
}

enum HoldingImport {
    /// 从 OCR 文字行解析持仓候选：代码/名称复用自选截图识别，
    /// 股数/成本价只认带标签的数字（成本/持仓/股数/数量/可用/股后缀），
    /// 认不准就留空手填，不拿现价/市值冒充成本。
    static func parse(lines: [String], existingIds: Set<String>) -> [HoldingCandidate] {
        let parsed = WatchlistOCR.parse(lines: lines, existing: [])
        var out: [HoldingCandidate] = []
        for cand in parsed.found {
            var h = HoldingCandidate(code: cand.code, name: cand.name, market: cand.market)
            // 在含代码/名称的行及随后两行里找带标签的股数/成本
            let anchors = lines.indices.filter {
                lines[$0].contains(cand.code) || (!cand.name.isEmpty && lines[$0].contains(cand.name))
            }
            var scope: [String] = []
            for a in anchors {
                for j in a...min(a + 2, lines.count - 1) where lines.indices.contains(j) {
                    if !scope.contains(lines[j]) { scope.append(lines[j]) }
                }
            }
            h.costText = labeledNumber(in: scope, labels: ["成本价", "成本", "买入价", "持仓成本"]) ?? ""
            h.sharesText = labeledShares(in: scope) ?? ""
            h.duplicate = existingIds.contains(h.stockId)
            finish(&h)
            out.append(h)
        }
        // 只有名称、没代码的也列出来，代码留空让用户手填，不猜
        for name in parsed.nameOnly where !out.contains(where: { $0.name == name }) {
            var h = HoldingCandidate(code: "", name: name)
            h.note = "只识别到名称，代码请手填核对"
            out.append(h)
        }
        return out
    }

    private static func finish(_ h: inout HoldingCandidate) {
        var notes: [String] = []
        if h.sharesText.isEmpty { notes.append("股数没识别到，请手填") }
        if h.costText.isEmpty { notes.append("成本价没识别到，请手填") }
        if h.duplicate { notes.append("已在持仓里，导入将更新股数/成本") }
        h.note = notes.joined(separator: "；")
        // 完整且不重复才默认勾选；不确定的一律等用户核对后自己勾
        h.selected = !h.sharesText.isEmpty && !h.costText.isEmpty && !h.duplicate
            && problem(code: h.code, market: h.market,
                       sharesText: h.sharesText, costText: h.costText) == nil
    }

    /// 标签后的第一个数字，如「成本价 12.34」「成本：12.34元」
    static func labeledNumber(in lines: [String], labels: [String]) -> String? {
        for line in lines {
            for label in labels {
                guard let range = line.range(of: label) else { continue }
                let tail = String(line[range.upperBound...])
                if let n = firstNumber(in: tail), n > 0 {
                    return trimNumber(n)
                }
            }
        }
        return nil
    }

    /// 股数：认「持仓/股数/数量/可用」标签后的整数，或数字+股后缀
    static func labeledShares(in lines: [String]) -> String? {
        for line in lines {
            for label in ["持仓股数", "持仓数量", "股数", "数量", "持仓", "可用"] {
                guard let range = line.range(of: label) else { continue }
                let tail = String(line[range.upperBound...])
                if let n = firstNumber(in: tail), n > 0, n < Double(Int.max), n == n.rounded() {
                    return String(Int(n))
                }
            }
            if let m = line.range(of: #"[+-]?[0-9][0-9,]*\s*股"#, options: .regularExpression),
               let n = firstNumber(in: String(line[m])), n > 0, n < Double(Int.max), n == n.rounded() {
                return String(Int(n))
            }
        }
        return nil
    }

    static func firstNumber(in text: String) -> Double? {
        guard let m = text.range(of: #"[+-]?[0-9][0-9,]*(\.[0-9]+)?"#, options: .regularExpression)
        else { return nil }
        guard let value = Double(text[m].replacingOccurrences(of: ",", with: "")), value.isFinite else { return nil }
        return value
    }

    private static func trimNumber(_ n: Double) -> String {
        n.isFinite && n >= 0 && n < Double(Int.max) && n == n.rounded() ? String(Int(n)) : String(format: "%g", n)
    }

    /// 导入校验：代码与市场匹配、股数正整数、成本价为正；非法返回原因拒绝导入
    static func problem(code: String, market: StockMarket,
                        sharesText: String, costText: String) -> String? {
        let c = code.trimmingCharacters(in: .whitespaces)
        if c.isEmpty { return "代码没填" }
        if !StockCodeParser.isValid(code: c, market: market) {
            return market == .hk ? "港股代码须5位数字" : "A股代码须6位且前缀合法"
        }
        let sharesRaw = sharesText.replacingOccurrences(of: ",", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard let shares = Int(sharesRaw), shares > 0 else {
            return "股数须是正整数"
        }
        guard let cost = Double(costText.trimmingCharacters(in: .whitespaces)),
              cost > 0, cost.isFinite else {
            return "成本价须大于0"
        }
        return nil
    }

    /// 本次导入内部重复（同市场同代码出现两次）提示
    static func duplicateIds(in candidates: [HoldingCandidate]) -> Set<String> {
        var seen = Set<String>(), dup = Set<String>()
        for c in candidates where c.selected && !c.code.isEmpty {
            if !seen.insert(c.stockId).inserted { dup.insert(c.stockId) }
        }
        return dup
    }
}

// MARK: - 持仓汇总：分币种小计，不合并

struct HoldingRow: Identifiable {
    var holding: Position
    var price: Double? = nil
    var marketValue: Double? = nil
    var pnl: Double? = nil          // 浮盈亏（市值-成本，未扣卖出费用）
    var pnlPct: Double? = nil
    var weightPct: Double? = nil    // 占同币种已计价市值比例
    var id: String { holding.id }
}

struct HoldingCurrencySummary: Identifiable {
    var market: StockMarket
    var rows: [HoldingRow]
    var marketValue: Double         // 已计价部分市值小计
    var costValue: Double
    var pnl: Double
    var pnlPct: Double? = nil
    var positionPct: Double? = nil  // 总仓位：市值/用户填的总资产（没填不给）
    var pricedCount: Int
    var id: String { market.rawValue }
}

enum HoldingSummary {
    static func summarize(holdings: [Position], prices: [String: Double],
                          totalAssets: [StockMarket: Double] = [:])
        -> [HoldingCurrencySummary] {
        [StockMarket.a, .hk].compactMap { market in
            let mine = holdings.filter { $0.market == market }
            guard !mine.isEmpty else { return nil }
            var rows = mine.map { h -> HoldingRow in
                var row = HoldingRow(holding: h)
                if let price = prices[h.id], price > 0 {
                    row.price = price
                    row.marketValue = price * Double(h.shares)
                    row.pnl = (price - h.cost) * Double(h.shares)
                    row.pnlPct = h.cost > 0 ? (price / h.cost - 1) * 100 : nil
                }
                return row
            }
            let mv = rows.compactMap(\.marketValue).reduce(0, +)
            let cost = rows.filter { $0.marketValue != nil }
                .reduce(0) { $0 + $1.holding.cost * Double($1.holding.shares) }
            for i in rows.indices where mv > 0 {
                if let v = rows[i].marketValue { rows[i].weightPct = v / mv * 100 }
            }
            var summary = HoldingCurrencySummary(
                market: market, rows: rows, marketValue: mv, costValue: cost,
                pnl: mv - cost, pricedCount: rows.filter { $0.price != nil }.count)
            summary.pnlPct = cost > 0 ? (mv - cost) / cost * 100 : nil
            if let assets = totalAssets[market], assets > 0 {
                summary.positionPct = mv / assets * 100
            }
            return summary
        }
    }
}

// MARK: - 持仓页（收进模拟/自选，首页不平铺）

struct HoldingsView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var showImport = false
    @State private var showManual = false
    @State private var assetsAText = ""
    @State private var assetsHKText = ""
    @State private var msg = ""

    var body: some View {
        let t = AppTheme.current(raw)
        let prices = vm.quotes.filter { DataFreshness.canDisplay($0.value) }.mapValues(\.price) // 过期/冲突行情不计入市值
        var assets: [StockMarket: Double] = [:]
        if let v = Double(assetsAText), v > 0 { assets[.a] = v }
        if let v = Double(assetsHKText), v > 0 { assets[.hk] = v }
        let summaries = HoldingSummary.summarize(
            holdings: vm.holdings, prices: prices, totalAssets: assets)
        return PageScroll {
            SpaceCard(goldBorder: true) {
                CardTitle(title: "我的持仓", sub: "截图导入/手动记账 · 本地保存")
                Text("不登券商、不连真实账户、不自动下单，只是把你自己的持仓记在这里算市值和浮盈亏。A股人民币与港股港币分开小计，没有汇率不合并。")
                    .font(.subheadline).foregroundStyle(t.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Button { showImport = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle")
                        Text("截图导入持仓").font(.body.bold())
                        Text("识别后逐只核对确认").font(.footnote).foregroundStyle(t.dim)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(t.dim)
                    }
                    .padding(14).background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.border))
                }
                .foregroundStyle(.primary)
                Button(showManual ? "收起手动添加" : "＋ 手动添加一只") { showManual.toggle() }
                    .font(.body.bold()).foregroundStyle(t.accent)
                if showManual { ManualHoldingForm(msg: $msg) }
                if !msg.isEmpty { Text(msg).font(.subheadline) }
            }
            if vm.holdings.isEmpty {
                SpaceCard {
                    Text("还没有持仓。截一张券商持仓图导入，或手动添加；识别不确定的不会直接落库，要你核对勾选确认。")
                        .foregroundStyle(t.dim)
                }
            }
            ForEach(summaries) { s in
                SpaceCard {
                    CardTitle(title: "\(s.market.displayName)持仓（\(s.market.currencyCode)）",
                              sub: "市值 \(currencyText(s.marketValue, market: s.market)) · 浮盈亏 \(s.pnl >= 0 ? "赚" : "亏") \(currencyText(abs(s.pnl), market: s.market))\(s.pnlPct.map { "（\(pctText($0))）" } ?? "")")
                    if s.pricedCount < s.rows.count {
                        Text("有 \(s.rows.count - s.pricedCount) 只没拉到现价，没计入市值小计，刷新行情后再看。")
                            .font(.caption).foregroundStyle(Color.warningGPT)
                    }
                    HStack(spacing: 8) {
                        Text("总资产（\(s.market.currencyName)，选填算总仓位）")
                            .font(.subheadline).layoutPriority(1)
                        Spacer(minLength: 8)
                        TextField("", text: s.market == .hk ? $assetsHKText : $assetsAText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 120).padding(8)
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(Color.secondary.opacity(0.4)))
                    }
                    if let pct = s.positionPct {
                        Text("总仓位约 \(String(format: "%.1f%%", pct))（市值/你填的总资产）。")
                            .font(.subheadline)
                    }
                    ForEach(s.rows) { row in
                        HoldingRowView(row: row)
                    }
                    Text(PortfolioRisk.assess(summary: s).note).font(.caption).foregroundStyle(Color.warningGPT)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(PortfolioRisk.assess(summary: s).lines) { line in
                        Text("\(line.name)：占\(String(format: "%.1f%%", line.weightPct))\(line.distanceToCostPct.map { "，距成本 \(pctText($0))" } ?? "，距成本暂无现价")")
                            .font(.caption).foregroundStyle(t.dim)
                    }
                    Text("浮盈亏未扣卖出费用；现价为延迟行情。占比是占同币种已计价市值。")
                        .font(.caption).foregroundStyle(t.dim)
                }
            }
        }
        .themeBackground()
        .navigationTitle("我的持仓")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await vm.refresh() }
        .sheet(isPresented: $showImport) {
            HoldingImportView().environmentObject(vm)
        }
    }
}

private struct HoldingRowView: View {
    @EnvironmentObject var vm: AppViewModel
    let row: HoldingRow
    @State private var sharesText = ""
    @State private var costText = ""
    @State private var editing = false
    @State private var note = ""
    var body: some View {
        let h = row.holding
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(h.name)（\(h.market == .hk ? "\(h.code).HK" : h.code) · \(h.market.badge)）")
                        .font(.body.bold()).fixedSize(horizontal: false, vertical: true)
                    Text("\(h.shares)股 · 成本 \(String(format: "%.3f", h.cost))\(h.market.currencyName)\(row.price.map { " · 现价 \(String(format: "%.3f", $0))" } ?? " · 现价暂无")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    if let mv = row.marketValue {
                        Text(currencyText(mv, market: h.market)).font(.body.bold())
                    }
                    if let pnl = row.pnl {
                        Text("\(pnl >= 0 ? "赚" : "亏") \(currencyText(abs(pnl), market: h.market))\(row.pnlPct.map { " \(pctText($0))" } ?? "")\(row.weightPct.map { " · 占比\(String(format: "%.1f%%", $0))" } ?? "")")
                            .font(.caption)
                            .foregroundStyle(pnl >= 0 ? .red : .green)
                    }
                }
            }
            HStack(spacing: 16) {
                Button(editing ? "收起" : "改股数/成本") {
                    editing.toggle()
                    sharesText = String(h.shares)
                    costText = String(format: "%g", h.cost)
                    note = ""
                }.font(.caption)
                Button("删除", role: .destructive) {
                    _ = vm.commitLedger { state in state.holdings.removeAll { $0.id == h.id } }
                }.font(.caption)
            }
            if editing {
                HStack(spacing: 8) {
                    TextField("股数", text: $sharesText).keyboardType(.numberPad)
                    TextField("成本价", text: $costText).keyboardType(.decimalPad)
                    Button("保存") {
                        if let problem = HoldingImport.problem(
                            code: h.code, market: h.market,
                            sharesText: sharesText, costText: costText) {
                            note = problem
                        } else {
                            let ok = vm.commitLedger { state in
                                if let i = state.holdings.firstIndex(where: { $0.id == h.id }) {
                                    state.holdings[i].shares = Int(sharesText.replacingOccurrences(of: ",", with: "")) ?? h.shares
                                    state.holdings[i].cost = Double(costText) ?? h.cost
                                }
                            }
                            if ok { editing = false } else { note = vm.ledgerError ?? "未保存" }
                        }
                    }.font(.body.bold())
                }
                .textFieldStyle(.roundedBorder)
                if !note.isEmpty { Text(note).font(.caption).foregroundStyle(Color.warningGPT) }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ManualHoldingForm: View {
    @EnvironmentObject var vm: AppViewModel
    @Binding var msg: String
    @State private var codeText = ""
    @State private var nameText = ""
    @State private var sharesText = ""
    @State private var costText = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("代码：A股6位（如600519）/ 港股00700、700.HK", text: $codeText)
                .autocorrectionDisabled()
            TextField("名称（可空，自动补）", text: $nameText)
            HStack(spacing: 8) {
                TextField("股数", text: $sharesText).keyboardType(.numberPad)
                TextField("成本价", text: $costText).keyboardType(.decimalPad)
            }
            Button("添加持仓") {
                guard let ref = StockCodeParser.ref(from: codeText) else {
                    msg = "代码认不出来：A股填6位，港股填00700或700.HK"
                    return
                }
                if let problem = HoldingImport.problem(
                    code: ref.code, market: ref.market,
                    sharesText: sharesText, costText: costText) {
                    msg = problem
                    return
                }
                let name = nameText.trimmingCharacters(in: .whitespaces)
                let holding = Position(
                    code: ref.code, name: name.isEmpty ? ref.name : name,
                    shares: Int(sharesText.replacingOccurrences(of: ",", with: "")) ?? 0,
                    cost: Double(costText) ?? 0, market: ref.market)
                let dup = vm.holdings.contains { $0.id == holding.id }
                vm.upsertHoldings([holding])
                msg = dup ? "\(holding.name) 已在持仓里，已更新股数/成本，正在刷新行情。"
                          : "已添加 \(holding.name)，正在刷新行情。"
                codeText = ""; nameText = ""; sharesText = ""; costText = ""
                Task { await vm.refresh() }
            }
            .font(.body.bold())
        }
        .textFieldStyle(.roundedBorder)
    }
}

// MARK: 截图导入持仓：识别 -> 逐只核对勾选 -> 确认导入

struct HoldingImportView: View {
    @EnvironmentObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var candidates: [HoldingCandidate] = []
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        let t = AppTheme.current(raw)
        NavigationStack {
            PageScroll {
                SpaceCard {
                    CardTitle(title: "截图导入持仓", sub: "选持仓截图，本地识别")
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 5, matching: .images) {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle")
                            Text("选持仓截图（最多5张）").font(.body.bold())
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(t.dim)
                        }
                        .padding(14).background(t.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.border))
                    }
                    .foregroundStyle(.primary)
                    Text("识别在手机本地完成（Vision），图片不上传、不登券商。识别结果不会直接落库：逐只核对名称/代码/股数/成本价，勾选确认后才导入；没识别到的股数/成本价请手填。")
                        .font(.footnote).foregroundStyle(t.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    if busy {
                        HStack(spacing: 10) { ProgressView(); Text("识别中…").foregroundStyle(t.dim) }
                    }
                    if !message.isEmpty { Text(message).font(.subheadline).foregroundStyle(t.dim) }
                }
                if !candidates.isEmpty {
                    SpaceCard {
                        CardTitle(title: "识别到 \(candidates.count) 只", sub: "逐只核对，勾选要导入的")
                        ForEach($candidates) { $cand in
                            VStack(alignment: .leading, spacing: 6) {
                                Toggle(isOn: $cand.selected) {
                                    Text("\(cand.name.isEmpty ? "（名称待填）" : cand.name) · \(cand.market.badge)")
                                        .font(.body.bold())
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                HStack(spacing: 8) {
                                    TextField("代码", text: $cand.code).autocorrectionDisabled()
                                    TextField("名称", text: $cand.name)
                                }
                                HStack(spacing: 8) {
                                    TextField("股数（手填）", text: $cand.sharesText)
                                        .keyboardType(.numberPad)
                                    TextField("成本价（手填）", text: $cand.costText)
                                        .keyboardType(.decimalPad)
                                }
                                if !cand.note.isEmpty {
                                    Text(cand.note).font(.caption).foregroundStyle(Color.warningGPT)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .padding(12).background(t.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        Button { importSelected() } label: {
                            Text("确认导入勾选的 \(candidates.filter(\.selected).count) 只")
                                .font(.body.bold()).foregroundStyle(t.onAccent)
                                .frame(maxWidth: .infinity).padding(.vertical, 13)
                                .background(t.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
            }
            .navigationTitle("导入持仓")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: pickerItems) { items in
                guard !items.isEmpty else { return }
                Task { await load(items) }
            }
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        busy = true; message = ""; candidates = []
        var lines: [String] = []
        var loadFailed = 0
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) {
                lines += await WatchlistOCR.recognize(img)
            } else {
                loadFailed += 1
            }
        }
        pickerItems = []
        candidates = HoldingImport.parse(
            lines: lines, existingIds: Set(vm.holdings.map(\.id)))
        busy = false
        if loadFailed > 0 && candidates.isEmpty {
            message = "有 \(loadFailed) 张图读不出来，换一张截图再试。"
        } else if candidates.isEmpty {
            message = "没识别到持仓。换一张包含股票名称/代码、股数和成本价的持仓截图再试，也可以手动添加。"
        } else {
            message = "逐只核对：股数/成本价没识别到的手填，确认无误勾选后点导入。没勾选的不会导入。"
        }
    }

    private func importSelected() {
        let selected = candidates.filter(\.selected)
        guard !selected.isEmpty else {
            message = "先勾选要导入的持仓。"
            return
        }
        let dup = HoldingImport.duplicateIds(in: candidates)
        if !dup.isEmpty {
            message = "勾选里有重复股票（\(dup.joined(separator: "、"))），只保留一只再导入。"
            return
        }
        var holdings: [Position] = []
        for cand in selected {
            // 代码可能被用户改过，按输入重新归一市场
            let ref = StockCodeParser.ref(from: cand.code)
            let code = ref?.code ?? cand.code.trimmingCharacters(in: .whitespaces)
            let market = ref?.market ?? cand.market
            if let problem = HoldingImport.problem(
                code: code, market: market,
                sharesText: cand.sharesText, costText: cand.costText) {
                message = "\(cand.name.isEmpty ? code : cand.name)：\(problem)，改好再导入（还没落库）。"
                return
            }
            holdings.append(Position(
                code: code,
                name: cand.name.trimmingCharacters(in: .whitespaces).isEmpty
                    ? (ref?.name ?? code) : cand.name,
                shares: Int(cand.sharesText.replacingOccurrences(of: ",", with: "")) ?? 0,
                cost: Double(cand.costText) ?? 0, market: market))
        }
        guard vm.upsertHoldings(holdings) else { message = vm.ledgerError ?? "未导入"; return }
        message = "已导入 \(holdings.count) 只持仓（重复的已更新股数/成本），正在刷新行情。"
        candidates = []
        Task { await vm.refresh() }
    }
}

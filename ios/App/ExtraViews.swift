import SwiftUI
import UniformTypeIdentifiers

struct StockDetailView: View {
    @EnvironmentObject var vm: AppViewModel
    let stock: StockRef
    @State private var health: HealthCheck? = nil
    @State private var anns: [NewsItem] = []
    @State private var loading = true
    var body: some View {
        PageScroll {
            SpaceCard { CardTitle(title: "行情"); QuoteRow(stock: stock) }
            SpaceCard {
                CardTitle(title: "个股体检", sub: "五维，只翻译不预测")
                if loading { Text("体检中…").foregroundStyle(.secondary) }
                else if let h = health {
                    Text("综合 \(h.score) 分").font(.title3.bold())
                    LabeledContent("趋势", value: "\(h.trend)")
                    LabeledContent("动量", value: "\(h.momentum)")
                    LabeledContent("估值", value: "\(h.valuation)")
                    LabeledContent("质量", value: "\(h.quality)")
                    LabeledContent("风险", value: "\(h.risk)")
                    if let pe = h.pe { LabeledContent("市盈率 PE", value: String(format: "%.1f", pe)) }
                    if let pb = h.pb { LabeledContent("市净率 PB", value: String(format: "%.2f", pb)) }
                    if let roe = h.roe { LabeledContent("ROE", value: String(format: "%.1f%%", roe)) }
                    Text(healthExplain(h)).font(.subheadline)
                    Text(h.note).font(.caption).foregroundStyle(.secondary)
                } else { Text("数据拉取失败，下拉重试").foregroundStyle(.secondary) }
            }
            SpaceCard {
                CardTitle(title: "公告")
                if anns.isEmpty { Text("暂无公告或拉取失败").foregroundStyle(.secondary) }
                ForEach(anns) { a in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title)
                        if !a.time.isEmpty { Text(a.time).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .themeBackground()
        .navigationTitle(stock.name)
        .task { await load() }
        .refreshable { await load() }
    }
    private func load() async {
        loading = true
        defer { loading = false }
        anns = await QuoteService.announcements(for: stock)
        guard let lines = try? await QuoteService.klines(for: stock, limit: 250),
              lines.count >= 60 else { health = nil; return }
        let closes = lines.map(\.close)
        let last = closes.last ?? 0
        let ma20 = closes.suffix(20).reduce(0, +) / 20
        let ma60 = closes.suffix(60).reduce(0, +) / 60
        let trend = last > ma20 && ma20 > ma60 ? 80 : (last > ma60 ? 60 : 35)
        let mom60 = closes.count > 60 ? (last / closes[closes.count - 61] - 1) * 100 : 0
        let momentum = max(10, min(90, 50 + Int(mom60)))
        var rets: [Double] = []
        for i in 1..<closes.count where closes[i - 1] > 0 { rets.append(closes[i] / closes[i - 1] - 1) }
        let mean = rets.reduce(0, +) / Double(max(1, rets.count))
        let vol = sqrt(rets.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(1, rets.count))) * sqrt(250) * 100
        let risk = max(10, min(90, 90 - Int(vol)))
        let v = await QuoteService.valuation(for: stock)
        let valuation: Int
        if let pe = v.pe, pe > 0 { valuation = pe < 15 ? 80 : (pe < 30 ? 60 : (pe < 60 ? 40 : 25)) }
        else { valuation = 50 }
        let quality: Int
        if let roe = v.roe { quality = roe > 15 ? 85 : (roe > 8 ? 65 : (roe > 0 ? 45 : 25)) }
        else { quality = 50 }
        let score = (trend + momentum + valuation + quality + risk) / 5
        let note = v.pe == nil
            ? "ETF或估值数据缺失，估值/质量按中性50分。分数只帮你看懂现状，不是买卖建议。"
            : "分数只帮你看懂现状，不是买卖建议。估值高不等于会跌，低不等于会涨。"
        health = HealthCheck(score: score, trend: trend, momentum: momentum,
                             valuation: valuation, quality: quality, risk: risk,
                             pe: v.pe, pb: v.pb, roe: v.roe, note: note)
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

struct MoodView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "资金面与情绪", sub: "东财专题（延迟）· 缺数据会标暂无")
                if let t = vm.mood.turnoverYi {
                    LabeledContent("两市成交额", value: String(format: "%.0f亿", t))
                }
                if let up = vm.mood.upCount, let down = vm.mood.downCount {
                    LabeledContent("上涨 / 下跌家数", value: "\(up) / \(down)")
                    Text(up > down ? "涨的比跌的多，情绪偏暖" : "跌的比涨的多，情绪偏冷")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let lu = vm.mood.limitUp { LabeledContent("涨停家数", value: "\(lu)") }
                if let ld = vm.mood.limitDown { LabeledContent("跌停家数", value: "\(ld)") }
                if let m = vm.mood.marginYi {
                    LabeledContent("融资余额", value: String(format: "%.0f亿（%@）", m, vm.mood.marginDate))
                }
                if vm.mood.turnoverYi == nil && vm.mood.limitUp == nil {
                    Text("数据拉取失败，下拉重试").foregroundStyle(.secondary)
                }
                Text(vm.mood.northNote).font(.caption).foregroundStyle(.secondary)
            }
        }
        .themeBackground()
        .navigationTitle("资金面与情绪")
        .refreshable { await vm.refresh() }
    }
}

struct BoardsView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "涨幅靠前板块", sub: "东财专题（延迟）")
                if vm.boardsTop.isEmpty { Text("数据拉取失败，下拉重试").foregroundStyle(.secondary) }
                ForEach(vm.boardsTop) { b in BoardRow(b: b) }
            }
            SpaceCard {
                CardTitle(title: "跌幅靠前板块")
                ForEach(vm.boardsBottom) { b in BoardRow(b: b) }
            }
            SpaceCard {
                Text("板块轮动只说明钱今天去了哪，不代表明天还去。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .themeBackground()
        .navigationTitle("板块轮动")
        .refreshable { await vm.refresh() }
    }
}

struct BoardRow: View {
    let b: BoardItem
    var body: some View {
        HStack {
            Text(b.name); Spacer()
            Text(String(format: "主力%@%.1f亿", b.inflow >= 0 ? "流入" : "流出", abs(b.inflow) / 1e8))
                .font(.caption).foregroundStyle(.secondary)
            Text(pctText(b.changePct))
                .foregroundStyle(b.changePct >= 0 ? .red : .green)
                .frame(width: 76, alignment: .trailing)
        }
    }
}

struct BillboardView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "龙虎榜净买入靠前\(vm.billboard.first.map { "（\($0.date)）" } ?? "")")
                if vm.billboard.isEmpty { Text("数据拉取失败，下拉重试").foregroundStyle(.secondary) }
                ForEach(vm.billboard) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("\(item.name) \(item.code)")
                            Spacer()
                            Text(String(format: "净%@%.0f万", item.netAmt >= 0 ? "买" : "卖", abs(item.netAmt) / 10000))
                                .foregroundStyle(item.netAmt >= 0 ? .red : .green)
                        }
                        Text(item.reason).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            SpaceCard {
                Text("上榜只说明波动大、资金进出多，不等于会涨。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .themeBackground()
        .navigationTitle("龙虎榜")
        .refreshable { await vm.refresh() }
    }
}

struct CalendarView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "未来重要事件（预计为惯例窗口）")
                if vm.calendar.isEmpty { Text("下拉刷新").foregroundStyle(.secondary) }
                ForEach(vm.calendar) { item in
                    HStack {
                        Text(item.date).font(.caption).foregroundStyle(.secondary)
                        Text(item.title)
                        Spacer()
                        Text(item.kind).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .themeBackground()
        .navigationTitle("重要日历")
        .refreshable { await vm.refresh() }
    }
}

struct RemindersView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "提醒中心")
                if vm.reminders.isEmpty { Text("暂无提醒。自选涨跌超5%会出现在这里。").foregroundStyle(.secondary) }
                ForEach(vm.reminders) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.text).foregroundStyle(r.read ? .secondary : .primary)
                        Text(r.date).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if vm.reminders.contains(where: { !$0.read }) {
                    Button("全部标为已读") {
                        for i in vm.reminders.indices { vm.reminders[i].read = true }
                        Store.save("reminders", vm.reminders)
                    }
                }
            }
        }
        .themeBackground()
        .navigationTitle("提醒中心")
    }
}

// MARK: 备份与恢复：导出带版本号 JSON，导入先预览再确认覆盖

struct BackupView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appTheme") private var raw = AppTheme.navy.rawValue
    @State private var exportURL: URL? = nil
    @State private var showImporter = false
    @State private var pending: BackupPayload? = nil
    @State private var msg = ""

    var body: some View {
        PageScroll {
            SpaceCard {
                CardTitle(title: "备份与恢复", sub: "换手机/重装前先导出")
                Text("备份包含：自选 \(vm.watchlist.count) 只、模拟账户 \(vm.accounts.count) 户（含成交记录）、提醒 \(vm.reminders.count) 条、当前主题。文件只存在你手里，不上传。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("生成备份文件") { makeExport() }
                    .font(.body.bold())
                if let url = exportURL {
                    ShareLink(item: url) {
                        Label("分享/保存备份文件", systemImage: "square.and.arrow.up")
                            .font(.body.bold())
                    }
                }
                Divider()
                Button("导入备份文件…") { showImporter = true }
                    .font(.body.bold())
                Text("导入会覆盖现在的自选、模拟账和提醒。导入前会先预览内容、等你确认，并自动另存一份导入前的数据。")
                    .font(.caption).foregroundStyle(.secondary)
                if !msg.isEmpty { Text(msg).font(.subheadline) }
            }
        }
        .themeBackground()
        .navigationTitle("备份与恢复")
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
        .alert("确认导入这份备份？",
               isPresented: Binding(get: { pending != nil },
                                    set: { if !$0 { pending = nil } })) {
            Button("取消", role: .cancel) { pending = nil }
            Button("确认覆盖导入", role: .destructive) {
                if let p = pending {
                    vm.applyBackup(p)
                    msg = "导入完成：自选 \(p.watchlist.count) 只、模拟账户 \(p.accounts.count) 户。回首页刷新行情。"
                }
                pending = nil
            }
        } message: {
            if let p = pending {
                Text("备份版本 v\(p.version)，导出于 \(p.exportedAt.formatted())。含自选 \(p.watchlist.count) 只、模拟账户 \(p.accounts.count) 户、提醒 \(p.reminders.count) 条。导入会覆盖当前数据。")
            }
        }
    }

    private func makeExport() {
        let payload = vm.makeBackup(theme: raw)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(payload) else {
            msg = "备份生成失败，再试一次"
            return
        }
        let fmt = DateFormatter(); fmt.dateFormat = "yyyyMMdd-HHmm"
        let name = "股票量化备份-\(fmt.string(from: Date())).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            exportURL = url
            msg = "备份文件已生成，点上面分享保存到文件/微信。"
        } catch {
            msg = "备份写入失败：\(error.localizedDescription)"
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            msg = "没选到文件"
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            msg = "文件读不了，换一份备份试试"
            return
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let payload = try? dec.decode(BackupPayload.self, from: data) else {
            msg = "这不是股票量化的备份文件，或文件已损坏"
            return
        }
        guard payload.version == 1 else {
            msg = "备份版本 v\(payload.version) 本版还不支持，先更新App"
            return
        }
        pending = payload
    }
}

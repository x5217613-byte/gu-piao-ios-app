import SwiftUI
import Charts

enum StockDetailSection: Int, CaseIterable, Identifiable {
    case overview, announcements, research
    var id: Int { rawValue }
    var title: String { ["概览", "公告", "研究"][rawValue] }
}
struct StockDetailView: View {
    @EnvironmentObject var vm: AppViewModel
    let stock: StockRef
    @State private var section: StockDetailSection
    @State private var lines: [KLine] = []
    @State private var announcements: [NewsItem] = []
    @State private var note = ""
    @State private var loading = false
    @Environment(\.dynamicTypeSize) private var typeSize
    init(stock: StockRef, section: StockDetailSection = .overview, initialLines: [KLine] = [], initialAnnouncements: [NewsItem] = []) {
        self.stock = stock; _section = State(initialValue: section); _lines = State(initialValue: initialLines); _announcements = State(initialValue: initialAnnouncements)
    }
    var body: some View {
        AppPage(title: "个股详情") {
            SpaceCard {
                Text(stock.name).font(.title2.weight(.semibold))
                Text("\(stock.displayCode) · \(stock.market.badge)").font(.subheadline).foregroundStyle(.secondary)
                if let q = vm.quotes[stock.id], let price = QuoteValidation.currentPrice(q) {
                    HStack { Text(String(format: "%.3f", price)).font(section == .overview ? .largeTitle.weight(.semibold) : .title2.weight(.semibold)).monospacedDigit(); ChangePill(pct: q.changePct) }
                    if section == .overview {
                        Text(q.crossNote).font(.caption)
                        PageEvidenceLine(sourceTime: DataFreshness.timeText(q.quoteTime), fetchedAt: q.fetchedAt)
                    } else { Text("来源时间 \(DataFreshness.timeText(q.quoteTime))").font(.caption).foregroundStyle(.secondary) }
                } else {
                    Text("—").font(.largeTitle)
                    DataStateView(state: vm.quotes[stock.id]?.crossNote.contains("冲突") == true ? .conflict : .expired,
                        title: "有效当前价不可用", detail: "相关信号与模拟暂停，旧参考不能用于成交。")
                    if let q = vm.quotes[stock.id], q.price.isFinite, q.price > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("旧价格参考 · 不可用于成交").font(.subheadline.weight(.semibold))
                            Text("\(QuoteValidation.priceText(q.price)) · \(DataFreshness.timeText(q.quoteTime))")
                            Text(q.crossNote).font(.caption).foregroundStyle(.secondary)
                        }.padding(12).background(Color.secondary.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    Button("重试行情") { Task { await vm.refresh(quotesOnly: true) } }.buttonStyle(.borderedProminent)
                }
                if let q = vm.quotes[stock.id], !q.referenceQuotes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("两源原值（不取平均）").font(.subheadline.weight(.semibold))
                        ForEach(Array(q.referenceQuotes.enumerated()), id: \.offset) { _, ref in Text("\(ref.source) · \(QuoteValidation.priceText(ref.price)) · \(DataFreshness.timeText(ref.time))") }
                    }
                    DisclosureGroup("查看判定规则") {
                        Text("价差容忍 max(0.01元,较低价×0.1%)。冲突不触发；第三源只诊断，不裁决放行。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            BlueChoice(options: StockDetailSection.allCases.map { ($0.title, $0) }, selection: $section)
            if section == .overview { overview }
            if section == .announcements { announcementList }
            if section == .research { research }
            if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
        }.task(id: section) { await load() }.refreshable { await load() }
    }
    private var overview: some View {
        Group {
            SpaceCard {
                Text("历史收盘走势").font(.headline)
                if lines.count > 1 {
                    Chart(Array(lines.enumerated()), id: \.offset) { index, line in LineMark(x: .value("交易日", index), y: .value("收盘", line.close)) }.frame(height: 170)
                    Text("\(lines.first?.date ?? "") — \(lines.last?.date ?? "") · 日K收盘，不是分钟分时或未来曲线").font(.caption).foregroundStyle(.secondary)
                } else { DataStateView(state: loading ? .loading : .empty, title: "历史走势资料不足", detail: "取得真实历史数据后再绘制。") }
                if let q = vm.quotes[stock.id], DataFreshness.canTrigger(q), let signal = vm.signals.first(where: { $0.stock.id == stock.id }) { Text(signal.reason); Text(signal.limitation).font(.caption) }
                else { Text("可用规则依据不足，不产生新结论。").foregroundStyle(.secondary) }
            }
            SpaceCard {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 12) {
                    NavigationLink { StockHealthPage(context: StockPageContext(stock: stock)) } label: { actionLabel("个股体检", "heart.text.square") }
                    NavigationLink { StockPositionRiskPage(context: StockPageContext(stock: stock)) } label: { actionLabel("仓位风险", "shield") }
                    NavigationLink { BoardLotPage(context: StockPageContext(stock: stock)) } label: { actionLabel("每手确认", "square.grid.3x3") }
                    NavigationLink { PriceAlertCreationPage(stock: stock) } label: { actionLabel("价格提醒", "bell") }
                }
            }.buttonStyle(.plain)
            HStack {
                let exists = vm.watchlist.contains { $0.id == stock.id }
                Button(exists ? "已在自选" : "加入自选") {
                    if !vm.commitLedger(change: { if !$0.watchlist.contains(where: { $0.id == stock.id }) { $0.watchlist.append(stock) } }) { note = vm.ledgerError ?? "未加入" }
                }.buttonStyle(.bordered).frame(minWidth: 100, minHeight: 48).disabled(exists || vm.ledger == nil)
                NavigationLink("设价格提醒") { PriceAlertCreationPage(stock: stock) }.buttonStyle(PrimaryPageButtonStyle())
            }
        }
    }
    private func actionLabel(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 8) { Image(systemName: icon).font(.title2); Text(title).font(.caption).multilineTextAlignment(.center) }.frame(maxWidth: .infinity, minHeight: 64)
    }
    private var announcementList: some View {
        Group {
            if stock.market == .hk { DataStateView(state: .empty, title: "港股公告尚未接入", detail: "不拿A股公告冒充，请查港交所披露易原文。") }
            else if announcements.isEmpty { DataStateView(state: loading ? .loading : .empty, title: "尚无可展示公告", detail: "暂无与抓取失败分别由下方状态说明，不判定利好利空。") }
            ForEach(announcements) { item in
                NavigationLink { AnnouncementReadingPage(item: item, stock: stock) } label: {
                    SpaceCard { IconRow(icon: item.title.contains("更正") ? "arrow.clockwise" : "doc.text", title: item.title, sub: "\(item.time) · \(item.source)") }
                }.buttonStyle(.plain)
            }
        }
    }
    private var research: some View {
        SpaceCard {
            NavigationLink { StockHealthPage(context: StockPageContext(stock: stock)) } label: { IconRow(icon: "heart.text.square", title: "个股体检", sub: "真实已支持的五项数据") }
            NavigationLink { SimilarHistoryPage(context: StockPageContext(stock: stock)) } label: { IconRow(icon: "chart.line.uptrend.xyaxis", title: "历史相似走势", sub: "实验 · 样本不足20不显示占比") }
            NavigationLink { RollingResearchPage(context: StockPageContext(stock: stock)) } label: { IconRow(icon: "arrow.triangle.2.circlepath", title: "滚动样本外验证", sub: "当前仅双均线真实实现") }
            if AHPremium.pair(for: stock) != nil { NavigationLink { AppPage(title: "AH对照") { AHPremiumCard(stock: stock) } } label: { IconRow(icon: "arrow.left.arrow.right", title: "AH对照", sub: "仅已知配对，核对来源时刻") } }
            NavigationLink("查看报告") { ResearchEvidenceReportPage(stock: stock) }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
            Text("只读已有证据与缺项；不同币种、时点和实验结果分开，不拼凑综合评分或买卖结论。").font(.caption).foregroundStyle(.secondary)
        }.buttonStyle(.plain)
    }
    @MainActor private func load() async {
        #if DEBUG
        if UIEvidenceFixtures.research && section == .announcements {
            announcements = UIEvidenceFixtures.announcements(for: stock); note = "演示公告，非真实披露"; return
        }
        #endif
        guard vm.allowsNetwork else { return }
        loading = true; defer { loading = false }
        if section == .announcements {
            guard stock.market == .a else { return }
            if let result = await QuoteService.announcements(for: stock) { announcements = result; note = "" }
            else { note = "公告请求失败；保留已有公告及其原始时间。" }
        } else if section == .overview {
            do {
                lines = try await QuoteService.klines(for: stock, limit: 250); note = ""
                vm.researchHistories[stock.id] = ResearchHistoryEvidence(stockID: stock.id, lines: lines, source: "东财专题前复权收盘（日线，单历史源）", fetchedAt: Date())
            }
            catch { note = "历史日K请求失败；旧结果若存在仅作原日期参考。" }
        }
    }
}

struct AnnouncementReadingPage: View {
    let item: NewsItem
    let stock: StockRef
    var body: some View {
        AppPage(title: "公告解读") {
            SpaceCard { Text(item.title).font(.title3.weight(.semibold)); Text("\(stock.name) · \(item.time)"); Text(item.source).font(.caption) }
            SpaceCard {
                Label("已知事实", systemImage: "doc.text").font(.headline)
                Text("公告标题：\(item.title)")
                if let body = item.body, !body.isEmpty {
                    let reading = AnnouncementInterpreter.read(title: item.title, body: body, stockName: stock.name, date: item.time)
                    Text(reading.what); Text(reading.amountsDates)
                    Text("规则化整理，核对原文；不是人工核实摘要。").font(.caption).foregroundStyle(.secondary)
                    DisclosureGroup {
                        Text(body).textSelection(.enabled).accessibilityIdentifier("announcement-original-body")
                    } label: { Text("查看已取得原文") }
                } else { Text("尚未取得或解析公告正文，仅能确认来源提供的标题与日期，不补造正文摘要。") }
            }
            SpaceCard { Label("尚不确定", systemImage: "exclamationmark.circle").font(.headline); Text("统计范围、执行细节及后续影响需查原文与后续披露，不给涨跌判断。") }
            if let url = URL(string: item.url), ["https", "http"].contains(url.scheme ?? "") { Link("查看原文", destination: url).buttonStyle(.borderedProminent).frame(minHeight: 48) }
            else { DataStateView(state: .empty, title: "原文链接未提供", detail: "不编造链接，请查交易所或公司披露。") }
        }
    }
}

struct StockHealthPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: StockPageContext
    @State private var lines: [KLine] = []
    @State private var pe: Double?
    @State private var pb: Double?
    @State private var roe: Double?
    @State private var fetchedAt: Date?
    @State private var note = ""
    var body: some View {
        AppPage(title: "个股体检") {
            Text(context.stock.name).font(.title2.weight(.semibold))
            SpaceCard {
                let closes = lines.map(\.close)
                IconRow(icon: "tag", title: "估值", sub: "PE \(pe.map { String(format: "%.2f", $0) } ?? "资料不足") · PB \(pb.map { String(format: "%.2f", $0) } ?? "资料不足")", chevron: false)
                IconRow(icon: "building.2", title: "盈利资料", sub: roe.map { "ROE \(String(format: "%.2f%%", $0))；报告期未提供" } ?? "ROE资料不足，不填中性分", chevron: false)
                IconRow(icon: "doc.text", title: "财务", sub: "未接完整财务健康资料，不用趋势或盈利替代偿债能力", chevron: false)
                IconRow(icon: "chart.bar", title: "交易活跃度", sub: "当前日K模型未保留成交量序列，资料不足，不填行业排名", chevron: false)
                IconRow(icon: "waveform.path", title: "波动风险", sub: HealthFacts.volatilityPct(closes).map { "历史日收益年化波动\(String(format: "%.1f%%", $0))（252日假设，非预测）" } ?? "历史资料不足，不推断未来回撤或行业排名", chevron: false)
            }
            PageEvidenceLine(sourceTime: lines.last?.date ?? "未知", fetchedAt: fetchedAt)
            Text("估值和ROE的源日期未提供，不把日K日期当财报日期；无综合荐股分。").font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("查看计算依据") { Text("PE/PB/ROE直接来自已有专题接口；波动按历史日收益和252日年化假设计算。财务与成交量资料未接入，缺失不补分。") }
            if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
        }.task { await load() }
    }
    @MainActor private func load() async {
        guard vm.allowsNetwork else { return }
        do {
            lines = try await QuoteService.klines(for: context.stock, limit: 250); fetchedAt = Date()
            vm.researchHistories[context.stock.id] = ResearchHistoryEvidence(stockID: context.stock.id, lines: lines, source: "东财专题前复权收盘（日线，单历史源）", fetchedAt: fetchedAt)
        }
        catch { note = "历史数据请求失败，已有结果保留原时刻。" }
        let value = await QuoteService.valuation(for: context.stock); pe = value.pe; pb = value.pb; roe = value.roe
    }
}

struct SimilarHistoryPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: StockPageContext
    @State private var result: TrendAssessment?
    @State private var note = ""
    var body: some View {
        AppPage(title: "历史相似走势") {
            Label("实验 · 之后5个交易日", systemImage: "flask")
            Text(context.stock.name).font(.title2.weight(.semibold))
            if let result {
                SpaceCard { Text(result.headlineText).font(.headline); Text(result.basis); Text("数据截至 \(result.asOf)"); Text(result.invalidation) }
                Text(result.summaryText).font(.subheadline)
            } else { DataStateView(state: .empty, title: "历史样本资料不足", detail: "至少需要可用历史与完整后续观察窗口；样本不足20不给占比。") }
            Text("仅用各历史时点以前数据定义相似条件，不画未来延长线；历史占比不是预测。").font(.caption).foregroundStyle(.secondary)
            if !note.isEmpty { Text(note) }
        }.task {
            guard vm.allowsNetwork else { return }
            do {
                let lines = try await QuoteService.klines(for: context.stock, limit: 750)
                result = TrendProbability.assess(closes: lines.map(\.close), asOf: lines.last?.date ?? "", blockedReason: TrendProbability.blockReason(quote: vm.quotes[context.stock.id]))
                if let result {
                    vm.researchTrendResults[context.stock.id] = ResearchTrendEvidence(stockID: context.stock.id, result: result, observations: lines.count,
                        source: "东财专题前复权收盘（日线，单历史源）", fetchedAt: Date())
                }
            }
            catch { note = "历史请求失败，不生成占比。" }
        }
    }
}

struct BoardLotPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: StockPageContext
    @State private var shares = ""
    @State private var message = ""
    @State private var revokeConfirmation = false
    @FocusState private var editingLot: Bool
    var body: some View {
        AppPage(title: "港股每手确认") {
            Text(context.stock.name).font(.title2.weight(.semibold))
            if context.stock.market == .a { Text("A股交易规则固定单位，当前无港股每手确认操作。") }
            else {
                SpaceCard {
                    let lot = vm.ledger?.state.lots[context.stock.id]
                    Label(vm.confirmedLotSize(for: context.stock).map { "已确认每手\($0)股" } ?? "每手尚未确认，相关模拟暂停", systemImage: "exclamationmark.circle").font(.headline)
                    Text(lot?.source == .officialVerified ? "官方核实来源" : lot?.source == .userConfirmed ? "用户确认，不等于官方核实" : "来源尚未核实")
                    Text("确认时间：\(DataFreshness.timeText(lot?.confirmedAt ?? lot?.verifiedAt))").font(.caption)
                    TextField("每手股数（股）", text: $shares).keyboardType(.numberPad).focused($editingLot).textFieldStyle(.roundedBorder).frame(minHeight: 48)
                    Button("确认每手股数") {
                        guard let value = Int(shares), value > 0 else { message = "请填写有效股数；空值不等于撤销"; return }
                        message = vm.confirmLotSize(stock: context.stock, shares: value)
                    }.buttonStyle(PrimaryPageButtonStyle()).disabled(Int(shares).map { $0 > 0 } != true)
                    if vm.confirmedLotSize(for: context.stock) != nil { Button("撤销已有确认", role: .destructive) { revokeConfirmation = true }.frame(minHeight: 48) }
                }
                Text("不默认100股；\(HKLotAutoVerify.notConnectedNote)").font(.caption).foregroundStyle(.secondary)
            }
            Text(message)
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成输入") { editingLot = false } } }
        .alert("撤销用户每手确认？", isPresented: $revokeConfirmation) {
            Button("取消", role: .cancel) {}
            Button("确认撤销", role: .destructive) { message = vm.confirmLotSize(stock: context.stock, shares: nil) }
        } message: { Text("不改原持仓和现金；所有依赖已确认每手的成交与回测重新阻断，不默认100股。") }
    }
}

struct StockPositionRiskPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: StockPageContext
    var body: some View {
        AppPage(title: "个股仓位风险") {
            Text(context.stock.name).font(.title2.weight(.semibold))
            let accounts = vm.accounts.filter { $0.positions.contains { $0.id == context.stock.id } }
            if accounts.isEmpty { DataStateView(state: .empty, title: "未在模拟账户持有", detail: "不以独立持仓或手填总资金冒充账户占比。") }
            ForEach(accounts) { account in
                SpaceCard {
                    Text(account.name).font(.headline)
                    let statistic = AccountStatistics.calculate(cash: account.cash,
                        currency: vm.accountSafety[account.id]?.currency ?? "",
                        positions: account.positions.map { position in
                            StatisticHolding(code: position.code, shares: position.shares, currency: position.market.currencyCode,
                                currentPrice: QuoteValidation.currentPrice(vm.quotes[position.id]))
                        })
                    let total = vm.accountSafety[account.id]?.migration == .confirmed ? (statistic?.equity ?? .nan) : .nan
                    if total.isFinite, total > 0, let q = vm.quotes[context.stock.id], let price = QuoteValidation.currentPrice(q), let position = account.positions.first(where: { $0.id == context.stock.id }) {
                        let value = price * Double(position.shares)
                        Label("结论：占含现金总资产 \(String(format: "%.1f%%", value / total * 100))", systemImage: "exclamationmark.circle").font(.title2.weight(.semibold))
                            .padding().frame(maxWidth: .infinity, alignment: .leading).background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        Text("仓位结构 · 同一币种账户").font(.headline)
                        AllocationRing(fraction: value / total, label: "本标的 \(String(format: "%.1f%%", value / total * 100))\n现金 \(String(format: "%.1f%%", account.cash / total * 100))\n其他持仓 \(String(format: "%.1f%%", max(0, total - account.cash - value) / total * 100))")
                        ForEach([5, 10], id: \.self) { drop in
                            LabeledContent("假设本股下跌\(drop)%", value: "账户约-\(String(format: "%.1f%%", value * Double(drop) / total))")
                        }
                        Text("只改变本股价格，现金及其他持仓不变；情景测算，不是预测。") .font(.caption).foregroundStyle(.secondary)
                        Label("单股占比越高，账户对该股价格变化越敏感；不据此预测未来风险概率。", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
                    } else { Text("账户币种待核对或估值覆盖不足，暂不计算精确占比。") }
                    NavigationLink("查看对应模拟账户") { AccountDetailPage(context: AccountPageContext(accountID: account.id)) }.buttonStyle(PrimaryPageButtonStyle())
                }
            }
        }
    }
}

struct RollingResearchPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: StockPageContext
    @State private var result: RollingOOSResult?
    var body: some View {
        AppPage(title: "滚动样本外验证") {
            Text(context.stock.name).font(.title2.weight(.semibold))
            Text("当前真实支持双均线：训练120日选参，随后60日只验证；窗口向前滚动，验证数据不回流选参。")
            if let result {
                Text(result.note)
                ForEach(Array(result.windows.enumerated()), id: \.offset) { _, window in SpaceCard { Text("训练 \(window.trainRange) · \(window.chosenParams)"); Text("验证 \(window.testRange) · \(pctText(window.testReturnPct))") } }
            } else { DataStateView(state: .empty, title: "尚无完整验证窗口", detail: "历史不足或请求失败时不拿全样本回测顶替样本外。") }
        }.task {
            guard vm.allowsNetwork, let lines = try? await QuoteService.klines(for: context.stock, limit: 750) else { return }
            result = RollingOutOfSample.dualMAWalkForward(closes: lines.map(\.close), dates: lines.map(\.date), feeRate: context.stock.market == .hk ? Backtester.feeRateHK : 0.0015)
        }
    }
}

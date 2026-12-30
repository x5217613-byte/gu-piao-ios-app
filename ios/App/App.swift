import SwiftUI
import Charts

@main
struct GuPiaoApp: App {
    @StateObject private var vm = AppViewModel()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(vm) }
    }
}

/// 换颜色主题：选择存本地，下次打开还是这个颜色
enum AppTheme: String, CaseIterable, Identifiable {
    case navy = "深蓝金"
    case light = "清爽白"
    case emerald = "翡翠绿"
    case obsidian = "曜石黑"
    case purple = "紫夜"
    case crimson = "中国红"
    var id: String { rawValue }
    var accent: Color {
        switch self {
        case .navy: return Color(red: 1.0, green: 0.62, blue: 0.10)
        case .light: return Color(red: 0.05, green: 0.45, blue: 0.95)
        case .emerald: return Color(red: 0.10, green: 0.85, blue: 0.60)
        case .obsidian: return Color(red: 0.95, green: 0.75, blue: 0.30)
        case .purple: return Color(red: 0.72, green: 0.50, blue: 1.00)
        case .crimson: return Color(red: 0.98, green: 0.35, blue: 0.28)
        }
    }
    var backgroundTop: Color {
        switch self {
        case .navy: return Color(red: 0.04, green: 0.11, blue: 0.22)
        case .light: return Color(red: 0.94, green: 0.97, blue: 1.00)
        case .emerald: return Color(red: 0.02, green: 0.16, blue: 0.13)
        case .obsidian: return Color(red: 0.09, green: 0.09, blue: 0.10)
        case .purple: return Color(red: 0.16, green: 0.08, blue: 0.30)
        case .crimson: return Color(red: 0.23, green: 0.04, blue: 0.05)
        }
    }
    var backgroundBottom: Color {
        switch self {
        case .navy: return Color(red: 0.02, green: 0.05, blue: 0.12)
        case .light: return Color(red: 0.87, green: 0.92, blue: 0.99)
        case .emerald: return Color(red: 0.01, green: 0.07, blue: 0.06)
        case .obsidian: return Color(red: 0.00, green: 0.00, blue: 0.00)
        case .purple: return Color(red: 0.07, green: 0.03, blue: 0.16)
        case .crimson: return Color(red: 0.10, green: 0.02, blue: 0.03)
        }
    }
    var scheme: ColorScheme { self == .light ? .light : .dark }
    static func current(_ raw: String) -> AppTheme { AppTheme(rawValue: raw) ?? .navy }
}

struct ThemeBackground: ViewModifier {
    @AppStorage("appTheme") private var raw = AppTheme.navy.rawValue
    func body(content: Content) -> some View {
        let theme = AppTheme.current(raw)
        return content
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(colors: [theme.backgroundTop, theme.backgroundBottom],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea())
    }
}

extension View {
    func themeBackground() -> some View { modifier(ThemeBackground()) }
}

struct ThemePickerView: View {
    @AppStorage("appTheme") private var raw = AppTheme.navy.rawValue
    var body: some View {
        List {
            Section("选一个颜色，马上生效") {
                ForEach(AppTheme.allCases) { theme in
                    Button {
                        raw = theme.rawValue
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(LinearGradient(colors: [theme.backgroundTop, theme.accent],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 34, height: 34)
                                .overlay(Circle().strokeBorder(Color.secondary.opacity(0.35)))
                            Text(theme.rawValue).foregroundStyle(.primary)
                            Spacer()
                            if raw == theme.rawValue {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }
                }
            }
            Section {
                Text("涨跌还是红涨绿跌，不跟主题变。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .themeBackground()
        .themeBackground()
        .navigationTitle("换颜色")
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var watchlist: [StockRef] = Store.load("watchlist", [
        StockRef.infer(code: "510300"), StockRef.infer(code: "600519"), StockRef.infer(code: "000001")])
    @Published var accounts: [PaperAccount] = Store.load("accounts", [
        PaperAccount(name: "我的模拟账户", cash: 100_000, principal: 100_000)])
    @Published var quotes: [String: Quote] = [:]
    @Published var indices: [Quote] = []
    @Published var news: [NewsItem] = []
    @Published var updatedAt: Date? = nil
    @Published var errorText: String? = nil
    @Published var marketNote: String = ""
    @Published var signals: [SignalItem] = []
    @Published var reminders: [ReminderItem] = Store.load("reminders", [])
    @Published var boardsTop: [BoardItem] = []
    @Published var boardsBottom: [BoardItem] = []
    @Published var billboard: [BillItem] = []
    @Published var mood = MarketMood()
    @Published var calendar: [CalendarItem] = []

    func save() {
        Store.save("watchlist", watchlist)
        Store.save("accounts", accounts)
    }

    func refresh() async {
        do {
            let qs = try await QuoteService.quotes(for: watchlist)
            for q in qs { quotes[q.code] = q }
            // 同步自选名称
            watchlist = watchlist.map { s in
                var s = s
                if let q = quotes[s.code], !q.name.isEmpty { s.name = q.name }
                return s
            }
            updatedAt = Date(); errorText = nil
        } catch {
            errorText = "行情刷新失败，显示上次数据"
        }
        if let idx = try? await QuoteService.indices() { indices = idx }
        news = await QuoteService.fastNews()
        await updateMarketNote()
        await updateSignals()
        let b = await QuoteService.boards()
        if !b.top.isEmpty { boardsTop = b.top; boardsBottom = b.bottom }
        let bb = await QuoteService.billboard()
        if !bb.isEmpty { billboard = bb }
        mood = await QuoteService.mood()
        calendar = (QuoteService.macroCalendar() + (await QuoteService.liftCalendar()))
            .sorted { $0.date < $1.date }
        save()
    }

    private func updateMarketNote() async {
        guard let lines = try? await QuoteService.klines(for: .infer(code: "510300"), limit: 80),
              lines.count >= 60 else { return }
        let ma60 = lines.suffix(60).map(\.close).reduce(0, +) / 60
        let last = lines.last!.close
        marketNote = last >= ma60
            ? "大盘偏强：510300 在60日均线之上"
            : "大盘偏弱：510300 在60日均线之下"
    }

    private func updateSignals() async {
        var out: [SignalItem] = []
        for stock in watchlist {
            if let lines = try? await QuoteService.klines(for: stock, limit: 80), lines.count >= 21 {
                let sig = Backtester.todaySignal(closes: lines.map(\.close))
                out.append(SignalItem(stock: stock, action: sig.action, reason: sig.reason))
                if let q = quotes[stock.code], abs(q.changePct) >= 5 {
                    addReminder("\(stock.name) 今天\(q.changePct >= 0 ? "涨" : "跌")了\(String(format: "%.1f", abs(q.changePct)))%，留意一下")
                }
            }
        }
        if !out.isEmpty { signals = out }
    }

    func addReminder(_ text: String) {
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"
        let today = fmt.string(from: Date())
        guard !reminders.contains(where: { $0.text == text && $0.date == today }) else { return }
        reminders.insert(ReminderItem(text: text, date: today), at: 0)
        reminders = Array(reminders.prefix(50))
        Store.save("reminders", reminders)
    }

    func accountValue(_ a: PaperAccount) -> Double {
        a.cash + a.positions.reduce(0) { $0 + Double($1.shares) * (quotes[$1.code]?.price ?? $1.cost) }
    }

    /// 模拟买卖：100股一手，费用近似0.15%
    func trade(accountId: UUID, stock: StockRef, lots: Int, buy: Bool) -> String {
        guard let price = quotes[stock.code]?.price, price > 0 else { return "先刷新行情" }
        guard let i = accounts.firstIndex(where: { $0.id == accountId }) else { return "账户不存在" }
        let shares = lots * 100
        let amount = Double(shares) * price
        let fee = max(5, amount * 0.0015)
        if buy {
            guard accounts[i].cash >= amount + fee else { return "现金不够" }
            accounts[i].cash -= amount + fee
            if let j = accounts[i].positions.firstIndex(where: { $0.code == stock.code }) {
                let p = accounts[i].positions[j]
                let total = p.shares + shares
                accounts[i].positions[j].cost = (p.cost * Double(p.shares) + amount) / Double(total)
                accounts[i].positions[j].shares = total
            } else {
                accounts[i].positions.append(Position(code: stock.code, name: stock.name, shares: shares, cost: price))
            }
        } else {
            guard let j = accounts[i].positions.firstIndex(where: { $0.code == stock.code }),
                  accounts[i].positions[j].shares >= shares else { return "持仓不够" }
            accounts[i].cash += amount - fee
            accounts[i].positions[j].shares -= shares
            if accounts[i].positions[j].shares == 0 { accounts[i].positions.remove(at: j) }
        }
        save()
        return buy ? "已买入 \(shares) 股" : "已卖出 \(shares) 股"
    }
}

struct ContentView: View {
    @AppStorage("appTheme") private var raw = AppTheme.navy.rawValue
    var body: some View {
        let theme = AppTheme.current(raw)
        TabView {
            HomeView().tabItem { Label("首页", systemImage: "house") }
            WatchlistView().tabItem { Label("自选", systemImage: "star") }
            BacktestView().tabItem { Label("回测", systemImage: "chart.line.uptrend.xyaxis") }
            PaperView().tabItem { Label("模拟", systemImage: "person.crop.circle") }
            NewsView().tabItem { Label("消息面", systemImage: "newspaper") }
        }
        .tint(theme.accent)
        .preferredColorScheme(theme.scheme)
    }
}

func pctText(_ v: Double) -> String { String(format: "%+.2f%%", v) }
func moneyText(_ v: Double) -> String { String(format: "%.0f元", v) }

struct Disclaimer: View {
    var body: some View {
        Text("免费延迟行情 · 仅供研究学习，不构成投资建议 · 不连真实账户")
            .font(.caption2).foregroundStyle(.secondary)
    }
}

struct HomeView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var showTheme = false
    var body: some View {
        NavigationStack {
            List {
                Section("今日要点") {
                    Text(vm.marketNote.isEmpty ? "点刷新看大盘强弱" : vm.marketNote).font(.headline)
                    let total = vm.accounts.reduce(0) { $0 + vm.accountValue($1) }
                    let principal = vm.accounts.reduce(0) { $0 + $1.principal }
                    Text("模拟合计 \(moneyText(total))，\(total >= principal ? "赚" : "亏") \(moneyText(abs(total - principal)))")
                    if let t = vm.updatedAt {
                        Text("行情更新于 \(t.formatted(date: .omitted, time: .standard))，盘中每分钟自动刷新")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let e = vm.errorText { Text(e).font(.caption).foregroundStyle(.orange) }
                }
                let actionable = vm.signals.filter { $0.action != "不动" }
                Section("今天信号") {
                    if vm.signals.isEmpty { Text("下拉刷新看信号").foregroundStyle(.secondary) }
                    else if actionable.isEmpty { Text("今天没有要买要卖的，都先不动") }
                    ForEach(actionable) { sig in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(sig.action)：\(sig.stock.name)").font(.headline)
                                .foregroundStyle(sig.action == "要买" ? .red : .green)
                            Text(sig.reason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                let unread = vm.reminders.filter { !$0.read }
                if !unread.isEmpty {
                    Section("提醒（\(unread.count)条未读）") {
                        ForEach(unread.prefix(5)) { r in Text(r.text) }
                        Button("全部标为已读") {
                            for i in vm.reminders.indices { vm.reminders[i].read = true }
                            Store.save("reminders", vm.reminders)
                        }
                    }
                }
                Section("自选") {
                    ForEach(vm.watchlist) { s in QuoteRow(stock: s) }
                }
                Section { Disclaimer() }
            }
            .themeBackground()
            .navigationTitle("股票量化")
            .toolbar {
                Button { showTheme = true } label: {
                    Image(systemName: "paintpalette")
                }
                .accessibilityLabel("换颜色")
            }
            .sheet(isPresented: $showTheme) {
                NavigationStack { ThemePickerView() }
            }
            .refreshable { await vm.refresh() }
            .task {
                await vm.refresh()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    await vm.refresh()
                }
            }
        }
    }
}

struct QuoteRow: View {
    @EnvironmentObject var vm: AppViewModel
    let stock: StockRef
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(stock.name)
                Text(stock.code).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let q = vm.quotes[stock.code] {
                VStack(alignment: .trailing) {
                    Text(String(format: "%.3f", q.price))
                    Text(pctText(q.changePct))
                        .foregroundStyle(q.changePct >= 0 ? .red : .green)
                        .font(.caption)
                }
            } else { Text("—").foregroundStyle(.secondary) }
        }
    }
}

struct WatchlistView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var newCode = ""
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("输入6位代码，如 510300", text: $newCode).keyboardType(.numberPad)
                        Button("添加") {
                            let c = newCode.trimmingCharacters(in: .whitespaces)
                            guard c.count == 6, c.allSatisfy(\.isNumber),
                                  !vm.watchlist.contains(where: { $0.code == c }) else { return }
                            vm.watchlist.append(.infer(code: c)); vm.save(); newCode = ""
                            Task { await vm.refresh() }
                        }
                    }
                }
                Section("我的自选（左滑删除）") {
                    ForEach(vm.watchlist) { s in
                        NavigationLink { StockDetailView(stock: s) } label: { QuoteRow(stock: s) }
                    }
                        .onDelete { vm.watchlist.remove(atOffsets: $0); vm.save() }
                }
                Section { Disclaimer() }
            }
            .themeBackground()
            .navigationTitle("自选")
            .refreshable { await vm.refresh() }
        }
    }
}

struct BacktestView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appTheme") private var raw = AppTheme.navy.rawValue
    @State private var stock: StockRef = .infer(code: "510300")
    @State private var strategy: Strategy = .dualMA
    @State private var result: BacktestResult? = nil
    @State private var busy = false
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("1 选股票") {
                    Picker("股票", selection: $stock) {
                        ForEach(vm.watchlist) { s in Text("\(s.name) \(s.code)").tag(s) }
                    }
                }
                Section("2 选打法") {
                    Picker("策略", selection: $strategy) {
                        ForEach(Strategy.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Text(strategy.plain).font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button(busy ? "计算中…" : "开始回测") { Task { await run() } }
                        .disabled(busy)
                    if !note.isEmpty { Text(note).font(.caption).foregroundStyle(.orange) }
                }
                if let r = result {
                    Section("3 看结果（近3年，前复权）") {
                        Text(r.holding ? "最新信号：持有" : "最新信号：空仓等待").font(.headline)
                        LabeledContent("累计收益", value: pctText(r.totalReturnPct))
                        LabeledContent("年化收益", value: pctText(r.annualPct))
                        LabeledContent("最大回撤", value: pctText(r.maxDrawdownPct))
                        LabeledContent("交易次数", value: "\(r.trades) 次")
                        LabeledContent("胜率", value: String(format: "%.0f%%", r.winRatePct))
                        LabeledContent("夏普比率", value: String(format: "%.2f", r.sharpe))
                        Text("策略诊断：\(r.diagnosis)").font(.caption)
                        Text("蒙特卡洛（打乱重抽500次，一年后）：中位 \(pctText(r.mcMedianPct))，差的情况 \(pctText(r.mcWorstPct))，好的情况 \(pctText(r.mcBestPct))。只看分布，不预测。")
                            .font(.caption).foregroundStyle(.secondary)
                        Chart(Array(r.equity.enumerated()), id: \.offset) { i, v in
                            LineMark(x: .value("天", i), y: .value("净值", v))
                                .foregroundStyle(AppTheme.current(raw).accent)
                        }.frame(height: 160)
                    }
                }
                Section { Disclaimer() }
            }
            .themeBackground()
            .navigationTitle("回测")
        }
    }
    private func run() async {
        busy = true; note = ""
        defer { busy = false }
        do {
            let lines = try await QuoteService.klines(for: stock)
            result = Backtester.run(closes: lines.map(\.close), strategy: strategy)
            if result == nil { note = "数据太少，换一只试试" }
        } catch { note = "行情拉取失败，检查网络再试" }
    }
}

struct PaperView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var tradeStock: StockRef? = nil
    var body: some View {
        NavigationStack {
            List {
                ForEach(vm.accounts) { a in
                    Section {
                        let value = vm.accountValue(a)
                        let pnl = value - a.principal
                        Text("总资产 \(moneyText(value)) · \(pnl >= 0 ? "赚" : "亏") \(moneyText(abs(pnl)))（\(pctText(a.principal > 0 ? pnl / a.principal * 100 : 0))）")
                            .font(.headline)
                        Text("现金 \(moneyText(a.cash))").font(.caption).foregroundStyle(.secondary)
                        ForEach(a.positions) { p in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(p.name)
                                    Text("\(p.shares)股 · 成本 \(String(format: "%.3f", p.cost))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let q = vm.quotes[p.code] {
                                    Text(pctText((q.price / p.cost - 1) * 100))
                                        .foregroundStyle(q.price >= p.cost ? .red : .green)
                                }
                            }
                        }
                        if a.positions.isEmpty { Text("空仓").foregroundStyle(.secondary) }
                        Button("买卖（纸上交易）") { tradeStock = vm.watchlist.first }
                    } header: { Text(a.name) }
                }
                Section {
                    Button("＋ 新建模拟账户（10万）") {
                        vm.accounts.append(PaperAccount(
                            name: "模拟账户\(vm.accounts.count + 1)", cash: 100_000, principal: 100_000))
                        vm.save()
                    }
                    Disclaimer()
                }
            }
            .themeBackground()
            .navigationTitle("模拟账户")
            .refreshable { await vm.refresh() }
            .sheet(item: $tradeStock) { _ in TradeSheet() }
        }
    }
}

struct TradeSheet: View {
    @EnvironmentObject var vm: AppViewModel
    @Environment(\.dismiss) var dismiss
    @State private var accountId: UUID? = nil
    @State private var stock: StockRef = .infer(code: "510300")
    @State private var lots = 1
    @State private var msg = ""
    var body: some View {
        NavigationStack {
            Form {
                Picker("账户", selection: Binding(
                    get: { accountId ?? vm.accounts.first?.id },
                    set: { accountId = $0 })) {
                    ForEach(vm.accounts) { a in Text(a.name).tag(Optional(a.id)) }
                }
                Picker("股票", selection: $stock) {
                    ForEach(vm.watchlist) { s in Text("\(s.name) \(s.code)").tag(s) }
                }
                Stepper("手数：\(lots) 手（\(lots * 100)股）", value: $lots, in: 1...100)
                if let q = vm.quotes[stock.code] {
                    Text("现价 \(String(format: "%.3f", q.price))，约 \(moneyText(q.price * Double(lots * 100)))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("买入") { doTrade(buy: true) }.buttonStyle(.borderedProminent)
                    Spacer()
                    Button("卖出") { doTrade(buy: false) }.buttonStyle(.bordered)
                }
                if !msg.isEmpty { Text(msg) }
            }
            .themeBackground()
            .navigationTitle("模拟买卖")
            .toolbar { Button("关闭") { dismiss() } }
        }
    }
    private func doTrade(buy: Bool) {
        guard let id = accountId ?? vm.accounts.first?.id else { return }
        msg = vm.trade(accountId: id, stock: stock, lots: lots, buy: buy)
    }
}

struct NewsView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        NavigationStack {
            List {
                Section("更多") {
                    NavigationLink("换颜色主题") { ThemePickerView() }
                    NavigationLink("资金面与情绪") { MoodView() }
                    NavigationLink("板块轮动") { BoardsView() }
                    NavigationLink("龙虎榜") { BillboardView() }
                    NavigationLink("重要日历") { CalendarView() }
                    NavigationLink("提醒中心") { RemindersView() }
                }
                Section("国际市场（只翻译，不预测）") {
                    if vm.indices.isEmpty { Text("下拉刷新").foregroundStyle(.secondary) }
                    ForEach(vm.indices) { q in
                        HStack {
                            Text(q.name); Spacer()
                            Text(String(format: "%.2f", q.price))
                            Text(pctText(q.changePct))
                                .foregroundStyle(q.changePct >= 0 ? .red : .green)
                                .frame(width: 80, alignment: .trailing)
                        }
                    }
                }
                Section("财经快讯") {
                    if vm.news.isEmpty { Text("暂无快讯或拉取失败，下拉重试").foregroundStyle(.secondary) }
                    ForEach(vm.news) { n in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(n.title)
                            if !n.time.isEmpty {
                                Text(n.time).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section { Disclaimer() }
            }
            .themeBackground()
            .navigationTitle("消息面")
            .refreshable { await vm.refresh() }
        }
    }
}

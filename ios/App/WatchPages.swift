import SwiftUI

enum WatchlistConfirmation {
    static func additions(_ candidates: [ImportCandidate], existing: Set<String>) throws -> [StockRef] {
        let selected = candidates.filter { $0.selected && !existing.contains($0.id) }
        guard selected.allSatisfy({ StockCodeParser.isValid(code: $0.code, market: $0.market) && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }),
              Set(selected.map(\.id)).count == selected.count else { throw StateError.invalid }
        return selected.map { StockRef(code: $0.code, name: $0.name, market: $0.market) }
    }
}

struct WatchlistLandingPage: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var market: StockMarket = .a
    @State private var sortByName = false
    @State private var showImport = false
    private var stocks: [StockRef] {
        let filtered = vm.watchlist.filter { $0.market == market }
        return sortByName ? filtered.sorted { $0.name < $1.name } : filtered
    }
    var body: some View {
        NavigationStack {
            AppPage(title: "自选") {
                Picker("市场", selection: $market) { Text("A股").tag(StockMarket.a); Text("港股").tag(StockMarket.hk) }.pickerStyle(.segmented)
                NavigationLink { SearchWatchPage(initialMarket: market) } label: {
                    SpaceCard { IconRow(icon: "magnifyingglass", title: "搜索名称或代码", sub: "核对市场后手动加入") }
                }.buttonStyle(.plain)
                HStack {
                    NavigationLink("添加自选") { SearchWatchPage(initialMarket: market) }.buttonStyle(PrimaryPageButtonStyle())
                    Button("截图导入") { showImport = true }.buttonStyle(.bordered)
                }.frame(minHeight: 48)
                Toggle("按名称排序", isOn: $sortByName).frame(minHeight: 44)
                if stocks.isEmpty { DataStateView(state: .empty, title: "还没有\(market.displayName)自选", detail: "使用搜索或本地识别，核对后添加；不填入示例股。") }
                ForEach(stocks) { stock in
                    SpaceCard {
                        NavigationLink { StockDetailView(stock: stock) } label: { QuoteRow(stock: stock) }.buttonStyle(.plain)
                        NavigationLink { PriceAlertCreationPage(stock: stock) } label: { Label("价格提醒", systemImage: "bell") }.frame(minHeight: 44)
                    }
                }
                Button("刷新行情") { Task { await vm.refresh() } }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
                if let error = vm.errorText { DataStateView(state: .failed, title: "本次刷新失败", detail: error) }
            }.sheet(isPresented: $showImport) { WatchlistImportView().environmentObject(vm) }
        }
    }
}

struct SearchWatchPage: View {
    @EnvironmentObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var market: StockMarket
    @State private var query = ""
    @State private var results: [StockRef] = []
    @State private var source = ""
    @State private var note = ""
    @State private var busy = false
    init(initialMarket: StockMarket = .a) { _market = State(initialValue: initialMarket) }
    var body: some View {
        AppPage(title: "搜索加自选") {
            TextField("名称或代码", text: $query).textFieldStyle(.roundedBorder).autocorrectionDisabled().onSubmit { Task { await search() } }
            Picker("市场", selection: $market) { Text("A股").tag(StockMarket.a); Text("港股").tag(StockMarket.hk) }.pickerStyle(.segmented)
            Button(busy ? "搜索中…" : "搜索") { Task { await search() } }.buttonStyle(PrimaryPageButtonStyle()).disabled(busy || query.trimmingCharacters(in: .whitespaces).isEmpty).frame(minHeight: 48)
            Label("先核对市场和代码", systemImage: "exclamationmark.circle")
            ForEach(results.filter { $0.market == market }) { stock in
                SpaceCard {
                    Text(stock.name).font(.headline)
                    Text("\(stock.displayCode) · \(stock.market.badge)")
                    Text(source).font(.caption).foregroundStyle(.secondary)
                    let already = vm.watchlist.contains { $0.id == stock.id }
                    Button(already ? "已添加" : "加入") {
                        if vm.commitLedger(change: { state in
                            guard !state.watchlist.contains(where: { $0.id == stock.id }) else { return }
                            state.watchlist.append(stock)
                        }) { note = "已加入自选" } else { note = vm.ledgerError ?? "未添加" }
                    }.disabled(already || vm.ledger == nil).buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
                }
            }
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            Text("代码可本地解析；名称搜索仅使用既有专题服务，结果需手动核对，不自动加入。").font(.caption).foregroundStyle(.secondary)
            Button("完成") { dismiss() }.buttonStyle(.bordered).frame(minHeight: 48)
        }
    }
    @MainActor private func search() async {
        busy = true; results = []; note = ""; defer { busy = false }
        let text = query.trimmingCharacters(in: .whitespaces)
        let found: StockRef?
        if let parsed = StockCodeParser.ref(from: text) { found = parsed; source = "本地代码解析，名称尚需核对" }
        else if let local = StockCodeParser.knownHKByName(text) { found = local; source = "本地已知名称映射" }
        else if vm.allowsNetwork { found = await QuoteService.searchStock(text); source = "已有专题搜索服务（延迟）" }
        else { found = nil; source = "未连接网络" }
        if let found {
            results = [found]
            if found.market != market { note = "结果属于\(found.market.displayName)，请先切换并核对市场。" }
        } else { note = "没有可核对结果，可尝试明确市场的代码。" }
    }
}

struct PriceAlertCreationPage: View {
    let stock: StockRef
    var body: some View {
        AppPage(title: "创建价格提醒") {
            Text("\(stock.name) · \(stock.displayCode)").font(.title3.weight(.semibold))
            PriceAlertsCard(stock: stock)
            Text("仅提供现有高于/低于阈值能力；涨跌幅与新增重复策略尚未支持。仅前台检查，不保证后台到达。").font(.caption).foregroundStyle(.secondary)
        }
    }
}

import SwiftUI

enum WatchlistConfirmation {
    static func additions(_ candidates: [ImportCandidate], existing: Set<String>) throws -> [StockRef] {
        let selected = candidates.filter { $0.selected && !existing.contains($0.id) }
        guard selected.allSatisfy({ $0.reviewed && StockCodeParser.isValid(code: $0.code, market: $0.market) && !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }),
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
                BlueChoice(options: [("A股", StockMarket.a), ("港股", StockMarket.hk)], selection: $market)
                if !stocks.isEmpty {
                NavigationLink { SearchWatchPage(initialMarket: market) } label: {
                    SpaceCard {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            Text("搜索名称或代码").foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }.frame(minHeight: 24)
                    }
                }.buttonStyle(.plain)
                HStack {
                    NavigationLink("添加自选") { SearchWatchPage(initialMarket: market) }.buttonStyle(PrimaryPageButtonStyle())
                    Button { showImport = true } label: {
                        Label("截图导入", systemImage: "viewfinder").frame(maxWidth: .infinity, minHeight: 38)
                    }.buttonStyle(.bordered)
                }.frame(minHeight: 48)
                HStack {
                    Text("自选列表").font(.headline)
                    Spacer()
                    Menu {
                        Button("添加顺序") { sortByName = false }
                        Button("按名称排序") { sortByName = true }
                    } label: { Label(sortByName ? "名称排序" : "添加顺序", systemImage: "arrow.up.arrow.down").font(.subheadline) }
                    .frame(minHeight: 44)
                }
                }
                if stocks.isEmpty {
                    VStack(spacing: 24) {
                        ZStack {
                            Ellipse().fill(.blue.opacity(0.06)).frame(width: 200, height: 110)
                            Image(systemName: "star").font(.system(size: 90, weight: .light)).foregroundStyle(.secondary)
                            Image(systemName: "sparkle").font(.title).offset(x: 65, y: -55).foregroundStyle(.secondary)
                        }.accessibilityHidden(true)
                        Text("还没有\(market.displayName)自选股票").font(.title2.weight(.semibold)).multilineTextAlignment(.center)
                        Text("添加后可查看行情与公告；先核对市场和代码，不填入示例股。").foregroundStyle(.secondary).multilineTextAlignment(.center)
                        NavigationLink("添加第一只自选") { SearchWatchPage(initialMarket: market) }.buttonStyle(PrimaryPageButtonStyle())
                        Button { showImport = true } label: {
                            Label("截图导入", systemImage: "viewfinder").frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity).padding(.vertical, 48)
                }
                if !stocks.isEmpty {
                    SpaceCard {
                        VStack(spacing: 0) {
                            ForEach(Array(stocks.enumerated()), id: \.element.id) { index, stock in
                                if index > 0 { Divider() }
                                HStack(spacing: 4) {
                                    NavigationLink { StockDetailView(stock: stock) } label: { QuoteRow(stock: stock) }.buttonStyle(.plain)
                                    NavigationLink { PriceAlertCreationPage(stock: stock) } label: {
                                        Image(systemName: "bell").frame(width: 44, height: 44)
                                    }.accessibilityLabel("为\(stock.name)创建价格提醒")
                                }.padding(.vertical, 6)
                            }
                        }
                    }
                }
                if !stocks.isEmpty {
                    Button("刷新行情") { Task { await vm.refresh() } }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
                    if let error = vm.errorText { DataStateView(state: .failed, title: "本次刷新失败", detail: error) }
                }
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
    init(initialMarket: StockMarket = .a, initialQuery: String = "", initialResults: [StockRef] = [], initialSource: String = "") {
        _market = State(initialValue: initialMarket); _query = State(initialValue: initialQuery)
        _results = State(initialValue: initialResults); _source = State(initialValue: initialSource)
    }
    var body: some View {
        AppPage(title: "搜索加自选") {
            TextField("名称或代码", text: $query).textFieldStyle(.roundedBorder).autocorrectionDisabled().onSubmit { Task { await search() } }
            BlueChoice(options: [("A股", StockMarket.a), ("港股", StockMarket.hk)], selection: $market)
            Button(busy ? "搜索中…" : "搜索") { Task { await search() } }.buttonStyle(PrimaryPageButtonStyle()).disabled(busy || query.trimmingCharacters(in: .whitespaces).isEmpty).frame(minHeight: 48)
            Label("先核对市场和代码", systemImage: "exclamationmark.circle")
            if !results.filter({ $0.market == market }).isEmpty {
                SpaceCard {
                    Text("搜索结果").font(.headline)
                    ForEach(results.filter { $0.market == market }) { stock in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(stock.name).font(.headline)
                                Text("\(stock.displayCode) · \(stock.market.badge)").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            let already = vm.watchlist.contains { $0.id == stock.id }
                            Button(already ? "已添加" : "加入") {
                                if vm.commitLedger(change: { state in
                                    guard !state.watchlist.contains(where: { $0.id == stock.id }) else { return }
                                    state.watchlist.append(stock)
                                }) { note = "已加入自选" } else { note = vm.ledgerError ?? "未添加" }
                            }.disabled(already || vm.ledger == nil).buttonStyle(.borderedProminent).frame(minHeight: 48)
                        }
                        Divider()
                    }
                    Text(source).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            Text("代码可本地解析；名称搜索仅使用既有专题服务，结果需手动核对，不自动加入。").font(.caption).foregroundStyle(.secondary)
            Button("完成") { dismiss() }.buttonStyle(PrimaryPageButtonStyle())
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
    @EnvironmentObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    let stock: StockRef
    private let editing: PriceAlert?
    @State private var condition = "price"
    @State private var direction = "高于"
    @State private var target = ""
    @State private var repeatMode = "once"
    @State private var message = ""
    @FocusState private var targetFocused: Bool
    init(stock: StockRef, condition: String = "price", target: String = "", repeatMode: String = "once", editing: PriceAlert? = nil) {
        self.stock = stock
        self.editing = editing
        _condition = State(initialValue: editing?.condition ?? condition)
        _direction = State(initialValue: editing?.direction ?? "高于")
        _target = State(initialValue: editing.map { String($0.condition == "price" ? $0.targetPrice : ($0.targetChangePct ?? 0)) } ?? target)
        _repeatMode = State(initialValue: editing?.repeatMode ?? repeatMode)
    }
    private var rule: PriceAlert? {
        guard let value = Double(target.trimmingCharacters(in: .whitespaces)), value.isFinite else { return nil }
        let candidate = PriceAlert(code: stock.code, name: stock.name, market: stock.market,
            direction: direction, targetPrice: condition == "price" ? value : 0,
            condition: condition, targetChangePct: condition == "change" ? value : nil, repeatMode: repeatMode)
        return candidate.validRule ? candidate : nil
    }
    var body: some View {
        AppPage(title: editing == nil ? "创建价格提醒" : "编辑价格提醒") {
            Text("\(stock.name) · \(stock.displayCode)").font(.title3.weight(.semibold))
            Text("\(stock.market.badge) · \(stock.market.currencyName)").foregroundStyle(.secondary)
            SpaceCard {
                Text("提醒条件").font(.headline)
                selectionRow([("到价", "price"), ("涨跌幅", "change")], selection: $condition)
                Picker("方向", selection: $direction) { Text("达到／高于").tag("高于"); Text("达到／低于").tag("低于") }.pickerStyle(.segmented)
                TextField(condition == "price" ? "阈值（\(stock.market.currencyName)）" : "当日涨跌幅阈值（%，跌幅填负数）", text: $target)
                    .font(.title2.weight(.semibold)).monospacedDigit()
                    .textFieldStyle(.roundedBorder).keyboardType(condition == "price" ? .decimalPad : .numbersAndPunctuation).frame(minHeight: 48)
                    .focused($targetFocused).accessibilityIdentifier("price-alert-threshold")
                Text("重复设置").font(.headline)
                selectionRow([("一次", "once"), ("重复", "repeat")], selection: $repeatMode)
                Text(repeatMode == "once" ? "首次满足条件后结束；暂停或恢复不会抹去已触发记录。" : "触发后须用有效数据回到阈值另一侧，才重新布防；持续满足不会刷屏。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard {
                Text("最近有效行情").font(.headline)
                if let q = vm.quotes[stock.id], DataFreshness.canTrigger(q) {
                    Text("\(QuoteValidation.priceText(q.price)) \(stock.market.currencyName)")
                    Text("来源时间 \(DataFreshness.timeText(q.quoteTime))").font(.caption).foregroundStyle(.secondary)
                } else { Text("当前没有通过触发校验的行情；规则可以保存，数据恢复前不会触发。").foregroundStyle(.secondary) }
            }
            if let rule { Text("预览：\(condition == "change" ? "当日涨跌幅" : "价格")\(direction) \(rule.thresholdText)，且行情通过新鲜度与双源校验时记录提醒。") }
            Button("保存提醒") {
                targetFocused = false
                guard let rule else { return }
                let saved = editing.map { vm.editPriceAlert($0, replacement: rule) } ?? vm.commitLedger(change: { $0.priceAlerts.append(rule) })
                if saved { dismiss() }
                else { message = vm.ledgerError ?? "保存未完成，请重试" }
            }.buttonStyle(PrimaryPageButtonStyle()).disabled(rule == nil || vm.ledger == nil)
            Button("取消，保留原规则") { targetFocused = false; dismiss() }.frame(minHeight: 44).accessibilityIdentifier("price-alert-cancel")
            if let editing { Text("当前版本 v\(editing.ruleVersion)；保存生成新版本，保留触发审计。已完成的一次提醒不会复活，修改后须以有效行情重新布防。").font(.caption) }
            if !message.isEmpty { Text(message).foregroundStyle(Color.warningGPT) }
            Text(PriceAlertEngine.foregroundNote).font(.caption).foregroundStyle(.secondary)
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成输入") { targetFocused = false } } }
    }
    private func selectionRow(_ options: [(String, String)], selection: Binding<String>) -> some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.1) { option in
                Button { selection.wrappedValue = option.1 } label: {
                    Text(option.0).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selection.wrappedValue == option.1 ? Color.white : Color.primary)
                        .background(selection.wrappedValue == option.1 ? Color.blue : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityAddTraits(selection.wrappedValue == option.1 ? .isSelected : [])
            }
        }.padding(4).background(Color.blue.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

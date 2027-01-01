import SwiftUI
import Charts

enum BacktestDate {
    static func text(_ value: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: value)
    }
    static func date(_ text: String) -> Date {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai"); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: text) ?? Date()
    }
}

#if DEBUG
enum CashBacktestDemo {
    static let validationLines: [KLine] = (0..<200).map { i in
        let date = Calendar(identifier: .gregorian).date(byAdding: .day, value: i, to: BacktestDate.date("2023-01-01"))!
        return KLine(date: BacktestDate.text(date), close: 10 + Double(i) / 10)
    }
    static let lines: [KLine] = (0..<80).map { i in
        let date = Calendar(identifier: .gregorian).date(byAdding: .day, value: i, to: BacktestDate.date("2023-01-01"))!
        return KLine(date: BacktestDate.text(date), close: 10 + Double(i) / 10)
    }
}
#endif

struct BacktestView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var stock = StockRef.infer(code: "510300")
    @State private var strategy: Strategy = .dualMA
    @State private var section = 0
    @State private var start = Calendar.current.date(byAdding: .year, value: -1, to: Date()) ?? Date()
    @State private var end = Date()
    @State private var capital = "100000"
    @State private var feePercent = "0.10"
    @State private var slipPercent = "0.02"
    @State private var lotText = ""
    @State private var lotAcknowledged = false
    @State private var result: CashBacktestResult?
    @State private var windows: [CashValidationWindow] = []
    @State private var source = ""
    @State private var busy = false
    @State private var message = ""
    @FocusState private var editing: Bool
    private let contextStock: StockRef?
    init(initialStock: StockRef? = nil) {
        contextStock = initialStock
        _stock = State(initialValue: initialStock ?? StockRef.infer(code: "510300"))
    }
    private var stockOptions: [StockRef] {
        guard let contextStock else { return vm.watchlist }
        return [contextStock] + vm.watchlist.filter { $0.id != contextStock.id }
    }
    private var demo: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_MODE"] == "1" && ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_CASH_BACKTEST"] == "1"
        #else
        return false
        #endif
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                BlueChoice(options: [("配置", 0), ("结果", 1)], selection: $section).padding(.horizontal)
                if section == 0 { configuration }
                else if let result {
                    CashBacktestReportPage(result: result, windows: windows, stock: stockForResult, source: source)
                } else { DataStateView(state: .empty, title: "尚无本次结果", detail: "先配置真实参数并计算；不填设计稿示例收益。") }
            }
            .navigationTitle(section == 0 ? "回测 · 配置" : "回测 · 结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成输入") { editing = false } }
            }
            .onAppear {
                if contextStock == nil, !vm.watchlist.contains(stock), let first = vm.watchlist.first { stock = first }
                if demo { start = BacktestDate.date("2023-01-01"); end = BacktestDate.date(ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_CASH_VALIDATION"] == "1" ? "2023-07-19" : "2023-03-21") }
            }
            .onChange(of: stock) { _ in lotText = ""; lotAcknowledged = false }
        }
    }
    // Stock is captured with the result, never read from the currently edited picker.
    @State private var stockForResult = StockRef.infer(code: "510300")
    private var configuration: some View {
        PageScroll {
            if demo { Text("演示确定性收盘序列 · 不是真实证券历史 · 不入生产账户").font(.caption).foregroundStyle(.orange) }
            SpaceCard {
                Text("回测对象").font(.title3.weight(.semibold))
                LabeledContent { Text(stock.market.displayName) } label: { Label("市场", systemImage: "square.3.layers.3d") }
                Divider()
                HStack {
                    Label("标的", systemImage: "chart.bar")
                    Spacer()
                    Picker("标的", selection: $stock) {
                        ForEach(stockOptions) { item in Text("\(item.name) \(item.displayCode)").tag(item) }
                    }.labelsHidden().disabled(busy || vm.watchlist.isEmpty)
                }.frame(minHeight: 44)
                if vm.watchlist.isEmpty { Text("请先添加自选标的").foregroundStyle(.secondary) }
            }
            SpaceCard {
                Text("策略设置").font(.title3.weight(.semibold))
                HStack {
                    Label("策略", systemImage: "point.3.connected.trianglepath.dotted")
                    Spacer()
                    Picker("策略", selection: $strategy) { ForEach(Strategy.allCases) { Text($0.rawValue).tag($0) } }.labelsHidden().disabled(busy)
                }
                Text(strategy.plain).font(.subheadline).foregroundStyle(.secondary)
                Label("历史研究，不构成投资建议。网格/定投暂无对应现金流模型，不计算替代结果。", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
            SpaceCard {
                Text("回测区间与初始资金").font(.title3.weight(.semibold))
                DatePicker(selection: $start, displayedComponents: .date) { Label("开始日期", systemImage: "calendar") }
                    .environment(\.timeZone, TimeZone(identifier: "Asia/Shanghai")!).accessibilityIdentifier("cash-start-date")
                DatePicker(selection: $end, displayedComponents: .date) { Label("结束日期", systemImage: "calendar") }
                    .environment(\.timeZone, TimeZone(identifier: "Asia/Shanghai")!).accessibilityIdentifier("cash-end-date")
                Divider()
                input("初始资金（\(stock.market.currencyCode)）", icon: "dollarsign.circle", text: $capital, id: "cash-initial-capital")
                Text("使用可取得的最多750个日线；起点超出返回历史会拒绝计算，不补造数据。计算只读，不创建模拟成交。").font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard {
                Text("费用与滑点").font(.title3.weight(.semibold))
                input("手续费 %（每边）", icon: "tag", text: $feePercent, id: "cash-fee-percent")
                Divider()
                input("滑点 %（每边）", icon: "arrow.left.arrow.right", text: $slipPercent, id: "cash-slip-percent")
                Text("0.10%表示买卖各0.10%，不是双边合计；自定义全部费用情景率，不等同实际券商费税。").font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard {
                DisclosureGroup {
                    input("每手股数", icon: "square.stack.3d.up", text: $lotText, id: "cash-lot-size")
                    if let confirmed = vm.confirmedLotSize(for: stock) {
                        Text("本标的已确认每手\(confirmed)股，将使用该单位。")
                    } else {
                        Toggle("已核对本标的交易单位，按上述整手情景研究", isOn: $lotAcknowledged).accessibilityIdentifier("cash-lot-acknowledgement")
                        Text("未知不默认100股。不确认则不支持计算；输入为用户确认研究情景，不作为交易规则认证。")
                    }
                    Text(CashBacktestResult.executionNote).font(.caption)
                    Text("训练120日、验证60日；仅双均线支持现金样本外，每段独立初始资金，使用同一费率、滑点、整手规则，不拼接虚构组合收益。").font(.caption)
                } label: { Label("高级参数与交易假设", systemImage: "gearshape") }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.orange).accessibilityIdentifier("cash-backtest-error") }
            Button(busy ? "计算中…" : "开始回测") { editing = false; Task { await run() } }
                .buttonStyle(PrimaryPageButtonStyle()).disabled(busy || vm.watchlist.isEmpty)
                .accessibilityIdentifier("cash-backtest-run")
            #if DEBUG
            if ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_MODE"] == "1",
               ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_BACKTEST_FIXTURE"] == "1",
               let fixture = BacktestPageSnapshot.uiInteractionFixture {
                NavigationLink("演示历史夹具 · 非生产回测") { BacktestResultPage(snapshot: fixture) }.accessibilityIdentifier("test-backtest-fixture")
            }
            #endif
        }.disabled(busy)
    }
    private func input(_ title: String, icon: String, text: Binding<String>, id: String) -> some View {
        HStack {
            Label(title, systemImage: icon).font(.subheadline)
            Spacer()
            TextField(title, text: text).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                .focused($editing).accessibilityIdentifier(id).frame(maxWidth: 145)
        }.frame(minHeight: 44)
    }
    private func run() async {
        message = ""
        let chosenStock = stock, chosenStrategy = strategy
        do {
            guard let cash = Double(capital), let fee = Double(feePercent), let slip = Double(slipPercent) else {
                throw CashBacktestError.invalid("资金、费率和滑点请输入有效数字")
            }
            let confirmed = vm.confirmedLotSize(for: chosenStock)
            let lot = confirmed ?? (lotAcknowledged ? Int(lotText) : nil)
            let config = try CashBacktestParameters(startDate: BacktestDate.text(start), endDate: BacktestDate.text(end),
                initialCash: cash, feeRate: fee / 100, slippageRate: slip / 100, lotSize: lot,
                lotConfirmation: confirmed != nil ? "本标的既有已确认交易单位" : (lotAcknowledged ? "用户核对并确认的研究情景交易单位" : "")).validated()
            busy = true
            defer { busy = false }
            let lines: [KLine]
            let sourceNote: String
            #if DEBUG
            if demo { lines = ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_CASH_VALIDATION"] == "1" ? CashBacktestDemo.validationLines : CashBacktestDemo.lines; sourceNote = "演示确定性历史 · 非真实行情 · 不写入生产账户" }
            else {
                guard vm.allowsNetwork else { throw CashBacktestError.invalid("隔离测试不请求行情；没有真实历史时不计算") }
                lines = try await QuoteService.klines(for: chosenStock, limit: 750)
                sourceNote = "东财专题前复权收盘（日线，单历史源未双源核实）"
            }
            #else
            guard vm.allowsNetwork else { throw CashBacktestError.invalid("当前宿主不允许请求行情") }
            lines = try await QuoteService.klines(for: chosenStock, limit: 750)
            sourceNote = "东财专题前复权收盘（日线，单历史源未双源核实）"
            #endif
            guard let first = lines.first, config.startDate >= first.date else {
                throw CashBacktestError.invalid("历史最早\(lines.first?.date ?? "未知")，不能覆盖所选起点；请缩短区间")
            }
            let fetchedAt = Date()
            let computed = try CashBacktester.run(lines: lines, parameters: config, strategy: chosenStrategy)
            let validation: [CashValidationWindow]
            if chosenStrategy == .dualMA { validation = try CashWalkForward.run(lines: lines, parameters: config) }
            else { validation = [] }
            result = computed; windows = validation; stockForResult = chosenStock
            source = sourceNote; section = 1
            vm.researchCashResults[chosenStock.id] = ResearchCashEvidence(stockID: chosenStock.id,
                currency: chosenStock.market.currencyCode, result: computed, windows: validation,
                source: sourceNote, fetchedAt: fetchedAt, computedAt: Date())
        } catch { message = error.localizedDescription }
    }
}

struct CashBacktestReportPage: View {
    let result: CashBacktestResult
    let windows: [CashValidationWindow]
    let stock: StockRef
    let source: String
    private func money(_ value: Double) -> String { String(format: "%.2f", value) }
    var body: some View {
        AppPage(title: "现金整手回测报告") {
            SpaceCard {
                Text("\(stock.name) · \(result.strategy.rawValue)").font(.headline)
                Text(source).font(.caption).foregroundStyle(.secondary)
                Text("请求 \(result.parameters.startDate) 至 \(result.parameters.endDate)")
                Text("实际 \(result.days.first?.date ?? "—") 至 \(result.days.last?.date ?? "—") · \(result.days.count)日")
                LabeledContent("期末资产（\(stock.market.currencyCode)）", value: money(result.finalEquity)).accessibilityElement(children: .combine).accessibilityIdentifier("cash-report-equity")
                LabeledContent("现金", value: money(result.days.last?.cash ?? 0)).accessibilityElement(children: .combine).accessibilityIdentifier("cash-report-cash")
                LabeledContent("持股", value: "\(result.days.last?.shares ?? 0)股").accessibilityElement(children: .combine).accessibilityIdentifier("cash-report-shares")
                Text("区间收益 \(String(format: "%.2f%%", result.returnPct)) · 最大回撤 \(String(format: "%.2f%%", result.maxDrawdownPct))")
                if let benchmark = result.benchmark {
                    Text(String(format: "买入持有基准 %.2f%% · 基准差 %+.2f个百分点", benchmark.returnPct, result.returnPct - benchmark.returnPct))
                        .accessibilityIdentifier("cash-benchmark-summary")
                } else { Text("基准资料不足，不填基准差") }
                Text("手续费合计 \(money(result.fees)) · 滑点价差合计 \(money(result.slippageCost))（已含在成交价，不重复扣款）")
            }
            SpaceCard {
                Text("资产曲线（含现金与持股估值）").font(.headline)
                Chart(Array(result.days.enumerated()), id: \.offset) { index, day in
                    LineMark(x: .value("交易日序号", index + 1), y: .value("资产", day.equity))
                        .foregroundStyle(by: .value("账目", "策略"))
                    if let benchmark = result.benchmark, index < benchmark.days.count {
                        LineMark(x: .value("交易日序号", index + 1), y: .value("资产", benchmark.days[index].equity))
                            .foregroundStyle(by: .value("账目", "买入持有基准"))
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) }
                .frame(height: 160)
                Text("横轴为实际交易日序号：\(result.days.first?.date ?? "—") 至 \(result.days.last?.date ?? "—")，不补非交易日。").font(.caption).foregroundStyle(.secondary)
                Text("末日尚持仓按前复权收盘估值，未扣未来卖出费；收益不是未来盈利概率。") .font(.caption).foregroundStyle(.secondary)
                Text(CashBenchmarkResult.note).font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard {
                Text("本次实际参数").font(.headline)
                Text("初始资金 \(money(result.parameters.initialCash)) \(stock.market.currencyCode)").accessibilityIdentifier("cash-report-initial")
                Text("手续费每边 \(String(format: "%.4f%%", result.parameters.feeRate * 100)) · 滑点每边 \(String(format: "%.4f%%", result.parameters.slippageRate * 100))")
                Text("每手 \(result.parameters.lotSize ?? 0)股 · \(result.parameters.lotConfirmation)")
                Text(CashBacktestResult.feeNote).font(.caption)
                Text(CashBacktestResult.executionNote).font(.caption)
            }
            NavigationLink("查看逐笔账目与逐日现金") { CashBacktestLedgerPage(result: result) }
                .buttonStyle(PrimaryPageButtonStyle()).accessibilityIdentifier("cash-report-ledger")
            NavigationLink("现金整手样本外验证") { CashValidationPage(windows: windows, strategy: result.strategy, stock: stock, source: source) }
                .buttonStyle(PrimaryPageButtonStyle())
                .accessibilityIdentifier("cash-validation-entry")
        }
    }
}

struct CashBacktestLedgerPage: View {
    let result: CashBacktestResult
    var body: some View {
        AppPage(title: "回测逐笔账目") {
            Text("研究账目，与任何模拟/正式账户隔离；买卖费用与滑点已进入现金和估值。") .font(.caption)
            if result.trades.isEmpty { Text("没有可执行成交；资金不足或没有有效信号时不造记录。") }
            ForEach(result.trades) { row in
                SpaceCard {
                    Text("\(row.buying ? "买入" : "卖出") \(row.shares)股 · \(row.date)").font(.headline)
                    Text("信号可见日 \(row.signalDate) · 执行日 \(row.date)")
                    Text(String(format: "参考收盘 %.4f · 含滑点成交价 %.4f", row.referenceClose, row.executionPrice))
                    Text(String(format: "成交额 %.2f · 手续费 %.2f · 滑点价差 %.2f", row.gross, row.fee, row.slippageCost))
                    Text("成交后现金 \(String(format: "%.2f", row.cashAfter)) · 持股 \(row.sharesAfter)")
                }
            }
            DisclosureGroup("逐日现金、股数与资产") {
                ForEach(result.days) { day in
                    Text("\(day.date) · 现金 \(String(format: "%.2f", day.cash)) · \(day.shares)股 · 资产 \(String(format: "%.2f", day.equity)) · \(day.note)").font(.caption)
                }
            }
        }
    }
}

struct CashValidationPage: View {
    let windows: [CashValidationWindow]
    let strategy: Strategy
    let stock: StockRef
    let source: String
    @State private var expanded = false
    var body: some View {
        AppPage(title: "现金整手样本外验证") {
            SpaceCard {
                Label("验证设置", systemImage: "slider.horizontal.3").font(.title3.weight(.semibold))
                Text("只用训练段选择双均线参数；各段独立起账，不拼接组合收益。")
                if let first = windows.first {
                    Text("实际训练\(first.training.days.count)日 → 验证\(first.validation.days.count)日 → 按验证窗口滚动")
                }
                DisclosureGroup(isExpanded: $expanded) {
                    ForEach(windows) { window in
                        Text("\(window.chosen.text) · 训练\(window.training.days.count)日/验证\(window.validation.days.count)日")
                        Text(String(format: "训练与验证各自初始现金 %.2f · 每手 %d股 · 每边费 %.4f%% · 滑点 %.4f%%", window.validation.parameters.initialCash, window.validation.parameters.lotSize ?? 0, window.validation.parameters.feeRate * 100, window.validation.parameters.slippageRate * 100))
                    }
                    Text("计算版本：现金整手v1；候选均线5/20、10/30、5/60、10/60，仅训练期末资产选优；验证数据不参与选参。")
                    Text(CashBacktestResult.executionNote).font(.caption)
                } label: { Label("实际参数与计算版本", systemImage: "square.stack.3d.up") }
            }
            SpaceCard {
                Label("结论", systemImage: "exclamationmark.circle").font(.title3.weight(.semibold))
                Text(windows.isEmpty ? "没有完整验证窗口，不生成结论。" : "已完成\(windows.count)段独立样本外验证；逐段比较策略与同成本买入持有基准，不将历史收益作为未来保证。")
            }
            if strategy != .dualMA { Text("本策略暂不支持现金样本外；不替换成旧比例净值。") }
            else if windows.isEmpty { Text("所选区间不足完整训练和验证窗口，不补造样本外统计。") }
            ForEach(windows) { window in
                SpaceCard {
                    Text(window.chosen.text).font(.headline)
                    Text("训练 \(window.training.parameters.startDate) 至 \(window.training.parameters.endDate)")
                    Text("验证 \(window.validation.parameters.startDate) 至 \(window.validation.parameters.endDate)")
                    Text(String(format: "验证收益 %.2f%% · 最大回撤 %.2f%%", window.validation.returnPct, window.validation.maxDrawdownPct))
                    if let benchmark = window.validation.benchmark {
                        Text(String(format: "同期同成本基准 %.2f%% · 基准差 %+.2f个百分点", benchmark.returnPct, window.validation.returnPct - benchmark.returnPct))
                    }
                    Text(String(format: "初始资金 %.2f · 每手 %d股 · 每边费用 %.4f%% · 滑点 %.4f%%", window.validation.parameters.initialCash, window.validation.parameters.lotSize ?? 0, window.validation.parameters.feeRate * 100, window.validation.parameters.slippageRate * 100))
                    NavigationLink("本验证段实际账目") { CashBacktestLedgerPage(result: window.validation) }
                    NavigationLink("本验证段策略与基准报告") { CashBacktestReportPage(result: window.validation, windows: [], stock: stock, source: source) }
                }
            }
        }
    }
}

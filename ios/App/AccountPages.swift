import SwiftUI

struct AccountListPage: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var showCreate = false
    @State private var name = ""
    var body: some View {
        NavigationStack {
            AppPage(title: "模拟账户") {
                if let error = vm.ledgerError { DataStateView(state: .failed, title: "账目只读或未写入", detail: error) }
                ForEach(vm.accounts) { account in
                    NavigationLink { AccountDetailPage(context: AccountPageContext(accountID: account.id)) } label: {
                        SpaceCard {
                            IconRow(icon: "wallet.pass", title: account.name,
                                sub: "\(vm.accountSafety[account.id]?.currency ?? "币种待核对") · 现金 \(vm.accountMoney(account.cash, account: account)) · \(account.positions.count)只持仓")
                            let value = vm.accountValue(account)
                            Text(value.isFinite ? vm.accountMoney(value, account: account) : "待有效估值").font(.largeTitle.weight(.semibold)).monospacedDigit()
                            if let pause = vm.accountSafety[account.id]?.pauseReason { Label(pause, systemImage: "exclamationmark.circle").font(.caption) }
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("account-\(account.id)")
                }
                if vm.accounts.isEmpty { DataStateView(state: .empty, title: "暂无可读账户", detail: "若原数据异常请先处理错误，不创建空账覆盖原文。") }
                Button { showCreate.toggle() } label: { Label("新建模拟账户", systemImage: "plus") }
                    .buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
                if showCreate {
                    SpaceCard {
                        TextField("账户名称", text: $name)
                        Text("10万虚拟本金；创建后仍需核对市场币种，不自动成交。").font(.caption).foregroundStyle(.secondary)
                        Button("确认创建") { vm.createAccount(name: name.trimmingCharacters(in: .whitespaces)); showCreate = false; name = "" }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || vm.ledger == nil).frame(minHeight: 48)
                    }
                }
            }
        }
    }
}

struct AccountDetailPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    var body: some View {
        AppPage(title: "账户详情") {
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                SpaceCard {
                    Text(account.name).font(.title2.weight(.semibold))
                    Text(vm.accountSafety[account.id]?.currency ?? "市场币种待核对").foregroundStyle(.secondary)
                    let value = vm.accountValue(account)
                    Text(value.isFinite ? "总资产 \(vm.accountMoney(value, account: account))" : "总资产待有效估值").font(.largeTitle.weight(.bold)).monospacedDigit()
                    Text("现金 \(vm.accountMoney(account.cash, account: account))").font(.title2.weight(.bold)).monospacedDigit()
                    Text("本金 \(vm.accountMoney(account.principal, account: account))").font(.subheadline)
                    Text("绩效待建立基线；校准前区间不可比").font(.caption).foregroundStyle(.secondary)
                }
                SpaceCard {
                    let safety = vm.accountSafety[account.id]
                    Label(safety?.migration == .confirmed ? "市场币种已核对" : "市场币种待核对", systemImage: "checkmark.shield")
                    Text(safety?.pauseReason.map { "成交暂停：\($0)" } ?? "没有已记录的数据异常暂停")
                    Text("数据有效性、成交暂停和能否估值分别判断。核对币种不解除数据异常。").font(.caption).foregroundStyle(.secondary)
                }
                SpaceCard {
                    NavigationLink { AccountHoldingsPage(context: context) } label: { IconRow(icon: "briefcase", title: "当前持仓", sub: "同账户 · 有效估值与旧参考分开") }
                    NavigationLink { AccountLedgerPage(context: context) } label: { IconRow(icon: "list.bullet.rectangle", title: "交易流水", sub: "逐笔来源、价格与费用") }
                    NavigationLink { AccountReviewPage(context: context) } label: { IconRow(icon: "doc.text.magnifyingglass", title: "交易复盘", sub: "按本账户实际流水核对") }
                    NavigationLink { AccountAdjustmentView(accountID: account.id) } label: { IconRow(icon: "square.and.arrow.down", title: "导入持仓校准", sub: "预览、现金选择与确认") }
                    NavigationLink { AccountRiskReportView(accountID: account.id) } label: { IconRow(icon: "shield", title: "查看报告", sub: "含现金分母的账户风险") }
                    NavigationLink { AccountSafetyReviewView(accountID: account.id) } label: { IconRow(icon: "checkmark.shield", title: "市场币种与安全核对") }
                }.buttonStyle(.plain)
                NavigationLink("手动模拟买卖") { ManualTradingPage(context: context) }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
            } else { DataStateView(state: .empty, title: "账户已不存在", detail: "返回账户列表，不创建替代账户。") }
        }
    }
}

struct AccountHoldingsPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    var body: some View {
        AppPage(title: "账户持仓") {
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                Text("\(account.name) · \(vm.accountSafety[account.id]?.currency ?? "币种待核对")").font(.subheadline)
                if account.positions.isEmpty { DataStateView(state: .empty, title: "当前空仓", detail: "这里只显示本账户持仓，不自动搬入旧独立持仓清单。") }
                ForEach(account.positions) { position in
                    SpaceCard {
                        NavigationLink { StockDetailView(stock: StockRef(code: position.code, name: position.name, market: position.market)) } label: {
                            IconRow(icon: "chart.bar", title: position.name, sub: "\(position.code) · \(position.shares)股")
                        }.buttonStyle(.plain)
                        Text("每股成本 \(String(format: "%.3f", position.cost)) \(position.market.currencyCode)")
                        if let quote = vm.quotes[position.id], let price = QuoteValidation.currentPrice(quote) {
                            Text("可展示市值 \(vm.accountMoney(price * Double(position.shares), account: account))")
                            PageEvidenceLine(sourceTime: DataFreshness.timeText(quote.quoteTime), fetchedAt: quote.fetchedAt)
                        } else {
                            Text("有效估值未覆盖，不能拿成本或旧参考补当前市值。").foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink("查看账户风险报告") { AccountRiskReportView(accountID: account.id) }
            } else { DataStateView(state: .empty, title: "账户已不存在", detail: "返回账户列表。") }
        }
    }
}

struct AccountLedgerPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    @State private var side = "全部"
    var body: some View {
        AppPage(title: "交易流水") {
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                Text("\(account.name) · \(vm.accountSafety[account.id]?.currency ?? "币种待核对")")
                Picker("方向", selection: $side) { ForEach(["全部", "买入", "卖出"], id: \.self) { Text($0) } }.pickerStyle(.segmented)
                let records = account.trades.filter { side == "全部" || $0.side.contains(side == "买入" ? "买" : "卖") }
                if records.isEmpty { DataStateView(state: .empty, title: "本筛选没有成交", detail: "校准审计不伪装成交，不补过去交易。") }
                ForEach(records) { trade in
                    SpaceCard {
                        Text("\(trade.side) · \(trade.name) \(trade.shares)股").font(.headline)
                        Text(trade.createdAt.formatted(date: .numeric, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        LabeledContent("成交金额", value: vm.accountMoney(trade.amount, account: account))
                        LabeledContent("本笔费用", value: vm.accountMoney(trade.fee, account: account))
                        DisclosureGroup("价格与来源依据") {
                            Text("采用价格 \(String(format: "%.3f", trade.price))；行情来源时间 \(trade.quoteTimeText)")
                            Text(trade.sourceText ?? "旧流水未记录来源")
                            Text("抓取时间：本流水未独立记录，不用成交时间替代")
                            Text(trade.reason)
                        }.font(.subheadline)
                    }
                }
                let adjustments = vm.ledger?.state.audit.filter { $0.contains(account.id.uuidString) } ?? []
                if !adjustments.isEmpty {
                    SpaceCard {
                        Text("独立校准与安全审计（非成交）").font(.headline)
                        ForEach(Array(adjustments.enumerated()), id: \.offset) { _, item in
                            DisclosureGroup(item.hasPrefix("holdingAdjustment") ? "持仓校准" : item.hasPrefix("cashAdjustment") ? "现金校准" : "安全状态变更") {
                                Text(item).font(.caption).textSelection(.enabled)
                            }
                        }
                    }
                }
            } else { DataStateView(state: .empty, title: "账户已不存在", detail: "返回账户列表。") }
        }
    }
}

struct AccountReviewPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    @State private var days = 7
    var now = Date()
    var body: some View {
        AppPage(title: "交易复盘") {
            Picker("区间", selection: $days) { Text("近7日").tag(7); Text("近30日").tag(30); Text("全部").tag(0) }.pickerStyle(.segmented)
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                let start = days == 0 ? Date.distantPast : now.addingTimeInterval(-Double(days) * 86400)
                let selected = WeeklyLedger.trades(account, from: start, to: now.addingTimeInterval(1))
                let reviewed = selectedAccount(account, trades: selected)
                let prices = vm.quotes.compactMapValues { QuoteValidation.currentPrice($0) }
                SpaceCard {
                    Text(account.name).font(.title3.weight(.semibold))
                    ForEach(TradeReview.summaryLines(accounts: [reviewed], currentPrices: prices), id: \.self) { Text($0) }
                    if let fees = WeeklyLedger.fees(selected) { Text("区间费用：\(vm.accountMoney(fees, account: account))") }
                    Text("方向对照不是策略收益；没有独立规则偏离审计就不生成次数。").font(.caption).foregroundStyle(.secondary)
                }
                NavigationLink("查看对应流水") { AccountLedgerPage(context: context) }
            } else { DataStateView(state: .empty, title: "账户已不存在", detail: "返回账户列表。") }
        }
    }
    private func selectedAccount(_ account: PaperAccount, trades: [TradeRecord]) -> PaperAccount {
        var copy = account; copy.trades = trades; return copy
    }
}

struct ManualTradingPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    @State private var stockID = ""
    @State private var lots = "1"
    @State private var message = ""
    var body: some View {
        Form {
            Text("仅本账户手动纸上模拟，不自动执行策略或补历史成交。")
            Picker("标的", selection: $stockID) {
                Text("请选择").tag("")
                ForEach(vm.watchlist.filter { $0.market == vm.accountSafety[context.accountID]?.market }) { Text($0.name).tag($0.id) }
            }
            TextField("手数", text: $lots).keyboardType(.numberPad)
            if let stock = vm.watchlist.first(where: { $0.id == stockID }) {
                Text(MarketRules.lotNote(stock: stock, confirmedLotSize: vm.confirmedLotSize(for: stock)))
                Text(DataFreshness.triggerProblem(vm.quotes[stock.id]) ?? "报价满足触发门槛；仍需账户、数量和卖出资格检查")
                Button("确认手动模拟买入") { execute(stock, buy: true) }.frame(minHeight: 48)
                Button("确认手动模拟卖出") { execute(stock, buy: false) }.frame(minHeight: 48)
            }
            Text(message).accessibilityIdentifier("manual-trade-result")
        }.navigationTitle("手动模拟")
    }
    private func execute(_ stock: StockRef, buy: Bool) {
        guard let count = Int(lots), count > 0 else { message = "手数无效"; return }
        message = vm.trade(accountId: context.accountID, stock: stock, lots: count, buy: buy)
    }
}

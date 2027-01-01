import SwiftUI

struct AccountListPage: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var showCreate = false
    @State private var name = ""
    @State private var createMessage = ""
    var body: some View {
        NavigationStack {
            AppPage(title: "模拟账户") {
                if let error = vm.ledgerError { DataStateView(state: .failed, title: "账目只读或未写入", detail: error) }
                ForEach(vm.accounts) { account in
                    NavigationLink { AccountDetailPage(context: AccountPageContext(accountID: account.id)) } label: {
                        SpaceCard {
                            IconRow(icon: "wallet.pass", title: account.name,
                                sub: "\(vm.accountSafety[account.id]?.market?.displayName ?? "市场待核对") · \(vm.accountSafety[account.id]?.currency ?? "币种待核对")")
                            let value = vm.accountValue(account)
                            Text("总资产").font(.caption).foregroundStyle(.secondary)
                            Text(value.isFinite ? vm.accountMoney(value, account: account) : "待有效估值").font(.largeTitle.weight(.semibold)).monospacedDigit()
                            Text("现金 \(vm.accountMoney(account.cash, account: account)) · \(account.positions.count)只持仓").font(.subheadline).foregroundStyle(.secondary)
                            if let pause = vm.accountSafety[account.id]?.pauseReason { Label(pause, systemImage: "exclamationmark.circle").font(.caption) }
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("account-\(account.id)")
                }
                if vm.accounts.isEmpty { DataStateView(state: .empty, title: "暂无可读账户", detail: "若原数据异常请先处理错误，不创建空账覆盖原文。") }
                Text("各账户按已核对币种独立估值，不合并不同币种；待核对账户不显示推定总资产。")
                    .font(.caption).foregroundStyle(.secondary)
                Button { showCreate.toggle() } label: { Label("新建模拟账户", systemImage: "plus") }
                    .buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
                if showCreate {
                    SpaceCard {
                        TextField("账户名称", text: $name)
                        Text("10万虚拟本金；创建后仍需核对市场币种，不自动成交。").font(.caption).foregroundStyle(.secondary)
                        Button("确认创建") {
                            if vm.createAccount(name: name) { showCreate = false; name = ""; createMessage = "账户已创建，请核对市场币种" }
                            else { createMessage = "未创建：名称为空、重名或账本无法保存；原账户保留" }
                        }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || vm.ledger == nil).frame(minHeight: 48)
                        Button("取消新建") { showCreate = false; name = "" }
                    }
                }
                if !createMessage.isEmpty { Text(createMessage) }
            }
        }
    }
}

struct AccountDetailPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    @State private var showAdjustment = false
    @State private var deleteConfirmation = false
    var body: some View {
        AppPage(title: "账户详情") {
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                SpaceCard {
                    Text(account.name).font(.title2.weight(.semibold))
                    Text(vm.accountSafety[account.id]?.currency ?? "市场币种待核对").foregroundStyle(.secondary)
                    let value = vm.accountValue(account)
                    Text("总资产").font(.subheadline).foregroundStyle(.secondary)
                    Text(value.isFinite ? vm.accountMoney(value, account: account) : "待有效估值").font(.largeTitle.weight(.bold)).monospacedDigit()
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 24) {
                            balance("现金", vm.accountMoney(account.cash, account: account))
                            balance("持仓市值", value.isFinite ? vm.accountMoney(value - account.cash, account: account) : "估值不足")
                        }
                        VStack(alignment: .leading, spacing: 16) {
                            balance("现金", vm.accountMoney(account.cash, account: account))
                            balance("持仓市值", value.isFinite ? vm.accountMoney(value - account.cash, account: account) : "估值不足")
                        }
                    }
                    Text("本金 \(vm.accountMoney(account.principal, account: account))").font(.caption).foregroundStyle(.secondary)
                    Text("绩效待建立基线；校准前区间不可比").font(.caption).foregroundStyle(.secondary)
                }
                SpaceCard {
                    let safety = vm.accountSafety[account.id]
                    Label(safety?.migration == .confirmed ? "市场币种已核对" : "市场币种待核对", systemImage: "checkmark.shield")
                    Text(safety?.pauseReason.map { "成交暂停：\($0)" } ?? "没有已记录的数据异常暂停")
                    NavigationLink("市场币种与安全核对") { AccountSafetyReviewView(accountID: account.id) }.font(.subheadline).frame(minHeight: 44)
                }
                SpaceCard {
                    NavigationLink { AccountHoldingsPage(context: context) } label: { CompactMenuRow(icon: "briefcase", title: "当前持仓", subtitle: "同账户 · 有效估值与旧参考分开") }
                    NavigationLink { AccountLedgerPage(context: context) } label: { CompactMenuRow(icon: "list.bullet.rectangle", title: "交易流水", subtitle: "逐笔来源、价格与费用") }
                    NavigationLink { AccountReviewPage(context: context) } label: { CompactMenuRow(icon: "doc.text.magnifyingglass", title: "交易复盘", subtitle: "按本账户实际流水核对") }
                    Button { showAdjustment = true } label: { CompactMenuRow(icon: "square.and.arrow.down", title: "导入持仓校准", subtitle: "预览、现金选择与确认") }
                    NavigationLink { AccountRiskReportView(accountID: account.id) } label: { CompactMenuRow(icon: "shield", title: "查看报告", subtitle: "含现金分母的账户风险") }
                }.buttonStyle(.plain)
                NavigationLink("手动模拟买卖") { ManualTradingPage(context: context) }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
                Button("删除此模拟账户", role: .destructive) { deleteConfirmation = true }.frame(minHeight: 48)
            } else { DataStateView(state: .empty, title: "账户已不存在", detail: "返回账户列表，不创建替代账户。") }
        }
        .sheet(isPresented: $showAdjustment) { AccountAdjustmentView(accountID: context.accountID) }
        .alert("确认删除此模拟账户？", isPresented: $deleteConfirmation) {
            Button("取消", role: .cancel) {}
            Button("确认删除账户", role: .destructive) { vm.deleteAccount(context.accountID) }
        } message: { Text("删除该账户及其持仓流水；已知安全边界归档保留，恢复不得绕过暂停。请先备份。") }
    }
}

private func balance(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.caption).foregroundStyle(.secondary)
        Text(value).font(.headline).monospacedDigit().fixedSize(horizontal: true, vertical: false)
    }
}

struct AccountHoldingsPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    @State private var showAdjustment = false
    var body: some View {
        AppPage(title: "账户持仓") {
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                Text("\(account.name) · \(vm.accountSafety[account.id]?.currency ?? "币种待核对")").font(.subheadline)
                let pricedCount = account.positions.filter { QuoteValidation.currentPrice(vm.quotes[$0.id]) != nil }.count
                Text("有效估值覆盖 \(pricedCount)/\(account.positions.count) 只；现金独立保留，缺价持仓不以成本补值。")
                    .font(.caption).foregroundStyle(.secondary)
                if account.positions.isEmpty { DataStateView(state: .empty, title: "当前空仓", detail: "这里只显示本账户持仓，不自动搬入旧独立持仓清单。") }
                ForEach(account.positions) { position in
                    SpaceCard {
                        NavigationLink { StockDetailView(stock: StockRef(code: position.code, name: position.name, market: position.market)) } label: {
                            IconRow(icon: "chart.bar", title: position.name, sub: "\(position.code) · \(position.shares)股")
                        }.buttonStyle(.plain)
                        Text("每股成本 \(String(format: "%.3f", position.cost)) \(position.market.currencyCode)")
                        if let quote = vm.quotes[position.id], let price = QuoteValidation.currentPrice(quote) {
                            Text("有效市值 \(vm.accountMoney(price * Double(position.shares), account: account))").font(.headline)
                            let difference = (price - position.cost) * Double(position.shares)
                            if difference.isFinite { Text("现值与账面成本差 \(vm.accountMoney(difference, account: account))").font(.subheadline) }
                            Text("这是当前持仓差额，不是账户期间收益。").font(.caption).foregroundStyle(.secondary)
                            PageEvidenceLine(sourceTime: DataFreshness.timeText(quote.quoteTime), fetchedAt: quote.fetchedAt)
                        } else {
                            Text("有效估值未覆盖，不能拿成本或旧参考补当前市值。").foregroundStyle(.secondary)
                            if let quote = vm.quotes[position.id], quote.price.isFinite, quote.price > 0 {
                                Text("旧参考 \(QuoteValidation.priceText(quote.price)) · \(DataFreshness.timeText(quote.quoteTime)) · 不进当前估值").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                NavigationLink("组合风险 · 查看报告") { AccountRiskReportView(accountID: account.id) }.frame(minHeight: 44)
                Button("导入持仓") { showAdjustment = true }.buttonStyle(PrimaryPageButtonStyle())
            } else { DataStateView(state: .empty, title: "账户已不存在", detail: "返回账户列表。") }
        }
        .sheet(isPresented: $showAdjustment) { AccountAdjustmentView(accountID: context.accountID) }
    }
}

struct AccountLedgerPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    @State private var side = "全部"
    @State private var category = "全部"
    @State private var days = 7
    var body: some View {
        AppPage(title: "交易流水") {
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                Text("\(account.name) · \(vm.accountSafety[account.id]?.currency ?? "币种待核对")")
                SpaceCard {
                    HStack {
                        Label("日期筛选", systemImage: "calendar").font(.headline)
                        Spacer()
                        Picker("日期范围", selection: $days) { Text("近7日").tag(7); Text("近30日").tag(30); Text("全部日期").tag(0) }.pickerStyle(.menu)
                    }
                }
                Picker("流水类别", selection: $category) { ForEach(["全部", "成交", "费用"], id: \.self) { Text($0) } }.pickerStyle(.segmented)
                Picker("成交方向", selection: $side) { ForEach(["全部", "买入", "卖出"], id: \.self) { Text($0) } }.pickerStyle(.menu)
                let records = account.trades.filter { trade in
                    (side == "全部" || trade.side.contains(side == "买入" ? "买" : "卖")) &&
                    (days == 0 || trade.createdAt >= Date().addingTimeInterval(-Double(days) * 86400)) &&
                    (category != "费用" || trade.fee > 0)
                }.sorted { $0.createdAt > $1.createdAt }
                if category == "费用" { Text("显示有费用的原成交记录，不另造费用成交或重复计数。").font(.caption).foregroundStyle(.secondary) }
                if records.isEmpty { DataStateView(state: .empty, title: "本筛选没有成交", detail: "校准审计不伪装成交，不补过去交易。") }
                ForEach(records) { trade in
                    AccountLedgerTradeCard(account: account, trade: trade)
                }
                ShareLink(item: (["模拟流水 · \(account.name) · \(vm.accountSafety[account.id]?.currency ?? "币种待核对")"] + records.map { "\($0.createdAt.formatted()) · \($0.side) · \($0.name) \($0.shares)股 · 成交额 \($0.amount) · 费用 \($0.fee) · 原因 \($0.reason)" }).joined(separator: "\n")) { Label("导出模拟流水", systemImage: "square.and.arrow.up") }.buttonStyle(PrimaryPageButtonStyle()).disabled(records.isEmpty)
                let adjustments = vm.ledger?.state.audit.filter { $0.contains(account.id.uuidString) } ?? []
                if !adjustments.isEmpty {
                    SpaceCard {
                        Text("独立校准与安全审计（非成交）").font(.headline)
                        ForEach(Array(adjustments.enumerated()), id: \.offset) { _, item in
                            DisclosureGroup(item.hasPrefix("holdingAdjustment") ? "持仓校准（非成交）" : item.hasPrefix("cashAdjustment") ? "现金校准（非成交）" : "安全状态变更") {
                                Text(item).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            } else { DataStateView(state: .empty, title: "账户已不存在", detail: "返回账户列表。") }
        }
    }
}

private struct AccountLedgerTradeCard: View {
    @EnvironmentObject var vm: AppViewModel
    let account: PaperAccount
    let trade: TradeRecord
    var body: some View {
        SpaceCard {
            HStack(alignment: .top) {
                Text("\(PageDateText.beijing(trade.createdAt))（北京时间）").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(trade.side).font(.caption.weight(.semibold)).foregroundStyle(.blue)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(trade.name).font(.headline)
                        Text(trade.code).font(.caption).foregroundStyle(.secondary)
                    }
                    Divider().frame(height: 40)
                    metric("股数", "\(trade.shares)")
                    metric("成交额", vm.accountMoney(trade.amount, account: account))
                    metric("费用", vm.accountMoney(trade.fee, account: account))
                }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(trade.name) · \(trade.code)").font(.headline)
                    LabeledContent("股数", value: "\(trade.shares)")
                    LabeledContent("成交额", value: vm.accountMoney(trade.amount, account: account))
                    LabeledContent("费用", value: vm.accountMoney(trade.fee, account: account))
                }
            }
            DisclosureGroup("价格与来源依据") {
                Text("采用价格 \(String(format: "%.3f", trade.price))；行情来源时间 \(trade.quoteTimeText)")
                Text(trade.sourceText ?? "旧流水未记录来源")
                Text("抓取时间：本流水未独立记录，不用成交时间替代")
                Text(trade.reason)
                Text("原流水只保留费用合计，不补造佣金或印花税分项。")
            }.font(.subheadline)
        }
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
    }
}

struct AccountReviewPage: View {
    @EnvironmentObject var vm: AppViewModel
    let context: AccountPageContext
    @State private var days = 7
    @State private var selectedTrade = ""
    var now = Date()
    var body: some View {
        AppPage(title: "交易复盘") {
            Picker("区间", selection: $days) { Text("周").tag(7); Text("月").tag(30); Text("单笔").tag(-1) }.pickerStyle(.segmented)
            if let account = vm.accounts.first(where: { $0.id == context.accountID }) {
                if days == -1 {
                    Picker("选择流水", selection: $selectedTrade) {
                        Text("请选择一笔原流水").tag("")
                        ForEach(account.trades.sorted { $0.createdAt > $1.createdAt }) { trade in Text("\(trade.createdAt.formatted(date: .abbreviated, time: .shortened)) \(trade.name) \(trade.side)").tag(trade.id.uuidString) }
                    }.pickerStyle(.menu)
                }
                let start = now.addingTimeInterval(-Double(max(0, days)) * 86400)
                let selected = days == -1 ? account.trades.filter { $0.id.uuidString == selectedTrade } : WeeklyLedger.trades(account, from: start, to: now.addingTimeInterval(1))
                let prices = vm.quotes.compactMapValues { QuoteValidation.currentPrice($0) }
                let summary = TradeReview.summaryLines(accounts: [selectedAccount(account, trades: selected)], currentPrices: prices)
                Text("\(account.name) · \(vm.accountSafety[account.id]?.currency ?? "币种待核对")").font(.headline)
                SpaceCard {
                    Label("这期做了什么", systemImage: "doc.text").font(.title3.weight(.semibold))
                    Text("筛选内共\(selected.count)笔实际模拟流水").font(.title3)
                    Text("买入\(selected.filter { $0.side.contains("买") }.count)笔 · 卖出\(selected.filter { $0.side.contains("卖") }.count)笔")
                }
                SpaceCard {
                    Label("模拟结果与费用", systemImage: "chart.bar").font(.title3.weight(.semibold))
                    if let fees = WeeklyLedger.fees(selected) { LabeledContent("本期记录费用", value: vm.accountMoney(fees, account: account)) }
                    Text("没有完整期间成本与绩效基线时，不生成区间收益率或基准差。").font(.subheadline).foregroundStyle(.secondary)
                    DisclosureGroup("按当前有效价做方向对照") { ForEach(summary, id: \.self) { Text($0).font(.subheadline) } }
                }
                SpaceCard {
                    Label("下次复核什么", systemImage: "checkmark.square").font(.title3.weight(.semibold))
                    Text("独立规则偏离审计尚未建立，不能推断偏离次数。复核原流水的来源、时刻、费用和当时规则。")
                    Text("买入后价格变高或卖出后变低只是方向对照，不是策略盈利。").font(.caption).foregroundStyle(.secondary)
                }
                NavigationLink("查看关联流水") { AccountLedgerPage(context: context) }.frame(minHeight: 44)
                ShareLink(item: (["模拟复盘 · \(account.name)", "样本\(selected.count)笔", "费用 \(WeeklyLedger.fees(selected).map { vm.accountMoney($0, account: account) } ?? "未知")", "无独立规则偏离审计，不生成收益率或偏离次数。"] + summary).joined(separator: "\n")) { Label("导出复盘报告", systemImage: "square.and.arrow.up") }.buttonStyle(PrimaryPageButtonStyle()).disabled(selected.isEmpty)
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

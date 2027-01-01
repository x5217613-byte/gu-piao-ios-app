import SwiftUI

struct NewsHubPage: View {
    var body: some View {
        AppPage(title: "消息面") {
            VStack(spacing: 0) {
                ForEach(NewsPage.allCases) { page in
                    NavigationLink { NewsDestinationPage(page: page) } label: {
                        CompactMenuRow(icon: page.icon, title: page.title, subtitle: page.subtitle)
                    }.buttonStyle(.plain).accessibilityIdentifier("news-\(page.rawValue)")
                    if page != NewsPage.allCases.last { Divider() }
                }
            }.padding(.horizontal, 16).padding(.vertical, 4)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }
}

struct NewsDestinationPage: View {
    let page: NewsPage
    @ViewBuilder var body: some View {
        switch page {
        case .announcements: AnnouncementsView()
        case .sentiment: MoodView()
        case .sectors: BoardsView()
        case .billboard: BillboardView()
        case .calendar: CalendarView()
        case .international: IntlView()
        case .flash: FlashNewsView()
        case .analysis: AnalysisSummaryPage()
        case .weekly: WeeklyReviewPage()
        }
    }
}

struct AnalysisSummaryPage: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var marketScope = false
    var body: some View {
        AppPage(title: "分析结论") {
            Picker("范围", selection: $marketScope) {
                Text("个股").tag(false); Text("市场").tag(true)
            }.pickerStyle(.segmented)
            if marketScope {
                SpaceCard {
                    Label("已知事实", systemImage: "checkmark.circle").font(.headline)
                    Text(vm.mood.turnoverYi.map { "两市成交额 \(String(format: "%.0f", $0)) 亿" } ?? "两市成交额资料不足")
                    if let up = vm.mood.upCount, let down = vm.mood.downCount { Text("上涨 \(up) 家 · 下跌 \(down) 家") }
                    PageEvidenceLine(sourceTime: vm.mood.poolDate, fetchedAt: nil)
                }
                SpaceCard {
                    Label("规则依据", systemImage: "book").font(.headline)
                    Text(vm.quotesStale ? "存在数据异常，暂停产生新的市场规则结论。" : (vm.marketNote.isEmpty ? "暂无可用市场规则结论" : vm.marketNote))
                    Text("市场统计并非机构资金流或后续涨跌判断。").font(.subheadline).foregroundStyle(.secondary)
                }
            } else if vm.watchlist.isEmpty {
                DataStateView(state: .empty, title: "尚无自选标的", detail: "添加并核对标的后，可查看已有事实和规则依据。")
            } else {
                ForEach(vm.watchlist) { stock in
                    SpaceCard {
                        Text(stock.name).font(.title3.weight(.semibold))
                        Text("\(stock.displayCode) · \(stock.market.currencyCode)").font(.caption).foregroundStyle(.secondary)
                        Label("已知事实", systemImage: "checkmark.circle").font(.headline)
                        if let q = vm.quotes[stock.id], let price = QuoteValidation.currentPrice(q) {
                            Text("可展示价格 \(String(format: "%.3f", price)) · \(pctText(q.changePct))")
                            PageEvidenceLine(sourceTime: DataFreshness.timeText(q.quoteTime), fetchedAt: q.fetchedAt)
                            Label("规则依据", systemImage: "book").font(.headline)
                            if DataFreshness.canTrigger(q), let signal = vm.signals.first(where: { $0.stock.id == stock.id }) {
                                Text(signal.reason)
                                Text("依据日 \(signal.asOf) · \(signal.rule)").font(.caption).foregroundStyle(.secondary)
                            } else { Text("报价仅可展示或规则资料不足，暂不产生新的规则结论。") }
                        } else { Text("有效报价不足；不拿旧参考或成本补当前事实。") }
                    }
                }
            }
            SpaceCard {
                Label("尚不确定", systemImage: "exclamationmark.circle").font(.headline)
                Text("后续走势、执行价格和市场环境仍不确定。这里只整理已有事实与明示规则，不作预测。")
                if let note = vm.mood.problemNote { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

struct WeeklyReviewPage: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var selectedID: UUID?
    var now = Date()
    init(accountID: UUID? = nil, now: Date = Date()) { _selectedID = State(initialValue: accountID); self.now = now }
    private var interval: DateInterval {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        return DateInterval(start: calendar.date(byAdding: .day, value: -7, to: end)!, end: end)
    }
    var body: some View {
        AppPage(title: "复盘周报") {
            Text("最近7日 · \(PageDateText.beijing(interval.start, includeTime: false)) — \(PageDateText.beijing(now, includeTime: false))（北京时间）")
                .font(.subheadline).foregroundStyle(.secondary)
            if vm.accounts.isEmpty {
                DataStateView(state: .empty, title: "暂无模拟账户", detail: "此处仅汇总真实保留的模拟流水，不生成演示收益。")
            } else {
                Picker("单账户", selection: $selectedID) {
                    Text("请选择账户").tag(Optional<UUID>.none)
                    ForEach(vm.accounts) { account in Text(account.name).tag(Optional(account.id)) }
                }.accessibilityIdentifier("weekly-account-picker")
                if let account = vm.accounts.first(where: { $0.id == selectedID }) {
                    weeklyAccount(account)
                } else { Text("先选择账户，人民币与港币不混算。").foregroundStyle(.secondary) }
            }
            SpaceCard {
                Label("本周研究记录", systemImage: "book").font(.title3.weight(.semibold))
                Text("尚未建立研究活动日志，不能根据打开次数或当前自选猜测本周研究了什么。")
                Text("期初/期末净值与资金流历史不足，收益待建立基线；不画虚构周收益曲线。").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
    @ViewBuilder private func weeklyAccount(_ account: PaperAccount) -> some View {
        let trades = WeeklyLedger.trades(account, from: interval.start, to: interval.end)
        SpaceCard {
            Label("模拟表现与费用", systemImage: "chart.bar").font(.title3.weight(.semibold))
            Text(account.name).font(.title3.weight(.semibold))
            Text(vm.accountSafety[account.id]?.currency ?? "币种待核对")
            LabeledContent("保留的本周成交", value: "\(trades.count) 笔")
            if let fees = WeeklyLedger.fees(trades) { LabeledContent("本周费用", value: vm.accountMoney(fees, account: account)) }
            else { Text("流水费用异常，待核对") }
            Text("费用直接取本账户逐笔流水；校准审计不是成交，未计入成交数或收益。").font(.caption).foregroundStyle(.secondary)
            NavigationLink("查看流水") { AccountLedgerPage(context: AccountPageContext(accountID: account.id)) }
        }
        ShareLink(item: "模拟周报 · \(account.name) · 最近7日\n保留成交 \(trades.count)笔\n费用 \(WeeklyLedger.fees(trades).map { vm.accountMoney($0, account: account) } ?? "未知")\n缺少期初期末净值及资金流基线，不生成收益率；尚无研究活动与规则偏离日志。") { Label("导出周报", systemImage: "square.and.arrow.up") }.buttonStyle(PrimaryPageButtonStyle())
        if trades.isEmpty { DataStateView(state: .empty, title: "本区间没有保留成交", detail: "不以当前信号补造历史交易。") }
        else {
            SpaceCard {
                Label("需要复核的实际记录", systemImage: "checkmark.square").font(.title3.weight(.semibold))
                ForEach(trades.prefix(5)) { trade in
                    Text("\(trade.side) \(trade.name) · \(trade.shares)股 · 费用\(vm.accountMoney(trade.fee, account: account))")
                    Text(trade.reason).font(.caption).foregroundStyle(.secondary)
                }
                Text("尚无独立规则偏离审计，不能编造偏离规则次数。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

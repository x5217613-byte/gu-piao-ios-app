import SwiftUI

struct MoreLandingPage: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var path: [MorePage] = []
    var body: some View {
        NavigationStack(path: $path) {
            AppPage(title: "更多") {
                VStack(spacing: 0) {
                    row(.news, "newspaper", "消息面", "九项资料入口")
                    row(.reminders, "bell", "提醒中心", "待处理提醒与记录")
                    row(.risk, "shield", "持仓与组合风险", "指定账户 · 同币估值")
                    row(.ah, "arrow.left.arrow.right", "AH溢价", "仅配对标的 · 来源时刻核对")
                    row(.alerts, "bell.badge", "价格提醒", "规则管理与创建")
                    row(.backup, "externaldrive", "备份与恢复", "本地文件 · 预览后确认")
                    row(.theme, "paintpalette", "主题与换色", "保留涨跌文字和符号")
                    row(.about, "info.circle", "关于", "版本与使用范围")
                }.padding(.horizontal, 16).padding(.vertical, 4)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .navigationDestination(for: MorePage.self) { destination($0) }
            .onAppear { consumeRoute() }
            .onChange(of: vm.moreRoute) { _ in consumeRoute() }
        }
    }
    private func row(_ page: MorePage, _ icon: String, _ title: String, _ subtitle: String) -> some View {
        NavigationLink(value: page) { CompactMenuRow(icon: icon, title: title, subtitle: subtitle) }.buttonStyle(.plain)
    }
    @ViewBuilder private func destination(_ page: MorePage) -> some View {
        switch page {
        case .news: NewsHubPage()
        case .reminders: RemindersView()
        case .risk: AccountRiskSelectorPage()
        case .ah: AHPairSelectorPage()
        case .backup: BackupView()
        case .theme: ThemePickerView()
        case .alerts: GlobalPriceAlertsPage()
        case .about: AboutPage()
        }
    }
    private func consumeRoute() {
        if let raw = vm.moreRoute, let route = MorePage(rawValue: raw) { path = [route]; vm.moreRoute = nil }
    }
}

struct AccountRiskSelectorPage: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        AppPage(title: "持仓与组合风险") {
            Text("选择一个账户，现金与持仓按该账户币种计算，不混算独立旧持仓清单。").font(.subheadline).foregroundStyle(.secondary)
            ForEach(vm.accounts) { account in
                NavigationLink { AccountRiskReportView(accountID: account.id) } label: { SpaceCard { IconRow(icon: "wallet.pass", title: account.name, sub: vm.accountSafety[account.id]?.currency ?? "币种待核对") } }.buttonStyle(.plain)
            }
            if vm.accounts.isEmpty { DataStateView(state: .empty, title: "没有可读账户", detail: "不会用独立持仓猜测账户现金或归属。") }
        }
    }
}

struct AHPairSelectorPage: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        AppPage(title: "AH溢价") {
            let paired = vm.watchlist.filter { AHPremium.pair(for: $0) != nil }
            if paired.isEmpty { DataStateView(state: .empty, title: "自选中没有已知配对标的", detail: "只使用已有配对表，不猜对应公司，不编汇率。") }
            ForEach(paired) { stock in
                NavigationLink { AppPage(title: "AH对照") { AHPremiumCard(stock: stock) } } label: { SpaceCard { IconRow(icon: "arrow.left.arrow.right", title: stock.name, sub: stock.displayCode) } }.buttonStyle(.plain)
            }
        }
    }
}

struct GlobalPriceAlertsPage: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        AppPage(title: "价格提醒") {
            Menu {
                ForEach(vm.watchlist) { stock in
                    NavigationLink("\(stock.name) · \(stock.displayCode)") { PriceAlertCreationPage(stock: stock) }
                }
            } label: {
                Label("新建价格提醒 · 选择标的", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }.buttonStyle(.borderedProminent).disabled(vm.watchlist.isEmpty)
            PriceAlertsCard(stock: nil)
            SpaceCard {
                Text("创建提醒：选择标的").font(.headline)
                ForEach(vm.watchlist) { stock in
                    NavigationLink { PriceAlertCreationPage(stock: stock) } label: { IconRow(icon: "bell.badge", title: stock.name, sub: stock.displayCode) }.buttonStyle(.plain)
                }
                if vm.watchlist.isEmpty { Text("先添加并核对自选标的。").foregroundStyle(.secondary) }
            }
        }
    }
}

struct AboutPage: View {
    var body: some View {
        AppPage(title: "关于") {
            SpaceCard {
                Text("股票量化").font(.title2.weight(.semibold))
                Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知") · 构建 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知")")
                Text("本人研究试用；延迟数据，许可未确认；仅纸上手动模拟，不连接真实交易账户。")
                Text("数据异常与资料不足按页面分别提示；缺少可靠数据时不生成结论、收益或曲线。").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

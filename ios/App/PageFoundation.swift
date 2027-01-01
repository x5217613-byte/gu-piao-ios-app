import SwiftUI

enum PageDateText {
    static func beijing(_ date: Date, includeTime: Bool = true) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = includeTime ? "yyyy年M月d日 HH:mm" : "yyyy年M月d日"
        return formatter.string(from: date)
    }
}

struct BlueChoice<Value: Hashable>: View {
    let options: [(String, Value)]
    @Binding var selection: Value
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.1) { option in
                Button { selection = option.1 } label: {
                    Text(option.0).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(selection == option.1 ? Color.white : Color.primary)
                        .background(selection == option.1 ? Color.blue : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }.buttonStyle(.plain).accessibilityAddTraits(selection == option.1 ? .isSelected : [])
            }
        }.padding(4).background(Color.blue.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

enum PrimaryTab: Int, CaseIterable, Identifiable {
    case home, watch, backtest, paper, more
    var id: Int { rawValue }
    var title: String { ["首页", "自选", "回测", "模拟", "更多"][rawValue] }
    var icon: String { ["house", "star", "chart.line.uptrend.xyaxis", "wallet.pass", "ellipsis.circle"][rawValue] }
}

struct AccountPageContext: Hashable { let accountID: UUID }
struct StockPageContext: Hashable { let stock: StockRef }
enum MorePage: String, Hashable { case news, reminders, risk, ah, backup, theme, alerts, about }
enum NewsPage: String, CaseIterable, Identifiable, Hashable {
    case announcements, sentiment, sectors, billboard, calendar, international, flash, analysis, weekly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .announcements: return "自选公告"
        case .sentiment: return "资金面与情绪"
        case .sectors: return "板块轮动"
        case .billboard: return "龙虎榜"
        case .calendar: return "重要日历"
        case .international: return "国际市场"
        case .flash: return "财经快讯"
        case .analysis: return "分析结论"
        case .weekly: return "复盘周报"
        }
    }
    var icon: String {
        switch self {
        case .announcements: return "megaphone"
        case .sentiment: return "cylinder"
        case .sectors: return "square.3.layers.3d"
        case .billboard: return "trophy"
        case .calendar: return "calendar"
        case .international: return "globe"
        case .flash: return "bolt"
        case .analysis: return "doc.text.magnifyingglass"
        case .weekly: return "calendar.badge.checkmark"
        }
    }
    var subtitle: String {
        switch self {
        case .announcements: return "事实摘要与原文"
        case .sentiment: return "成交、涨跌家数与融资"
        case .sectors: return "板块变化与数据日期"
        case .billboard: return "已披露交易日与原因"
        case .calendar: return "预计与已公布事项分开"
        case .international: return "市场、币种与来源时间"
        case .flash: return "按原始发布时间查看"
        case .analysis: return "事实、规则与不确定性"
        case .weekly: return "单账户流水与实际费用"
        }
    }
}

struct AppPage<Content: View>: View {
    @AppStorage("appThemeGPT") private var theme = AppTheme.light.rawValue
    let title: String
    let content: Content
    init(title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(AppTheme.current(theme).backgroundTop)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

struct PageEvidenceLine: View {
    let sourceTime: String
    let fetchedAt: Date?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("来源数据时间：\(sourceTime.isEmpty ? "未知" : sourceTime)", systemImage: "clock")
            Text("抓取时间：\(DataFreshness.timeText(fetchedAt))")
        }.font(.caption).foregroundStyle(.secondary)
    }
}

enum WeeklyLedger {
    static func trades(_ account: PaperAccount, from start: Date, to end: Date) -> [TradeRecord] {
        account.trades.filter { $0.createdAt >= start && $0.createdAt < end }.sorted { $0.createdAt > $1.createdAt }
    }
    static func fees(_ trades: [TradeRecord]) -> Double? {
        guard trades.allSatisfy({ $0.fee.isFinite && $0.fee >= 0 }) else { return nil }
        let sum = trades.reduce(0) { $0 + $1.fee }
        return sum.isFinite ? sum : nil
    }
}
enum HealthFacts {
    static func volatilityPct(_ closes: [Double]) -> Double? {
        guard closes.count >= 21, closes.allSatisfy({ $0.isFinite && $0 > 0 }) else { return nil }
        let returns = zip(closes.dropFirst(), closes).map { $0.0 / $0.1 - 1 }
        let mean = returns.reduce(0, +) / Double(returns.count)
        let variance = returns.reduce(0) { $0 + pow($1 - mean, 2) } / Double(returns.count)
        let result = sqrt(variance) * sqrt(252) * 100
        return result.isFinite ? result : nil
    }
}

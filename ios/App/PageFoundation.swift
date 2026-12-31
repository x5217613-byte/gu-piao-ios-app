import SwiftUI

struct AccountPageContext: Hashable { let accountID: UUID }
struct StockPageContext: Hashable { let stock: StockRef }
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
        case .sentiment: return "banknote"
        case .sectors: return "square.grid.2x2"
        case .billboard: return "list.number"
        case .calendar: return "calendar"
        case .international: return "globe"
        case .flash: return "bolt"
        case .analysis: return "doc.text.magnifyingglass"
        case .weekly: return "calendar.badge.clock"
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

import XCTest
import SwiftUI
import UIKit
@testable import GuPiao

private final class DenyFixtureNetwork: URLProtocol {
    static var attempted = 0
    override class func canInit(with request: URLRequest) -> Bool { ["http", "https"].contains(request.url?.scheme ?? "") }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.attempted += 1
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

@MainActor
final class PageRenderingTests: XCTestCase {
    func testCandidatePagesRenderWithVisibleFixtureLabelsAndNoNetwork() throws {
        URLProtocol.registerClass(DenyFixtureNetwork.self)
        defer { URLProtocol.unregisterClass(DenyFixtureNetwork.self) }
        DenyFixtureNetwork.attempted = 0
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("render-ledger-\(UUID().uuidString)")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "test.render.\(UUID().uuidString)"))
        let vm = AppViewModel(stateURL: directory.appendingPathComponent("state.json"), defaults: defaults, allowsNetwork: false)
        let id = UUID(uuidString: "10000000-0000-0000-0000-000000000001")!
        let stock = StockRef(code: "510300", name: "测试夹具ETF", market: .a)
        let second = StockRef(code: "600000", name: "测试夹具证券二", market: .a)
        let third = StockRef(code: "000001", name: "测试夹具旧报价", market: .a)
        let now = Date()
        var record = TradeRecord(accountId: id, code: stock.code, name: stock.name, side: "买入（模拟）", shares: 100,
            price: 10, amount: 1000, fee: 5, cashAfter: 40000, reason: "测试夹具：仅检查视图和原流水展示", quoteTimeText: "测试来源时间")
        record.createdAt = now.addingTimeInterval(-3600)
        XCTAssertTrue(vm.commitLedger { state in
            state.watchlist = [stock, second, third]
            state.priceAlerts = [
                PriceAlert(code: stock.code, name: stock.name, direction: "高于", targetPrice: 11, stateNote: "测试夹具：生效中", repeatMode: "once"),
                PriceAlert(code: second.code, name: second.name, direction: "低于", targetPrice: 0, enabled: false, armed: false, triggerCount: 1, stateNote: "测试夹具：一次提醒已完成", condition: "change", targetChangePct: -2, repeatMode: "once"),
                PriceAlert(code: third.code, name: third.name, direction: "高于", targetPrice: 10, stateNote: "测试夹具：因数据滞后暂停")]
            state.accounts = [PaperAccount(id: id, name: "测试夹具账户", cash: 40000, principal: 100000,
                positions: [Position(code: stock.code, name: stock.name, shares: 6000, cost: 9)], trades: [record])]
            state.safety = [id: AccountSafetyState(market: .a, currency: "CNY", migration: .confirmed, baselineAt: now)]
        })
        var quote = Quote(code: stock.code, name: stock.name, price: 10, changePct: 1, prevClose: 10 / 1.01, volume: 100000,
            quoteTime: now, fetchedAt: now, source: "测试夹具双源", crossNote: "测试夹具：有效展示，不代表真实行情")
        quote.open = 10; quote.high = 10; quote.low = 10
        vm.quotes[stock.id] = quote
        var secondQuote = quote; secondQuote.code = second.code; secondQuote.name = second.name
        secondQuote.price = 12; secondQuote.prevClose = 12 / 1.01; secondQuote.open = 12; secondQuote.high = 12; secondQuote.low = 12
        vm.quotes[second.id] = secondQuote
        var thirdQuote = quote; thirdQuote.code = third.code; thirdQuote.name = third.name; thirdQuote.trusted = false; thirdQuote.currentPriceValid = false
        thirdQuote.quoteTime = now.addingTimeInterval(-1000); thirdQuote.crossNote = "测试夹具：数据滞后，相关模拟暂停"
        vm.quotes[third.id] = thirdQuote
        vm.quoteTime = now; vm.updatedAt = now
        vm.mood.turnoverYi = 1234; vm.mood.upCount = 100; vm.mood.downCount = 90; vm.mood.poolDate = "测试来源日"
        vm.boardsTop = [BoardItem(name: "测试夹具板块", changePct: 1.2)]
        vm.news = [NewsItem(title: "测试夹具快讯，不是真实消息", time: "测试来源时间", source: "测试夹具")]
        vm.calendar = [CalendarItem(date: "测试日期", title: "测试夹具事项", kind: "预计")]
        let context = AccountPageContext(accountID: id), stockContext = StockPageContext(stock: stock)
        let adjustmentRows = [HoldingAdjustmentRow(position: Position(code: stock.code, name: stock.name, shares: 100, cost: 9, market: .a), reviewed: true)]
        let adjustmentPlan = try vm.previewAdjustment(accountID: id, rows: adjustmentRows, cashChoice: "keep", newCash: nil)
        let backup = vm.makeBackup(theme: AppTheme.light.rawValue)
        let restorePlan = try vm.previewRestore(backup, mode: "replace")
        let closes = (0..<200).map { 10 + Double($0) * 0.01 + sin(Double($0) / 10) }
        let cashLines = closes.enumerated().map { i, close in
            KLine(date: BacktestDate.text(BacktestDate.date("2023-01-01").addingTimeInterval(Double(i) * 86400)), close: close)
        }
        let cashParameters = CashBacktestParameters(startDate: cashLines.first!.date, endDate: cashLines.last!.date,
            initialCash: 100000, feeRate: 0.001, slippageRate: 0.0002, lotSize: 100, lotConfirmation: "确定性演示夹具确认单位，不是生产规则认证")
        let cashResult = try CashBacktester.run(lines: cashLines, parameters: cashParameters, strategy: .dualMA)
        let cashWindows = try CashWalkForward.run(lines: cashLines, parameters: cashParameters)
        let pages: [(String, AnyView, PrimaryTab)] = [
            ("01-home", AnyView(HomeView(tab: .constant(0))), .home),
            ("04-watchlist-ocr", AnyView(WatchlistImportView(candidates: [ImportCandidate(code: "600001", name: "测试夹具已核对", reviewed: true), ImportCandidate(code: "002001", name: "测试夹具待核对")])), .watch),
            ("07-announcement-reading", AnyView(AnnouncementReadingPage(item: vm.news[0], stock: stock)), .more),
            ("35-notification-center", AnyView(RemindersView()), .more),
            ("37-ah-premium", AnyView(AppPage(title: "AH溢价") { AHPremiumCard(stock: StockRef(code: "601318", name: "测试夹具配对A股", market: .a)) }), .more),
            ("02-watchlist", AnyView(WatchlistLandingPage()), .watch), ("03-search-add", AnyView(SearchWatchPage(initialQuery: "测试夹具", initialResults: [stock, StockRef(code: "600001", name: "测试夹具待加入一"), StockRef(code: "002001", name: "测试夹具待加入二")], initialSource: "测试夹具搜索结果，不是真实证券检索")), .watch),
            ("05-stock-overview", AnyView(StockDetailView(stock: stock)), .watch),
            ("06-stock-announcements", AnyView(StockDetailView(stock: stock, section: .announcements)), .watch),
            ("08-stock-research", AnyView(StockDetailView(stock: stock, section: .research)), .watch),
            ("09-stock-health", AnyView(StockHealthPage(context: stockContext)), .watch),
            ("10-similar-history", AnyView(SimilarHistoryPage(context: stockContext)), .watch),
            ("11-stock-position-risk", AnyView(StockPositionRiskPage(context: stockContext)), .watch),
            ("12-board-lot", AnyView(BoardLotPage(context: StockPageContext(stock: StockRef(code: "00700", name: "测试夹具港股", market: .hk)))), .watch),
            ("13-backtest-config", AnyView(BacktestView()), .backtest),
            ("14-backtest-results", AnyView(CashBacktestReportPage(result: cashResult, windows: cashWindows, stock: stock, source: "测试夹具生成的确定性历史；非真实行情，不入生产账户")), .backtest),
            ("15-walk-forward", AnyView(CashValidationPage(windows: cashWindows, strategy: .dualMA, stock: stock, source: "确定性演示历史，非真实行情")), .backtest),
            ("16-accounts", AnyView(AccountListPage()), .paper), ("17-account-detail", AnyView(AccountDetailPage(context: context)), .paper),
            ("18-holdings", AnyView(AccountHoldingsPage(context: context)), .paper), ("19-ledger", AnyView(AccountLedgerPage(context: context)), .paper),
            ("20-trade-review", AnyView(AccountReviewPage(context: context, now: now)), .paper),
            ("21-import-source", AnyView(AccountAdjustmentView(accountID: id)), .paper),
            ("22-import-review", AnyView(AccountAdjustmentReviewPage(accountID: id, rows: .constant(adjustmentRows), cashChoice: .constant("keep"), cash: .constant(""), preview: {}, message: { "测试夹具：预览不写入" })), .paper),
            ("23-import-confirm", AnyView(AccountAdjustmentConfirmPage(accountID: id, rows: adjustmentRows, cashChoice: "keep", plan: adjustmentPlan, confirm: {}, cancel: {})), .paper),
            ("40-backup", AnyView(BackupView()), .more),
            ("41-restore-preview", AnyView(RestorePreviewPage(payload: backup, plan: restorePlan, confirm: {}, cancel: {})), .more),
            ("42-theme", AnyView(ThemePickerView()), .more),
            ("24-more", AnyView(MoreLandingPage()), .more), ("25-news-hub", AnyView(NewsHubPage()), .more),
            ("26-watch-announcements", AnyView(AnnouncementsView()), .more), ("27-money-sentiment", AnyView(MoodView()), .more),
            ("28-sector-rotation", AnyView(BoardsView()), .more), ("29-dragon-tiger", AnyView(BillboardView()), .more),
            ("30-calendar", AnyView(CalendarView()), .more), ("31-international", AnyView(IntlView()), .more),
            ("32-financial-flash", AnyView(FlashNewsView()), .more), ("33-analysis-summary", AnyView(AnalysisSummaryPage()), .more),
            ("34-weekly-review", AnyView(WeeklyReviewPage(accountID: id, now: now)), .more),
            ("36-portfolio-risk", AnyView(AccountRiskReportView(accountID: id)), .paper),
            ("38-price-alerts", AnyView(GlobalPriceAlertsPage()), .more),
            ("39-price-alert-create", AnyView(PriceAlertCreationPage(stock: stock, target: "11", repeatMode: "once")), .more),
            ("39-price-alert-change-repeat", AnyView(PriceAlertCreationPage(stock: stock, condition: "change", target: "2", repeatMode: "repeat")), .more)
        ]
        let root = ProcessInfo.processInfo.environment["GUPIAO_RENDER_DIR"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("RenderEvidence")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let oldTheme = UserDefaults.standard.string(forKey: "appThemeGPT")
        let oldAppearance = UserDefaults.standard.string(forKey: "appAppearanceGPT")
        let oldAccent = UserDefaults.standard.string(forKey: "appAccentGPT")
        defer {
            UserDefaults.standard.set(oldTheme, forKey: "appThemeGPT")
            UserDefaults.standard.set(oldAppearance, forKey: "appAppearanceGPT")
            UserDefaults.standard.set(oldAccent, forKey: "appAccentGPT")
        }
        UserDefaults.standard.set("light", forKey: "appAppearanceGPT")
        UserDefaults.standard.set("blue", forKey: "appAccentGPT")
        for (name, view, tab) in pages {
            UserDefaults.standard.set(AppTheme.light.rawValue, forKey: "appThemeGPT")
            try capture(name: name + "--light", view: view, tab: tab, vm: vm, root: root, dark: false, large: false)
        }
        // First-screen images cannot show whether long-page actions clear the tab bar.
        // Render the production scroll view at its bottom in this temporary fixture only.
        let bottomPageIDs: Set<String> = ["01", "04", "14", "15", "17", "20", "22", "23", "33", "34", "38", "41"]
        for (name, view, tab) in pages where bottomPageIDs.contains(String(name.prefix(2))) {
            try capture(name: name + "--bottom", view: view, tab: tab, vm: vm, root: root,
                        dark: false, large: false, scrollToBottom: true)
        }
        // State captures use the same production views and this temporary fixture model only.
        let originalWatch = vm.watchlist, originalQuotes = vm.quotes
        vm.watchlist = []
        try capture(name: "43-empty--light", view: AnyView(WatchlistLandingPage()), tab: .watch, vm: vm, root: root, dark: false, large: false)
        vm.watchlist = originalWatch; vm.quotes = [:]; vm.refreshingQuotes = true
        try capture(name: "44-loading--light", view: AnyView(HomeView(tab: .constant(0))), tab: .home, vm: vm, root: root, dark: false, large: false)
        try capture(name: "44-loading--bottom", view: AnyView(HomeView(tab: .constant(0))), tab: .home, vm: vm, root: root, dark: false, large: false, scrollToBottom: true)
        XCTAssertTrue(vm.refreshingQuotes); XCTAssertTrue(vm.quotes.isEmpty)
        vm.refreshingQuotes = false; vm.quotes = originalQuotes
        vm.mood.problemNote = "测试夹具：本次更新失败；以下为原日期历史参考，不是新数据"
        vm.mood.sourceNote = "测试夹具来源；原数据2026-12-30 15:00；失败尝试2026-12-31 10:00，时刻分开"
        try capture(name: "45-failed-stale--light", view: AnyView(MoodView()), tab: .more, vm: vm, root: root, dark: false, large: false)
        var stale = quote
        stale.quoteTime = now.addingTimeInterval(-11 * 86400); stale.fromCache = true; stale.trusted = false
        stale.crossNote = "测试夹具：数据已过期，相关信号与模拟暂停"; stale.currentPriceValid = false
        vm.quotes[stock.id] = stale
        try capture(name: "46-expired--light", view: AnyView(StockDetailView(stock: stock)), tab: .watch, vm: vm, root: root, dark: false, large: false)
        try capture(name: "46-expired--bottom", view: AnyView(StockDetailView(stock: stock)), tab: .watch, vm: vm, root: root, dark: false, large: false, scrollToBottom: true)
        XCTAssertFalse(DataFreshness.canTrigger(try XCTUnwrap(vm.quotes[stock.id])))
        var conflict = quote
        conflict.trusted = false; conflict.currentPriceValid = false; conflict.crossNote = "测试夹具：双源冲突，不取平均，第三源不裁决"
        conflict.referenceQuotes = [QuoteReference(source: "测试腾讯", price: 10, time: now), QuoteReference(source: "测试新浪", price: 10.2, time: now)]
        vm.quotes[stock.id] = conflict
        try capture(name: "47-conflict--light", view: AnyView(StockDetailView(stock: stock)), tab: .watch, vm: vm, root: root, dark: false, large: false)
        try capture(name: "47-conflict--bottom", view: AnyView(StockDetailView(stock: stock)), tab: .watch, vm: vm, root: root, dark: false, large: false, scrollToBottom: true)
        XCTAssertFalse(DataFreshness.canTrigger(try XCTUnwrap(vm.quotes[stock.id])))
        vm.quotes = originalQuotes
        let pageNames = pages.map { $0.0 } + ["43-empty", "44-loading", "45-failed-stale", "46-expired", "47-conflict"]
        let pageIDs = Set(pageNames.map { String($0.prefix(2)) })
        XCTAssertEqual(pageIDs, Set((1...47).map { String(format: "%02d", $0) }), "47个编号都必须有实际PNG，缺页不得冒充覆盖")
        XCTAssertEqual(Set(pageNames).count, pageNames.count, "同页不同夹具必须使用独立文件名")
        for name in pageNames {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(name + "--light.png").path))
        }
        let manifest = pageNames.sorted().map { $0 + "--light.png" }.joined(separator: "\n")
        try manifest.write(to: root.appendingPathComponent("MANIFEST.txt"), atomically: true, encoding: .utf8)
        UserDefaults.standard.set(AppTheme.obsidian.rawValue, forKey: "appThemeGPT")
        UserDefaults.standard.set("dark", forKey: "appAppearanceGPT")
        try capture(name: "25-news-hub--dark", view: AnyView(NewsHubPage()), tab: .more, vm: vm, root: root, dark: true, large: false)
        UserDefaults.standard.set(AppTheme.light.rawValue, forKey: "appThemeGPT")
        UserDefaults.standard.set("light", forKey: "appAppearanceGPT")
        try capture(name: "25-news-hub--large-type", view: AnyView(NewsHubPage()), tab: .more, vm: vm, root: root, dark: false, large: true)
        try capture(name: "25-news-hub--large-type-bottom", view: AnyView(NewsHubPage()), tab: .more, vm: vm, root: root, dark: false, large: true, scrollToBottom: true)
        try capture(name: "38-price-alert-edit--light", view: AnyView(PriceAlertCreationPage(stock: stock, editing: vm.priceAlerts[0])), tab: .more, vm: vm, root: root, dark: false, large: false)
        try capture(name: "38-price-alert-edit--bottom", view: AnyView(PriceAlertCreationPage(stock: stock, editing: vm.priceAlerts[0])), tab: .more, vm: vm, root: root, dark: false, large: false, scrollToBottom: true)
        // Critical forms retain their real production scroll view at compact width
        // and accessibility text size. These are fixtures, not keyboard interaction tests.
        let compactSize = CGSize(width: 320, height: 568)
        let changeForm = AnyView(PriceAlertCreationPage(stock: stock, condition: "change", target: "2", repeatMode: "repeat"))
        try capture(name: "39-price-alert-change-repeat--small", view: changeForm, tab: .more, vm: vm, root: root,
                    dark: false, large: false, size: compactSize)
        try capture(name: "39-price-alert-change-repeat--small-bottom", view: changeForm, tab: .more, vm: vm, root: root,
                    dark: false, large: false, scrollToBottom: true, size: compactSize)
        for (name, view, tab) in pages where name.hasPrefix("20-") || name.hasPrefix("41-") {
            try capture(name: name + "--large-type-bottom", view: view, tab: tab, vm: vm, root: root,
                        dark: false, large: true, scrollToBottom: true)
        }
        UserDefaults.standard.set(AppTheme.obsidian.rawValue, forKey: "appThemeGPT")
        UserDefaults.standard.set("dark", forKey: "appAppearanceGPT")
        try capture(name: "39-price-alert-change-repeat--dark", view: changeForm, tab: .more, vm: vm, root: root,
                    dark: true, large: false)
        XCTAssertEqual(DenyFixtureNetwork.attempted, 0, "候选截图不得请求真实网络")
        print("RENDER_EVIDENCE \(pages.count + 18 + bottomPageIDs.count) PNGs; test fixture only; no visual acceptance claimed")
    }
    private func capture(name: String, view: AnyView, tab: PrimaryTab, vm: AppViewModel, root: URL, dark: Bool, large: Bool,
                         scrollToBottom: Bool = false, size: CGSize = CGSize(width: 390, height: 844)) throws {
        let oldWindow = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)
        let content = TabView(selection: .constant(tab.rawValue)) {
            ForEach(PrimaryTab.allCases) { item in
                Group {
                    if item == tab {
                        Group {
                            if ["01-", "02-", "04-", "13-", "16-", "24-", "43-", "44-"].contains(where: { name.hasPrefix($0) }) { view }
                            else { NavigationStack { view } }
                        }
                    } else { Color.clear }
                }.tabItem { Label(item.title, systemImage: item.icon) }.tag(item.rawValue)
            }
        }.environmentObject(vm).environment(\.dynamicTypeSize, large ? .accessibility2 : .large)
            .preferredColorScheme(dark ? .dark : .light).tint(.blue)
        let labeled = VStack(spacing: 0) {
            Text("测试夹具 · 演示数据 · 不是真实行情")
                .font(.system(size: 11)).lineLimit(1).padding(.vertical, 5)
                .frame(maxWidth: .infinity).background(Color.yellow.opacity(0.2))
            content
        }
        let controller = UIHostingController(rootView: labeled)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first { window = UIWindow(windowScene: scene) }
        else { window = UIWindow(frame: .zero) }
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = controller; window.makeKeyAndVisible()
        controller.view.frame = window.bounds; controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap { descendants($0) } }
        let tabBar = try XCTUnwrap(descendants(controller.view).compactMap { $0 as? UITabBar }.first, "Production navigation shell must retain a tab bar")
        let tabFrame = tabBar.convert(tabBar.bounds, to: window)
        XCTAssertGreaterThan(tabFrame.height, 0)
        XCTAssertLessThanOrEqual(tabFrame.maxY, window.bounds.maxY + 1, "Tab bar must remain inside screenshot safe bounds: \(name)")
        for bar in descendants(controller.view).compactMap({ $0 as? UINavigationBar }) where !bar.isHidden {
            let frame = bar.convert(bar.bounds, to: window)
            XCTAssertGreaterThanOrEqual(frame.minY, -1, "Navigation must not escape top bounds: \(name)")
        }
        if scrollToBottom {
            func scrollViews(_ view: UIView) -> [UIScrollView] {
                (view as? UIScrollView).map { [$0] } ?? view.subviews.flatMap { scrollViews($0) }
            }
            let scroll = try XCTUnwrap(scrollViews(controller.view).max {
                $0.contentSize.height - $0.bounds.height < $1.contentSize.height - $1.bounds.height
            }, "Bottom evidence requires the production scroll view: \(name)")
            let bottom = max(-scroll.adjustedContentInset.top,
                             scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: bottom), animated: false)
            scroll.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.12))
            XCTAssertEqual(scroll.contentOffset.y, bottom, accuracy: 1, "Bottom must be reached: \(name)")
        }
        let image = UIGraphicsImageRenderer(size: window.bounds.size).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        XCTAssertEqual(image.size.width, size.width)
        XCTAssertEqual(image.size.height, size.height)
        defer { window.isHidden = true; oldWindow?.makeKeyAndVisible() }
        let data = try XCTUnwrap(image.pngData()); XCTAssertGreaterThan(data.count, 1000)
        try data.write(to: root.appendingPathComponent(name + ".png"), options: .atomic)
        let attachment = XCTAttachment(image: image); attachment.name = name + " (test fixture)"; attachment.lifetime = .keepAlways; add(attachment)
    }
}

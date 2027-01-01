import SwiftUI
import Charts
import UIKit

@main
struct GuPiaoApp: App {
    @StateObject private var vm: AppViewModel
    private let isolatedTestHost: Bool
    private let uiTestHost: Bool
    init() {
        let env = ProcessInfo.processInfo.environment
        #if DEBUG
        let uiTesting = env["GUPIAO_UI_TEST_MODE"] == "1"
        #else
        let uiTesting = false
        #endif
        uiTestHost = uiTesting
        let testing = uiTesting || env["GUPIAO_ISOLATED_TEST_HOST"] == "1" || env["XCTestConfigurationFilePath"] != nil || NSClassFromString("XCTestCase") != nil
        isolatedTestHost = testing
        if testing {
            // A UUID supplied by a UI test survives process termination without sharing
            // storage with another test or the normal application ledger.
            let session = uiTesting ? env["GUPIAO_UI_TEST_SESSION"].flatMap(UUID.init(uuidString:)) : nil
            let testID = session?.uuidString ?? UUID().uuidString
            let suite = UserDefaults(suiteName: "test.host.\(testID)")!
            #if DEBUG
            Store.testDefaults = suite
            #endif
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("test-host-\(testID)/state.json")
            let needsSeed = !FileManager.default.fileExists(atPath: url.path)
            let model = AppViewModel(stateURL: url, defaults: suite, allowsNetwork: false)
            #if DEBUG
            if uiTesting {
                UserDefaults.standard.set(AppTheme.light.rawValue, forKey: "appThemeGPT")
                UserDefaults.standard.set("light", forKey: "appAppearanceGPT")
                UserDefaults.standard.set("blue", forKey: "appAccentGPT")
                let stock = StockRef(code: "510300", name: "测试夹具ETF", market: .a)
                if needsSeed {
                _ = model.commitLedger { state in
                    state.watchlist = [stock]
                    state.priceAlerts = [PriceAlert(code: stock.code, name: stock.name, direction: "高于", targetPrice: 11)]
                    do {
                        let account = PaperAccount(name: "测试夹具账户", cash: 40000, principal: 100000)
                        state.accounts = [account]
                        state.safety = [account.id: AccountSafetyState(market: .a, currency: "CNY", migration: .confirmed, baselineAt: Date())]
                    }
                }
                Store.save("backupBeforeImport", model.makeBackup(theme: AppTheme.light.rawValue))
                }
                if let state = env["GUPIAO_UI_TEST_QUOTE_STATE"] {
                    if state == "loading" { model.refreshingQuotes = true }
                    else {
                        let now = Date()
                        var quote = Quote(code: stock.code, name: stock.name, price: 10, changePct: 1,
                            quoteTime: state == "expired" ? now.addingTimeInterval(-11 * 86400) : now,
                            fetchedAt: now, source: "测试夹具双源", crossNote: "测试夹具：数据异常，相关模拟暂停")
                        quote.trusted = false; quote.currentPriceValid = false
                        if state == "expired" { quote.fromCache = true }
                        else {
                            quote.crossNote = "测试夹具：双源冲突，不取平均，第三源不裁决"
                            quote.referenceQuotes = [QuoteReference(source: "测试腾讯", price: 10, time: now), QuoteReference(source: "测试新浪", price: 10.2, time: now)]
                        }
                        precondition(!DataFreshness.canTrigger(quote))
                        model.quotes[stock.id] = quote
                    }
                }
            }
            #endif
            _vm = StateObject(wrappedValue: model)
        } else { _vm = StateObject(wrappedValue: AppViewModel()) }
    }
    var body: some Scene {
        WindowGroup {
            if uiTestHost {
                VStack {
                    Text("测试夹具 · 演示数据 · 不是真实行情")
                    Text("测试修订 \(vm.ledger?.state.revision ?? -1)")
                        .font(.caption2).accessibilityIdentifier("test-ledger-revision")
                    Text(vm.priceAlerts.map { "\($0.id.uuidString)|v\($0.ruleVersion)|\($0.targetPrice)|triggers=\($0.triggerCount)" }.joined(separator: ";"))
                        .font(.caption2).accessibilityIdentifier("test-alert-state")
                    #if DEBUG
                    if ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_LEDGER_CONTROLS"] == "1" {
                        LedgerUITestControls().environmentObject(vm)
                    }
                    #endif
                    ContentView().environmentObject(vm)
                }
            }
            else if isolatedTestHost { Color.clear.accessibilityIdentifier("isolated-test-host") }
            else { ContentView().environmentObject(vm) }
        }
    }
}

/// 换颜色主题：选择存本地，下次打开还是这个颜色
enum AppTheme: String, CaseIterable, Identifiable {
    case navy = "深蓝金"
    case light = "GPT浅色（默认）"
    case emerald = "翡翠绿"
    case obsidian = "曜石黑"
    case purple = "紫夜"
    case crimson = "中国红"
    var id: String { rawValue }
    var accent: Color {
        if let choice = AppAccent(rawValue: UserDefaults.standard.string(forKey: "appAccentGPT") ?? "") { return choice.color }
        switch self {
        case .navy: return Color(red: 0.96, green: 0.71, blue: 0.27)
        case .light: return Color(red: 0.145, green: 0.388, blue: 0.922) // #2563EB
        case .emerald: return Color(red: 0.10, green: 0.85, blue: 0.60)
        case .obsidian: return Color(red: 0.95, green: 0.75, blue: 0.30)
        case .purple: return Color(red: 0.72, green: 0.50, blue: 1.00)
        case .crimson: return Color(red: 0.98, green: 0.35, blue: 0.28)
        }
    }
    var backgroundTop: Color {
        switch self {
        case .navy: return Color(red: 0.05, green: 0.082, blue: 0.149)
        case .light: return Color(red: 0.961, green: 0.969, blue: 0.980) // #F5F7FA
        case .emerald: return Color(red: 0.02, green: 0.16, blue: 0.13)
        case .obsidian: return Color(red: 0.09, green: 0.09, blue: 0.10)
        case .purple: return Color(red: 0.16, green: 0.08, blue: 0.30)
        case .crimson: return Color(red: 0.23, green: 0.04, blue: 0.05)
        }
    }
    var backgroundBottom: Color {
        switch self {
        case .navy: return Color(red: 0.039, green: 0.063, blue: 0.114)
        case .light: return Color(red: 0.961, green: 0.969, blue: 0.980)
        case .emerald: return Color(red: 0.01, green: 0.07, blue: 0.06)
        case .obsidian: return Color(red: 0.00, green: 0.00, blue: 0.00)
        case .purple: return Color(red: 0.07, green: 0.03, blue: 0.16)
        case .crimson: return Color(red: 0.10, green: 0.02, blue: 0.03)
        }
    }
    var scheme: ColorScheme { self == .light ? .light : .dark }
    static func current(_ raw: String) -> AppTheme {
        switch UserDefaults.standard.string(forKey: "appAppearanceGPT") {
        case "light": return .light
        case "dark": return .obsidian
        case "system": return UITraitCollection.current.userInterfaceStyle == .dark ? .obsidian : .light
        default: return AppTheme(rawValue: raw) ?? .light
        }
    }
}

struct ThemeBackground: ViewModifier {
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    func body(content: Content) -> some View {
        let theme = AppTheme.current(raw)
        return content
            .scrollContentBackground(.hidden)
            .background(
                LinearGradient(colors: [theme.backgroundTop, theme.backgroundBottom],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea())
    }
}

extension View {
    func themeBackground() -> some View { modifier(ThemeBackground()) }
}

/// 数据可信：报价腾讯/新浪双源互备交叉验证（价差容忍 max(0.01元, 两源较低价×0.1%) 同空间，不用均价），
/// 东财第三源只诊断不裁决、冲突仍暂停；单源过全校验才可触发，缓存不算一源；
/// 新鲜度分开：交易时段可展示滞后≤15分钟、可触发滞后≤3分钟（3–15分钟只展示）；
/// 时间/停牌/过期口径统一在 QuoteValidation，这里只做界面侧转发。
enum DataFreshness {
    static let sourceName = "腾讯/新浪双源互备交叉验证（价差容忍max(0.01元,较低价×0.1%)；专题新浪/东财，延迟非逐笔，许可未确认）"

    /// 北京时间是否在A股交易时段（周一至周五 9:30-11:30、13:00-15:00；节假日无法离线判断，按工作日近似）
    static func inTradingHours(_ date: Date = Date()) -> Bool {
        QuoteValidation.phase(now: date) == .trading
    }

    /// 行情时间是否已过期到不可展示：展示口径（交易时段日期非今天/滞后>15分钟、
    /// 午休与边缘时段只查日期、非交易时段停在最近收盘不判过期；
    /// 未知/未来>10分钟/过旧>10天任何时段都不可靠）
    static func isStale(quoteTime: Date?, now: Date = Date()) -> Bool {
        QuoteValidation.timeProblem(quoteTime: quoteTime, now: now, use: .display) != nil
    }

    /// 单只行情是否可按新鲜行情展示（交易时段滞后≤15分钟，不代表可触发）
    static func canDisplay(_ quote: Quote?, now: Date = Date()) -> Bool {
        QuoteValidation.canDisplay(quote, now: now)
    }

    /// 单只行情是否可触发信号/模拟成交：合并结论可信且此刻触发口径复检通过
    ///（交易时段滞后须≤3分钟；双源冲突、停牌、缓存留存都会被拦下）
    static func canTrigger(_ quote: Quote?, now: Date = Date()) -> Bool {
        QuoteValidation.canTrigger(quote, now: now)
    }

    /// 不可触发的具体原因（可触发为 nil），含刷新后变旧超过3分钟的情况
    static func triggerProblem(_ quote: Quote?, now: Date = Date()) -> String? {
        QuoteValidation.triggerProblem(quote, now: now)
    }

    /// 市场状态大白话（A/H分开，北京时间工作日近似，节假日无法离线判断）
    static func marketStatusText(market: StockMarket, now: Date = Date()) -> String {
        switch QuoteValidation.phase(now: now, market: market) {
        case .trading: return "\(market.displayName)常规交易时段"
        case .lunch: return "\(market.displayName)常规午休时段"
        case .edge: return "\(market.displayName)常规开/收市附近"
        case .closed: return "\(market.displayName)常规非交易时段"
        }
    }
    static func dateText(now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        f.dateFormat = "M月d日 EEE" // 照稿：12月31日 周四
        return f.string(from: now)
    }
    static func timeText(_ date: Date?) -> String {
        guard let date else { return "未知" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.dateFormat = cal.isDateInToday(date) ? "HH:mm:ss" : "MM-dd HH:mm"
        return f.string(from: date)
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    @Published var watchlist: [StockRef] = [
        StockRef.infer(code: "510300"), StockRef.infer(code: "600519"), StockRef.infer(code: "000001")]
    @Published var accounts: [PaperAccount] = [
        PaperAccount(name: "我的模拟账户", cash: 100_000, principal: 100_000)]
    @Published var quotes: [String: Quote] = [:]
    @Published var indices: [Quote] = []
    @Published var news: [NewsItem] = []
    @Published var updatedAt: Date? = nil        // 最近一次成功抓取时间
    @Published var quoteTime: Date? = nil        // 行情本身截至时间（自选里最旧一条，保守口径）
    @Published var quotesStale: Bool = false     // 有自选过期/未知/双源冲突/停牌/缓存/刷新失败
    @Published var quoteSourceText: String = ""  // 本次实际来源汇总，如「腾讯+新浪双源一致 3只」
    @Published var errorText: String? = nil
    @Published var refreshingQuotes = false
    @Published var marketNote: String = ""
    @Published var signals: [SignalItem] = []
    @Published var reminders: [ReminderItem] = []
    @Published var holdings: [Position] = []  // 真实持仓导入（本地记账）
    @Published var priceAlerts: [PriceAlert] = []
    /// 已确认港股每手股数（键 HK:00700）；没有=未确认，暂停该股模拟成交
    @Published var hkLotSizes: [String: Int] = [:]
    @Published var priceAlertLastCheckedAt: Date? = nil
    @Published var boardsTop: [BoardItem] = []
    @Published var boardsBottom: [BoardItem] = []
    @Published var boardsUpdatedAt: Date? = Store.load("boardsUpdatedAt", nil)
    @Published var billboard: [BillItem] = []
    @Published var billboardUpdatedAt: Date? = Store.load("billboardUpdatedAt", nil)
    @Published var liftUpdatedAt: Date? = Store.load("liftUpdatedAt", nil)
    @Published var mood = MarketMood()
    @Published var moodAttemptedAt: Date? = nil
    @Published var moodFailedAt: Date? = nil
    @Published var moodRetainedFields: Set<String> = []
    @Published var calendar: [CalendarItem] = []
    // 专题页状态：失败保留旧值时如实标注，不把旧值当新数据
    @Published var indicesNote: String? = nil
    @Published var newsNote: String? = nil
    @Published var boardsNote: String? = nil
    @Published var billboardNote: String? = nil
    @Published var calendarNote: String? = nil
    @Published var signalProblem: String? = nil
    @Published var trendByStock: [String: TrendAssessment] = [:]  // 历史相似走势（实验，历史统计）
    private var lastTrendBias: [String: String] =
        Store.load("lastTrendBias", [String: String]())
    @Published var moreRoute: String? = nil   // 首页提醒直达更多子页

    var ledger: LedgerSession?
    let allowsNetwork: Bool
    @Published var accountSafety: [UUID: AccountSafetyState] = [:]
    @Published var ledgerError: String? = nil
    #if DEBUG
    var testLastRestorePlan: LedgerRestorePlan?
    #endif

    init(stateURL: URL? = nil, defaults: UserDefaults = .standard, allowsNetwork: Bool = true) {
        self.allowsNetwork = allowsNetwork
        let url = stateURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GuPiao/private-ledger-v2.json")
        do {
            let session = try LedgerSession(url: url, defaults: defaults, initialAccounts: accounts)
            ledger = session
            publishLedger(session.state)
        } catch {
            // A failed migration must still show decodable original records, read-only.
            // Never use Store.load's fallback here: corrupt data must not create an account.
            accounts = defaults.data(forKey: "accounts").flatMap {
                try? JSONDecoder().decode([PaperAccount].self, from: $0)
            } ?? []
            ledgerError = "账目只读：原数据已保留，迁移/读取失败：\(error.localizedDescription)"
        }
    }

    private func publishLedger(_ state: AccountStatePackage) {
        accounts = state.accounts; accountSafety = state.safety
        priceAlertLastCheckedAt = state.priceAlertLastCheckedAt
        if let theme = state.theme { UserDefaults.standard.set(theme, forKey: "appThemeGPT") }
        if let appearance = state.appearance { UserDefaults.standard.set(appearance, forKey: "appAppearanceGPT") }
        if let accent = state.accent { UserDefaults.standard.set(accent, forKey: "appAccentGPT") }
        watchlist = state.watchlist; holdings = state.holdings
        reminders = state.reminders; priceAlerts = state.priceAlerts
        hkLotSizes = state.lots.filter { $0.value.source != .legacyUnreviewed }
            .mapValues(\.shares)
    }

    @discardableResult
    func commitLedger(requestID: String = UUID().uuidString,
                      change: (inout AccountStatePackage) throws -> Void) -> Bool {
        guard let ledger else { ledgerError = "账目存储不可写；原数据保留"; return false }
        do {
            try ledger.commit(expected: ledger.state.revision, requestID: requestID, change: change)
            publishLedger(ledger.state)
            ledgerError = nil
            return true
        } catch {
            publishLedger(ledger.state)
            ledgerError = "未写入，账目已保留：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func save() -> Bool {
        let w = watchlist, h = holdings, alerts = priceAlerts, notes = reminders
        return commitLedger { state in
            state.watchlist = w; state.holdings = h
            state.priceAlerts = alerts; state.reminders = notes
        }
    }

    func confirmAccount(_ id: UUID, market: StockMarket) -> Bool {
        commitLedger { state in
            guard let account = state.accounts.first(where: { $0.id == id }),
                  account.positions.allSatisfy({ $0.market == market }),
                  account.trades.allSatisfy({ ($0.market == nil || $0.market == market) && StockCodeParser.isValid(code: $0.code, market: market) }) else { throw StateError.invalid }
            var safety = state.safety[id] ?? AccountSafetyState()
            safety.market = market; safety.currency = market.currencyCode
            safety.migration = .confirmed
            safety.baselineAt = safety.baselineAt ?? Date()
            state.safety[id] = safety
            state.audit.append("账户市场币种用户确认：\(id) \(market.currencyCode)")
        }
    }

    func createAccount(name: String) {
        _ = commitLedger { state in
            let account = PaperAccount(name: name, cash: 100000, principal: 100000)
            state.accounts.append(account)
            state.safety[account.id] = AccountSafetyState(baselineAt: Date())
        }
    }
    func deleteAccount(_ id: UUID) {
        _ = commitLedger { state in
            state.archivedSafety[id] = state.safety[id]
            state.accounts.removeAll { $0.id == id }; state.safety.removeValue(forKey: id)
            state.audit.append("用户删除账户：\(id)")
        }
    }
    func confirmedLotSize(for stock: StockRef) -> Int? {
        guard stock.market == .hk, let n = hkLotSizes[stock.id], n > 0 else { return nil }
        return n
    }
    /// 港股每手未确认的暂停原因；A股或已确认返回 nil
    func lotPauseReason(for stock: StockRef) -> String? {
        guard stock.market == .hk, confirmedLotSize(for: stock) == nil else { return nil }
        return MarketRules.lotNote(stock: stock, confirmedLotSize: nil)
    }
    @discardableResult
    func confirmLotSize(stock: StockRef, shares: Int?) -> String {
        guard stock.market == .hk else { return "A股固定100股一手，不用确认" }
        if let shares, shares <= 0 || shares > 1000000 { return "每手股数无效" }
        let ok = commitLedger { state in
            if let shares {
                state.lots[stock.id] = LotConfirmationState(shares: shares, source: .userConfirmed, confirmedAt: Date())
            } else { state.lots.removeValue(forKey: stock.id) }
            state.audit.append("每手用户确认/撤销：\(stock.id)")
        }
        return ok ? (shares == nil ? "已清除确认，模拟成交重新暂停" : "已确认每手\(shares!)股") : (ledgerError ?? "未保存")
    }

    /// 持仓导入落库（用户已逐只核对勾选确认）：重复股票更新股数/成本
    @discardableResult
    func upsertHoldings(_ new: [Position]) -> Bool {
        commitLedger { state in
            for h in new {
                if let i = state.holdings.firstIndex(where: { $0.id == h.id }) { state.holdings[i] = h }
                else { state.holdings.append(h) }
            }
        }
    }

    /// Rule switches resume checks without resetting the trigger latch or completion.
    @discardableResult
    func editPriceAlert(_ original: PriceAlert, replacement: PriceAlert) -> Bool {
        guard replacement.validRule, replacement.stockId == original.stockId, original.ruleVersion < Int.max else { return false }
        return commitLedger { state in
            guard let i = state.priceAlerts.firstIndex(where: { $0.id == original.id }),
                  state.priceAlerts[i].ruleVersion == original.ruleVersion,
                  state.priceAlerts[i].triggerCount == original.triggerCount,
                  state.priceAlerts[i].armed == original.armed,
                  state.priceAlerts[i].enabled == original.enabled else {
                throw StateError.revisionConflict
            }
            let old = state.priceAlerts[i]
            var next = replacement
            next.id = old.id; next.ruleVersion = old.ruleVersion + 1
            next.triggerCount = old.triggerCount; next.lastCheckedAt = nil
            next.expiresAt = old.expiresAt
            // Editing cannot clear completion or manufacture a valid opposite quote.
            next.armed = false
            next.enabled = old.enabled && !(old.repeatMode == "once" && old.triggerCount > 0)
            if old.repeatMode == "once" && old.triggerCount > 0 { next.repeatMode = "once" }
            next.stateNote = "规则已修改，等待有效行情回到阈值另一侧后布防"
            state.priceAlerts[i] = next
            state.audit.append("提醒编辑 \(old.id) v\(old.ruleVersion)→v\(next.ruleVersion)：\(old.thresholdText)→\(next.thresholdText)；保留触发记录")
        }
    }

    @discardableResult
    func setPriceAlertEnabled(_ id: UUID, enabled: Bool) -> Bool {
        commitLedger { state in
            guard let index = state.priceAlerts.firstIndex(where: { $0.id == id }),
                  !(enabled && state.priceAlerts[index].repeatMode == "once" && state.priceAlerts[index].triggerCount > 0) else {
                throw StateError.invalid
            }
            // Enabling resumes checks; only a valid quote crossing back may rearm.
            state.priceAlerts[index].enabled = enabled
        }
    }

    /// 自定义价格提醒评估：行情新鲜且双源校验通过（canTrigger）才触发，
    /// 过期/冲突/时间未知/缓存不触发也不重新布防；触发进提醒中心且不重复。
    func evaluatePriceAlerts(now: Date = Date()) {
        // 仅App前台刷新/检查时评估；后台不保证提醒。每次检查都记时间与原因。
        // Check timestamp is published only after the atomic alert package is written.
        var nextAlerts = priceAlerts
        var nextNotes = reminders
        var changed = false
        for i in nextAlerts.indices {
            var alert = nextAlerts[i]
            guard alert.enabled else { continue }
            alert.lastCheckedAt = now
            if let exp = alert.expiresAt, exp <= now {
                alert.enabled = false
                alert.stateNote = "规则到期：已到设定的到期时间，提醒自动结束；需要的话重新新建"
                nextAlerts[i] = alert; changed = true; continue
            }
            guard let q = quotes[alert.stockId] else {
                alert.stateNote = "数据异常暂停：没拉到行情，本次没检查成；行情恢复后下次前台刷新再查，不用重建规则"
                nextAlerts[i] = alert; changed = true; continue
            }
            if !DataFreshness.canTrigger(q, now: now) {
                alert.stateNote = "数据异常暂停：行情不可触发（\(DataFreshness.triggerProblem(q, now: now) ?? q.crossNote)），本次不提醒；行情恢复后下次前台刷新再查，不用重建规则"
                nextAlerts[i] = alert; changed = true; continue
            }
            let result = PriceAlertEngine.evaluate(
                alert: alert, price: q.price, freshAndTrusted: true, changePct: q.changeKnown ? q.changePct : nil)
            alert = result.alert
            alert.lastCheckedAt = now
            alert.stateNote = PriceAlertEngine.stateNote(alert: alert, price: q.price, changePct: q.changeKnown ? q.changePct : nil)
            nextAlerts[i] = alert; changed = true
            if result.triggered {
                let text = PriceAlertEngine.reminderText(alert: alert, price: q.price, changePct: q.changeKnown ? q.changePct : nil)
                let key = "price-alert:\(alert.id.uuidString):\(alert.triggerCount)"
                let date = QuoteService.beijingDayString(format: "yyyy-MM-dd")
                if ledger?.state.reminderDedupKeys.contains(key) != true && ReminderDedup.shouldAdd(existing: nextNotes, text: text, date: date, dedupKey: key) {
                    nextNotes.insert(ReminderItem(text: text, date: date, dedupKey: key), at: 0)
                }
            }
        }
        if changed { _ = commitLedger { state in
            state.priceAlerts = nextAlerts; state.reminders = Array(nextNotes.prefix(50))
            state.priceAlertLastCheckedAt = now
            state.reminderDedupKeys.formUnion(nextNotes.compactMap(\.dedupKey))
        } }
    }

    /// 数据状态一句话：实际来源、数据截至、抓取时间、是否过期
    var dataStatusText: String {
        let trading = DataFreshness.inTradingHours()
        var parts = ["来源：\(quoteSourceText.isEmpty ? DataFreshness.sourceName : quoteSourceText)"]
        parts.append("数据截至 \(DataFreshness.timeText(quoteTime))")
        parts.append("抓取于 \(DataFreshness.timeText(updatedAt))")
        if quotesStale {
            parts.append("有行情不够新（触发须滞后≤3分钟，展示上限15分钟）/双源冲突/停牌/缓存：暂停新信号和模拟成交")
        } else if trading {
            parts.append("盘中前台约每分钟自动刷新")
        } else {
            parts.append("非交易时段，行情停在最近收盘")
        }
        return parts.joined(separator: " · ")
    }

    /// 全量刷新：报价 + 信号 + 全部专题。盘中每分钟自动刷新只走 quotesOnly，
    /// 不反复打专题/K线接口（限频、省电，也避免把公开接口打到限流）。
    func refresh(quotesOnly: Bool = false) async {
        guard allowsNetwork else { return }
        guard !refreshingQuotes else { return }
        refreshingQuotes = true
        defer { refreshingQuotes = false }
        // 报价范围：自选 + 持仓 + 价格提醒的股票（后两者不在自选也要有现价/能触发）
        var universe = watchlist
        for h in holdings where !universe.contains(where: { $0.id == h.id }) {
            universe.append(StockRef(code: h.code, name: h.name, market: h.market))
        }
        for a in priceAlerts where a.enabled
            && !universe.contains(where: { $0.id == a.stockId }) {
            universe.append(StockRef(code: a.code, name: a.name, market: a.market))
        }
        do {
            let batch = try await QuoteService.quotes(for: universe)
            for q in batch.quotes { quotes[q.id] = q }
            // 本次没拉到的自选：旧行情标缓存留存只供显示，不算一源、不可触发，
            // 不能因为上次可信就继续拿它出信号/成交
            let freshCodes = Set(batch.quotes.map(\.id))
            for stock in universe where !freshCodes.contains(stock.id) {
                if var old = quotes[stock.id], !old.fromCache {
                    old.fromCache = true
                    old.crossNote = "本次未拉到，显示上次缓存（仅供参考，暂停触发）；上次：\(old.source) · \(old.crossNote)"
                    quotes[stock.id] = old
                }
            }
            quoteSourceText = batch.sourceSummary
            // 同步自选名称
            watchlist = watchlist.map { s in
                var s = s
                if let q = quotes[s.id], !q.name.isEmpty { s.name = q.name }
                return s
            }
            updatedAt = Date(); errorText = batch.problemNote
            // 保守口径：以自选里最旧的行情时间为准；缺失/过期/双源冲突/停牌/缓存都算不可靠
            let times = watchlist.compactMap { quotes[$0.id]?.quoteTime }
            quoteTime = times.min()
            quotesStale = watchlist.contains { !DataFreshness.canTrigger(quotes[$0.id]) }
            // 数据冲突/过期进提醒中心：同股票同类型同日只一条（每分钟刷新不刷屏）
            let todayKey = QuoteService.beijingDayString(format: "yyyy-MM-dd")
            for stock in watchlist {
                guard let q = quotes[stock.id] else { continue }
                if q.crossNote.contains("双源冲突") || q.crossNote.contains("双源都不可用") {
                    addReminder("数据冲突：\(stock.name)（\(stock.displayCode)）双源行情不一致，已暂停信号和模拟成交",
                                dedupKey: "data-conflict:\(stock.id):\(todayKey)")
                } else if !DataFreshness.canDisplay(q) {
                    addReminder("数据过期：\(stock.name)（\(stock.displayCode)）行情过期或时间未知，已暂停触发",
                                dedupKey: "data-stale:\(stock.id):\(todayKey)")
                }
            }
            evaluatePriceAlerts()
        } catch {
            // 失败不静默沿用旧值当新数据：全部标缓存只供显示，任何时段都暂停触发
            for code in Array(quotes.keys) {
                if var old = quotes[code], !old.fromCache {
                    old.fromCache = true
                    old.crossNote = "刷新失败，显示上次缓存（仅供参考，暂停触发）；上次：\(old.source) · \(old.crossNote)"
                    quotes[code] = old
                }
            }
            errorText = "行情刷新失败，显示上次缓存（截至 \(DataFreshness.timeText(quoteTime))，仅供参考，暂停新信号和模拟成交）"
            quotesStale = true
        }
        save()
        guard !quotesOnly else { return }
        // 专题逐项失败保留旧值 + 标注，不整页清空、不静默
        if let idx = try? await QuoteService.indices() {
            indices = idx; indicesNote = nil
        } else {
            indicesNote = indices.isEmpty ? "国际市场拉取失败（新浪专题），下拉重试"
                                          : "国际市场本次更新失败（新浪专题），显示上次数据"
        }
        if let freshNews = await QuoteService.fastNews() {
            news = freshNews; newsNote = nil
        } else {
            newsNote = news.isEmpty ? "财经快讯拉取失败（东财专题），下拉重试"
                                    : "财经快讯本次更新失败（东财专题），显示上次数据"
        }
        await updateMarketNote()
        await updateSignals()
        await refreshBoards()
        await refreshBillboard()
        await refreshMood()
        await refreshCalendar()
        save()
    }

    /// 只刷新板块（进板块页/下拉时用）；失败保留旧值并标上次成功日期
    func refreshBoards() async {
        guard allowsNetwork else { return }
        if let b = await QuoteService.boards() {
            boardsTop = b.top; boardsBottom = b.bottom; boardsNote = nil
            boardsUpdatedAt = Date(); Store.save("boardsUpdatedAt", boardsUpdatedAt)
        } else {
            boardsNote = boardsTop.isEmpty
                ? "板块数据拉取失败（新浪专题），下拉重试"
                : "板块本次更新失败（新浪专题），显示上次数据（\(DataFreshness.timeText(boardsUpdatedAt))）"
        }
    }

    /// 只刷新龙虎榜（进龙虎榜页/下拉时用）；失败保留旧值并标上次成功日期
    func refreshBillboard() async {
        guard allowsNetwork else { return }
        if let bb = await QuoteService.billboard() {
            billboard = bb; billboardNote = nil
            billboardUpdatedAt = Date(); Store.save("billboardUpdatedAt", billboardUpdatedAt)
        } else {
            billboardNote = billboard.isEmpty
                ? "龙虎榜拉取失败（东财专题），下拉重试"
                : "龙虎榜本次更新失败（东财专题），显示上次数据（\(DataFreshness.timeText(billboardUpdatedAt))）"
        }
    }

    /// 只刷新重要日历（进日历页/下拉时用）；解禁失败保留上次解禁条目并标日期，
    /// 不把旧解禁冒充新数据，也不整页只剩惯例预计
    func refreshCalendar() async {
        guard allowsNetwork else { return }
        let macro = QuoteService.macroCalendar()
        if let lift = await QuoteService.liftCalendar() {
            calendar = (macro + lift).sorted { $0.date < $1.date }
            calendarNote = nil
            liftUpdatedAt = Date(); Store.save("liftUpdatedAt", liftUpdatedAt)
        } else {
            let oldLift = calendar.filter { $0.kind == "解禁" }
            calendar = (macro + oldLift).sorted { $0.date < $1.date }
            calendarNote = oldLift.isEmpty
                ? "解禁日历拉取失败（东财专题），下面只显示惯例窗口预计，下拉重试"
                : "解禁本次更新失败（东财专题），解禁条目为上次数据（\(DataFreshness.timeText(liftUpdatedAt))），其余为惯例窗口预计"
        }
    }

    /// 只刷新资金面（进资金面页/下拉时用，不必等全量专题）；失败项保留旧值并标注，不整页清空
    func refreshMood() async {
        guard allowsNetwork else { return }
        moodAttemptedAt = Date()
        let fresh = await QuoteService.mood()
        var retained = Set<String>()
        if fresh.turnoverYi == nil && mood.turnoverYi != nil { retained.insert("两市成交额") }
        if fresh.limitUp == nil && mood.limitUp != nil { retained.insert("涨跌停池") }
        if fresh.upCount == nil && mood.upCount != nil { retained.insert("涨跌家数") }
        if fresh.marginYi == nil && mood.marginYi != nil { retained.insert("融资余额") }
        moodRetainedFields = retained
        if fresh.problemNote != nil { moodFailedAt = Date() }
        var merged = fresh
        if merged.turnoverYi == nil { merged.turnoverYi = mood.turnoverYi }
        if merged.limitUp == nil {
            merged.limitUp = mood.limitUp; merged.limitDown = mood.limitDown
            merged.poolDate = mood.poolDate
        }
        if merged.upCount == nil {
            merged.upCount = mood.upCount; merged.downCount = mood.downCount
            merged.flatCount = mood.flatCount
        }
        if merged.marginYi == nil {
            merged.marginYi = mood.marginYi; merged.marginDate = mood.marginDate
        }
        mood = merged
    }

    private func updateMarketNote() async {
        guard let lines = try? await QuoteService.klines(for: .infer(code: "510300"), limit: 80),
              lines.count >= 60 else { return }
        let ma60 = lines.suffix(60).map(\.close).reduce(0, +) / 60
        let last = lines.last!.close
        marketNote = last >= ma60
            ? "大盘偏强：510300 在60日均线之上，策略正常跟随趋势"
            : "大盘偏弱：510300 在60日均线之下，策略会更保守、少开新仓"
    }

    private func updateSignals() async {
        var out: [SignalItem] = []
        var failed: [String] = []
        for stock in watchlist {
            guard let lines = try? await QuoteService.klines(for: stock, limit: 80),
                  lines.count >= 21 else { failed.append(stock.name); continue }
            if true {
                let sig = Backtester.todaySignal(closes: lines.map(\.close))
                // 逐只校验：这只行情滞后>3分钟/双源冲突/停牌/缓存时不触发新信号，要买/要卖降级为不动并说明
                let q = quotes[stock.id]
                let stale = !DataFreshness.canTrigger(q)
                let lotPause = lotPauseReason(for: stock)
                if let lotPause, sig.action != "不动" {
                    addReminder("模拟暂停：\(lotPause)",
                                dedupKey: "hk-lot-unconfirmed:\(stock.id):\(QuoteService.beijingDayString(format: "yyyy-MM-dd"))")
                }
                let blocked = stale || lotPause != nil
                let action = (blocked && sig.action != "不动") ? "不动" : sig.action
                let reason = (blocked && sig.action != "不动")
                    ? "\(lotPause ?? "行情不可触发（\(DataFreshness.triggerProblem(q) ?? "没拉到行情")，截至 \(DataFreshness.timeText(q?.quoteTime))），暂停触发新信号")；原信号：\(sig.reason)"
                    : (lotPause.map { "\($0)；\(sig.reason)" } ?? sig.reason)
                var item = SignalItem(stock: stock, action: action, reason: reason,
                                      asOf: lines.last?.date ?? "")
                if stock.market == .hk {
                    item.limitation = "港股无涨跌停、T+0，波动可能比A股大；均线信号会滞后，震荡市容易反复打脸。只作研究，不是买卖建议。"
                }
                out.append(item)
                // 历史相似走势（实验）：历史类似样本统计；行情过期/冲突/缓存时不给占比
                if let trend = TrendProbability.assess(
                    closes: lines.map(\.close), asOf: lines.last?.date ?? "",
                    blockedReason: TrendProbability.blockReason(quote: q)) {
                    trendByStock[stock.id] = trend
                    // 历史相似走势失效提醒：偏强↔偏弱翻转才提醒，同股票同日同翻转只一条
                    if let prev = lastTrendBias[stock.id], prev != trend.bias,
                       prev != "中性", trend.bias != "中性" {
                        let todayKey = QuoteService.beijingDayString(format: "yyyy-MM-dd")
                        addReminder("历史相似走势失效：\(stock.name)（\(stock.displayCode)）由\(prev)转为\(trend.bias)。\(trend.invalidation)。",
                                    dedupKey: "trend-invalid:\(stock.id):\(todayKey):\(prev)>\(trend.bias)")
                    }
                    lastTrendBias[stock.id] = trend.bias
                    Store.save("lastTrendBias", lastTrendBias)
                }
                if !stale, let q, abs(q.changePct) >= 5 {
                    addReminder("\(stock.name) 今天\(q.changePct >= 0 ? "涨" : "跌")了\(String(format: "%.1f", abs(q.changePct)))%，留意一下")
                }
            }
        }
        // K线全挂时清掉旧信号，不拿过期信号当今天结论；部分挂如实点名
        signals = out
        trendByStock = trendByStock.filter { key, _ in out.contains { $0.stock.id == key } }
        signalProblem = failed.isEmpty ? nil
            : "信号暂算不出：\(failed.joined(separator: "、"))（日K取不到，东财专题），下拉重试"
    }

    /// 提醒去重：带 dedupKey 的同股票同类型同日/同事件只一条，不刷屏；
    /// 不带 key 的按同文同日去重（原口径）。
    func addReminder(_ text: String, dedupKey: String? = nil) {
        let today = QuoteService.beijingDayString(format: "yyyy-MM-dd")
        if let dedupKey, ledger?.state.reminderDedupKeys.contains(dedupKey) == true { return }
        guard ReminderDedup.shouldAdd(existing: reminders, text: text,
                                      date: today, dedupKey: dedupKey) else { return }
        _ = commitLedger { state in
            state.reminders.insert(ReminderItem(text: text, date: today, dedupKey: dedupKey), at: 0)
            state.reminders = Array(state.reminders.prefix(50))
            if let dedupKey { state.reminderDedupKeys.insert(dedupKey) }
        }
    }

    func accountValue(_ a: PaperAccount) -> Double {
        guard accountSafety[a.id]?.migration == .confirmed,
              a.positions.allSatisfy({ QuoteValidation.currentPrice(quotes[$0.id]) != nil }) else { return .nan }
        return a.cash + a.positions.reduce(0) { $0 + Double($1.shares) * (QuoteValidation.currentPrice(quotes[$1.id]) ?? 0) }
    }
    var aggregateAccountValue: Double {
        guard accounts.allSatisfy({ accountSafety[$0.id]?.currency == "CNY" }),
              accounts.allSatisfy({ accountSafety[$0.id]?.migration == .confirmed }) else { return .nan }
        return accounts.reduce(0) { $0 + accountValue($1) }
    }
    var aggregateAccountCash: Double {
        guard aggregateAccountValue.isFinite else { return .nan }
        return accounts.reduce(0) { $0 + $1.cash }
    }
    func accountMoney(_ amount: Double, account: PaperAccount) -> String {
        guard let currency = accountSafety[account.id]?.currency else { return "币种待核对" }
        return currency + " " + moneyText(amount).replacingOccurrences(of: "元", with: "")
    }

    private var lastTradeKey = ""
    private var lastTradeAt: Date? = nil

    /// 模拟费用（与空间纸上交易同口径）：佣金0.025%最低5元 + 过户费0.001%；
    /// 卖出另加印花税0.05%（ETF免）。不含滑点，真实成交未必能以此价成交。
    static func tradeFee(amount: Double, buy: Bool, isETF: Bool) -> Double {
        MarketRules.fee(amount: amount, buy: buy, market: .a, isETF: isETF)
    }
    /// 按市场算费用：港股用统一详细口径逐笔计（见 MarketRules.feeNote），与A股分开
    static func tradeFee(amount: Double, buy: Bool, stock: StockRef) -> Double {
        MarketRules.fee(amount: amount, buy: buy, market: stock.market,
                        isETF: stock.market == .a && QuoteService.isETFCode(stock.code))
    }

    /// 模拟买卖：A股100股一手；港股每手未确认前暂停成交并进提醒（不按100股冒充），
    /// 确认后按确认值成交，港币计价、费用分项逐笔计。逐笔扣费留账。
    /// 这只行情滞后>3分钟/双源冲突/停牌/缓存时不成交（第三源诊断与谁一致都不放行）；每笔留账含来源可追溯。
    func trade(accountId: UUID, stock: StockRef, lots: Int, buy: Bool, now: Date = Date(), requestID: String = UUID().uuidString) -> String {
        guard let ledger else { return "账目只读，暂停模拟成交" }
        guard lots > 0, !requestID.isEmpty else { return "成交数量或请求无效" }
        if ledger.state.processedRequestIDs.contains(requestID) { return "此请求已处理，不重复成交" }
        guard let safety = accountSafety[accountId], safety.canTrade, safety.market == stock.market else { return "账户市场币种待核对或安全暂停，不可成交" }
        if let after = safety.resumeAfter, now < after { return "尚未到恢复基线，暂停模拟成交" }
        var nextAccounts = accounts
        guard let quote = quotes[stock.id], quote.price > 0 else { return "先刷新行情" }
        if !DataFreshness.canTrigger(quote, now: now) {
            _ = commitLedger { state in
                if var safety = state.safety[accountId] {
                    safety.pauseReason = "行情异常：\(stock.id)"
                    safety.pausedAt = safety.pausedAt ?? now
                    state.safety[accountId] = safety
                }
            }
            return "行情不可触发（\(DataFreshness.triggerProblem(quote, now: now) ?? "已过期")，截至 \(DataFreshness.timeText(quote.quoteTime))），暂停模拟成交，先刷新行情"
        }
        if let pause = lotPauseReason(for: stock) {
            addReminder("模拟暂停：\(pause)",
                        dedupKey: "hk-lot-unconfirmed:\(stock.id):\(QuoteService.beijingDayString(format: "yyyy-MM-dd"))")
            return pause
        }
        if !buy && stock.market == .a {
            guard !ledger.state.unknownAcquisition.contains("\(accountId)|\(stock.id)") else { return "导入买入日期未知，暂停卖出" }
            let buys = accounts.first(where: { $0.id == accountId })?.trades.filter {
                $0.code == stock.code && $0.side.contains("买") && ($0.market == nil || $0.market == .a)
            } ?? []
            // Without per-acquisition settlement lots, block the entire position until
            // every recorded buy is old enough; an older buy cannot authorize today's shares.
            guard !buys.isEmpty, buys.allSatisfy({ now.timeIntervalSince($0.createdAt) >= 86400 }) else {
                return "买入日期未知或尚不能证明T+1资格，暂停卖出"
            }
        }
        let price = quote.price
        guard let i = nextAccounts.firstIndex(where: { $0.id == accountId }) else { return "账户不存在" }
        // 防重复点按/重试重复成交：3秒内同一笔直接拦下
        let key = "\(accountId)|\(stock.id)|\(lots)|\(buy)"
        if let at = ledger.state.recentTradeAt[key], now.timeIntervalSince(at) < 3 {
            return "刚成交过同一笔，避免重复扣费，已拦下"
        }
        let unit = confirmedLotSize(for: stock) ?? MarketRules.lotSize(market: stock.market)
        let (shares, overflow) = lots.multipliedReportingOverflow(by: unit)
        guard !overflow, shares > 0 else { return "成交数量超出范围" }
        let amount = Double(shares) * price
        let fee = Self.tradeFee(amount: amount, buy: buy, stock: stock)
        guard amount.isFinite, fee.isFinite, amount > 0, fee >= 0 else { return "成交金额无效" }
        if buy {
            guard nextAccounts[i].cash >= amount + fee else { return "现金不够" }
            nextAccounts[i].cash -= amount + fee
            if let j = nextAccounts[i].positions.firstIndex(where: { $0.id == stock.id }) {
                let p = nextAccounts[i].positions[j]
                guard p.shares <= Int.max - shares else { return "持仓数量超出范围" }
                let total = p.shares + shares
                nextAccounts[i].positions[j].cost = (p.cost * Double(p.shares) + amount) / Double(total)
                nextAccounts[i].positions[j].shares = total
            } else {
                nextAccounts[i].positions.append(Position(code: stock.code, name: stock.name, shares: shares, cost: price, market: stock.market))
            }
        } else {
            guard let j = nextAccounts[i].positions.firstIndex(where: { $0.id == stock.id }),
                  nextAccounts[i].positions[j].shares >= shares else { return "持仓不够" }
            nextAccounts[i].cash += amount - fee
            nextAccounts[i].positions[j].shares -= shares
            if nextAccounts[i].positions[j].shares == 0 { nextAccounts[i].positions.remove(at: j) }
        }
        // 留账：触发原因、采用价格、费用、行情时间、成交后现金，刷新不重复扣费
        nextAccounts[i].trades.insert(TradeRecord(
            accountId: accountId, code: stock.code, name: stock.name,
            side: buy ? "买入（模拟）" : "卖出（模拟）", shares: shares,
            price: price, amount: amount, fee: fee, cashAfter: nextAccounts[i].cash,
            reason: "手动模拟买卖（纸上交易，\(stock.market.displayName)·\(stock.market.currencyCode)，按延迟行情价成交，真实市场未必能以此价成交；\(MarketRules.lotNote(stock: stock, confirmedLotSize: confirmedLotSize(for: stock)))；费用\(currencyText(fee, market: stock.market))\(stock.market == .hk ? "，分项：" + MarketRules.hkFeeBreakdown(amount: amount).summary : "；" + MarketRules.feeNote(market: stock.market))）"
                + (signals.first { $0.stock.id == stock.id }.map { "；当时信号：\($0.action)，\($0.reason)" } ?? "；当时信号未记录"),
            quoteTimeText: DataFreshness.timeText(quote.quoteTime),
            sourceText: "\(quote.source) · \(quote.crossNote)", market: stock.market,
            signalAction: signals.first { $0.stock.id == stock.id }?.action,
            trendBias: trendByStock[stock.id]?.bias,
            trendText: trendByStock[stock.id]?.summaryText), at: 0)
        guard commitLedger(requestID: requestID, change: { state in
            state.accounts = nextAccounts; state.recentTradeAt[key] = now
        }) else { return ledgerError ?? "未成交" }
        return buy ? "已模拟买入 \(shares) 股，费用 \(currencyText(fee, market: stock.market))，已记账"
                   : "已模拟卖出 \(shares) 股，费用 \(currencyText(fee, market: stock.market))，已记账"
    }

    // MARK: 备份导出 / 导入恢复

    func makeBackup(theme: String) -> BackupPayload {
        var snapshot = ledger?.state
        snapshot?.appearance = UserDefaults.standard.string(forKey: "appAppearanceGPT")
        snapshot?.accent = UserDefaults.standard.string(forKey: "appAccentGPT")
        return BackupPayload(version: 2, watchlist: watchlist, accounts: accounts,
                      reminders: reminders, theme: theme,
                      holdings: holdings, priceAlerts: priceAlerts, hkLotSizes: hkLotSizes, ledger: snapshot)
    }

    /// 导入前先把当前数据另存一份，导入错了还能找回来
    @discardableResult
    func applyBackup(_ payload: BackupPayload) -> Bool {
        do { return confirmRestore(try previewRestore(payload, mode: "replace")) }
        catch { ledgerError = "恢复失败，未写入：\(error.localizedDescription)"; return false }
    }

    /// 导入前校验：版本、自选代码、账户不空/不重名。返回 nil 表示可导入。
    static func backupProblem(_ p: BackupPayload) -> String? {
        if p.version == 2 {
            guard let state = p.ledger else { return "v2缺少原子账目包" }
            do { try state.validate() } catch { return "v2账目包损坏" }
            guard Set(state.accounts.map(\.id)) == Set(p.accounts.map(\.id)) else { return "v2账户清单与账目包不一致" }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let accounts = try? encoder.encode(state.accounts),
                  let mirror = try? encoder.encode(p.accounts), accounts == mirror else {
                return "v2外层账户与原子账目内容不一致"
            }
        }
        if p.version != 1 && p.version != 2 { return "备份版本 v\(p.version) 本版还不支持，先更新App" }
        if p.accounts.isEmpty { return "这份备份里没有模拟账户，已拒绝导入，避免把现有账户清掉" }
        if p.watchlist.contains(where: { !StockCodeParser.isValid(code: $0.code, market: $0.market) }) {
            return "这份备份里有不合法的股票代码（A股须6位、港股须5位且带市场），已拒绝导入"
        }
        let ids = p.watchlist.map(\.id)
        if Set(ids).count != ids.count { return "这份备份自选有重复股票（同市场同代码），已拒绝导入" }
        // 持仓代码也要与市场匹配，防串市场
        let badPosition = p.accounts.flatMap(\.positions).contains {
            !StockCodeParser.isValid(code: $0.code, market: $0.market)
        }
        if badPosition { return "这份备份持仓里有不合法的股票代码，已拒绝导入" }
        let names = p.accounts.map(\.name)
        if Set(names).count != names.count { return "这份备份模拟账户有重名，已拒绝导入（先改名再备份）" }
        if p.accounts.contains(where: { $0.cash < 0 || $0.principal <= 0 }) {
            return "这份备份账户现金/本金异常，已拒绝导入"
        }
        // 持仓/价格提醒（可选新字段）：有则校验，非法拒绝；旧备份没有不拦
        if let holdings = p.holdings {
            if holdings.contains(where: {
                !StockCodeParser.isValid(code: $0.code, market: $0.market)
                    || $0.shares <= 0 || $0.cost <= 0
            }) {
                return "这份备份持仓里有不合法的代码/股数/成本价，已拒绝导入"
            }
            let hIds = holdings.map(\.id)
            if Set(hIds).count != hIds.count {
                return "这份备份持仓有重复股票，已拒绝导入"
            }
        }
        if let alerts = p.priceAlerts,
           alerts.contains(where: {
               !StockCodeParser.isValid(code: $0.code, market: $0.market)
                   || !$0.validRule
           }) {
            return "这份备份价格提醒里有不合法的代码/目标价/方向，已拒绝导入"
        }
        if let lots = p.hkLotSizes,
           lots.contains(where: { key, value in
               guard key.hasPrefix("HK:") else { return true }
               let code = String(key.dropFirst(3))
               return !StockCodeParser.isValid(code: code, market: .hk)
                   || value <= 0 || value > 1_000_000
           }) {
            return "这份备份港股每手确认值不合法（须HK:5位代码、股数1到1000000），已拒绝导入"
        }
        return nil
    }
}

// MARK: - 照股票空间的界面：深蓝卡片、金色按键、结论先行

extension AppTheme {
    var surface: Color {
        switch self {
        case .navy: return Color(red: 0.067, green: 0.102, blue: 0.173)
        case .light: return .white
        case .emerald: return Color(red: 0.04, green: 0.14, blue: 0.11)
        case .obsidian: return Color(red: 0.11, green: 0.11, blue: 0.12)
        case .purple: return Color(red: 0.14, green: 0.09, blue: 0.24)
        case .crimson: return Color(red: 0.18, green: 0.06, blue: 0.07)
        }
    }
    var surface2: Color {
        switch self {
        case .navy: return Color(red: 0.086, green: 0.133, blue: 0.227)
        case .light: return Color(red: 0.933, green: 0.949, blue: 0.965) // #EEF2F6
        case .emerald: return Color(red: 0.06, green: 0.20, blue: 0.16)
        case .obsidian: return Color(red: 0.16, green: 0.16, blue: 0.17)
        case .purple: return Color(red: 0.20, green: 0.13, blue: 0.33)
        case .crimson: return Color(red: 0.25, green: 0.08, blue: 0.09)
        }
    }
    var border: Color {
        switch self {
        case .navy: return Color(red: 0.133, green: 0.20, blue: 0.329)
        case .light: return Color(red: 0.875, green: 0.898, blue: 0.929) // #DFE5ED
        case .emerald: return Color(red: 0.10, green: 0.32, blue: 0.25)
        case .obsidian: return Color(red: 0.25, green: 0.25, blue: 0.27)
        case .purple: return Color(red: 0.30, green: 0.20, blue: 0.48)
        case .crimson: return Color(red: 0.38, green: 0.14, blue: 0.15)
        }
    }
    var dim: Color {
        self == .light ? Color(red: 0.322, green: 0.380, blue: 0.455) // #526174
                       : Color(red: 0.66, green: 0.74, blue: 0.85)
    }
    var onAccent: Color { self == .light ? .white : Color(red: 0.10, green: 0.07, blue: 0.02) }
    var up: Color { self == .light ? Color(red: 0.706, green: 0.137, blue: 0.196) : Color(red: 1.0, green: 0.54, blue: 0.58) } // #B42332/#FF8A95
    var down: Color { self == .light ? Color(red: 0.031, green: 0.498, blue: 0.357) : Color(red: 0.37, green: 0.88, blue: 0.68) } // #087F5B/#5EE0AD
    var warningText: Color { self == .light ? Color(red: 0.541, green: 0.318, blue: 0) : Color(red: 1, green: 0.816, blue: 0.502) }
    var warningBg: Color { self == .light ? Color(red: 1, green: 0.957, blue: 0.863) : Color(red: 0.20, green: 0.153, blue: 0.055) }
    var infoText: Color { self == .light ? Color(red: 0.090, green: 0.290, blue: 0.612) : Color(red: 0.714, green: 0.816, blue: 1) }
    var infoBg: Color { self == .light ? Color(red: 0.918, green: 0.949, blue: 1) : Color(red: 0.082, green: 0.165, blue: 0.282) }
    var primaryText: Color { self == .light ? Color(red: 0.078, green: 0.129, blue: 0.239) : Color(red: 0.910, green: 0.933, blue: 0.973) }
}

func pctText(_ v: Double) -> String { v.isFinite ? String(format: "%+.2f%%", v) : "待建立基线" }
func moneyText(_ v: Double) -> String {
    guard v.isFinite else { return "待有效估值/基线" }
    let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 0
    return (f.string(from: NSNumber(value: v)) ?? String(format: "%.0f", v)) + "元"
}
/// 按市场币种显示金额：A股元、港股港元，不混标
func currencyText(_ v: Double, market: StockMarket) -> String {
    let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 0
    return (f.string(from: NSNumber(value: v)) ?? String(format: "%.0f", v)) + market.currencyName
}

/// GPT UI规格v1令牌（照稿）：留白20/卡片圆角16内边距16/卡间距16/按钮48
/// 标题24/章节20（稿面卡题）/正文16/次级14/元数据13/关键数字32/价格24/行高64-72
enum UIStyle {
    static let pagePadding: CGFloat = 20
    static let cardRadius: CGFloat = 16
    static let cardPadding: CGFloat = 16
    static let cardSpacing: CGFloat = 16
    static let buttonHeight: CGFloat = 48
    static let rowMinHeight: CGFloat = 64
    static let quoteRowMinHeight: CGFloat = 72
    static let bodyFont = Font.body
    static let bodySemibold = Font.body.weight(.semibold)
    static let sectionFont = Font.title3.weight(.semibold)
    static let titleFont = Font.title2.weight(.semibold)
    static let keyNumberFont = Font.largeTitle.weight(.semibold).monospacedDigit()
    static let priceFont = Font.title2.weight(.semibold).monospacedDigit()
    static let secondaryFont = Font.subheadline
    static let metaFont = Font.caption
}
extension Color {
    /// 警告色随当前主题（默认GPT浅色 #8A5100）
    static var warningGPT: Color {
        AppTheme.current(UserDefaults.standard.string(forKey: "appThemeGPT") ?? AppTheme.light.rawValue).warningText
    }
}
extension AppTheme {
    /// 涨红跌绿、零中性（涨跌文字总带正负号，见 pctText）
    func changeColor(_ v: Double) -> Color { v > 0 ? up : (v < 0 ? down : dim) }
}

struct SpaceCard<Content: View>: View {
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    var goldBorder = false
    var compact = false
    @ViewBuilder var content: Content
    var body: some View {
        let t = AppTheme.current(raw)
        VStack(alignment: .leading, spacing: compact ? 6 : 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(compact ? 12 : UIStyle.cardPadding)
            .background(t.surface)
            .foregroundStyle(t.primaryText)
            .clipShape(RoundedRectangle(cornerRadius: UIStyle.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: UIStyle.cardRadius)
                .strokeBorder(goldBorder ? t.accent.opacity(0.7) : t.border, lineWidth: 1))
    }
}

struct CardTitle: View {
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    let title: String
    var sub: String? = nil
    var trailing: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        let t = AppTheme.current(raw)
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(UIStyle.sectionFont)
                    .fixedSize(horizontal: false, vertical: true)
                if let sub { Text(sub).font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                    .fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
            if let trailing, let action {
                Button(action: action) {
                    Text(trailing).font(UIStyle.secondaryFont.weight(.medium))
                        .foregroundStyle(t.accent)
                        .frame(minHeight: 44)
                }
            }
        }
    }
}

/// GPT稿图标行：左图标｜竖分隔｜一句结论＋一行次级说明｜›，行高≥64，不套盒子
struct IconRow: View {
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    let icon: String
    let title: String
    var sub: String? = nil
    var badge: String? = nil
    var warning = false
    var chevron = true
    var body: some View {
        let t = AppTheme.current(raw)
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(warning ? t.warningText : t.primaryText)
                .frame(width: 28)
            Rectangle().fill(warning ? t.warningText.opacity(0.45) : t.border)
                .frame(width: 1, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(UIStyle.bodySemibold)
                        .foregroundStyle(warning ? t.warningText : t.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let badge {
                        Text(badge).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(t.accent)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .overlay(Capsule().strokeBorder(t.accent.opacity(0.55)))
                    }
                }
                if let sub {
                    Text(sub).font(UIStyle.secondaryFont)
                        .foregroundStyle(warning ? t.warningText.opacity(0.85) : t.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(t.dim)
            }
        }
        .frame(maxWidth: .infinity, minHeight: UIStyle.rowMinHeight, alignment: .leading)
        .padding(.horizontal, warning ? 12 : 0)
        .background(warning ? t.warningBg : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

/// 涨跌胶囊（稿面：浅红/浅绿底＋带正负号）
struct ChangePill: View {
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    let pct: Double
    var body: some View {
        let t = AppTheme.current(raw)
        Text(pctText(pct))
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(t.changeColor(pct))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(t.changeColor(pct).opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct Disclaimer: View {
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    var body: some View {
        Text("本人研究试用、延迟数据，许可未确认/未获书面授权，不声称已授权。仅供研究学习，不构成投资建议；不连真实账户、不自动下单，非实时逐笔。")
            .font(UIStyle.metaFont).lineSpacing(4)
            .foregroundStyle(AppTheme.current(raw).dim)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PageScroll<Content: View>: View {
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: UIStyle.cardSpacing) {
                content
                Disclaimer().padding(.top, 8)
            }
            .font(UIStyle.bodyFont)
            .foregroundStyle(AppTheme.current(raw).primaryText)
            .padding(.horizontal, UIStyle.pagePadding).padding(.top, 16).padding(.bottom, 32)
        }
        .themeBackground()
    }
}

struct ContentView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var tab = 0
    var body: some View {
        let theme = AppTheme.current(raw)
        TabView(selection: $tab) {
            HomeView(tab: $tab).tabItem { Label("首页", systemImage: "house") }.tag(0)
            WatchlistLandingPage().tabItem { Label("自选", systemImage: "star") }.tag(1)
            BacktestView().tabItem { Label("回测", systemImage: "chart.line.uptrend.xyaxis") }.tag(2)
            AccountListPage().tabItem { Label("模拟", systemImage: "wallet.pass") }.tag(3)
            MoreLandingPage().tabItem { Label("更多", systemImage: "ellipsis.circle") }.tag(4)
                .badge(vm.reminders.filter { !$0.read }.count)
        }
        .tint(theme.accent)
        .preferredColorScheme(UserDefaults.standard.string(forKey: "appAppearanceGPT") == "system" ? nil : theme.scheme)
    }
}

// MARK: 首页

struct HomeView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @Binding var tab: Int
    @State private var showDigestDetail = false
    @State private var refreshing = false
    @State private var glanceMarket: StockMarket = .a
    var body: some View {
        let t = AppTheme.current(raw)
        let digest = digestInput
        let headlines = vm.refreshingQuotes && vm.quotes.isEmpty ? [] : TodayDigest.headlines(digest)
        let glance = Array(vm.watchlist.filter { $0.market == glanceMarket }.prefix(2))
        NavigationStack {
            PageScroll {
                // 顶部照稿：日期大字 + 市场状态胶囊 + 行情时间，无空标题
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Text(DataFreshness.dateText())
                            .font(.system(size: 22, weight: .bold))
                        Text(DataFreshness.marketStatusText(market: glanceMarket))
                            .font(UIStyle.secondaryFont.weight(.medium))
                            .foregroundStyle(t.infoText)
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(t.infoBg).clipShape(Capsule())
                        Spacer()
                    }
                    Text(vm.refreshingQuotes && vm.quotes.isEmpty ? "正在获取行情时间…" : "来源时间 \(DataFreshness.timeText(vm.quoteTime)) · 最近抓取 \(DataFreshness.timeText(vm.updatedAt))")
                        .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                    Text("仅按工作日时段近似；节假日安排尚未核对。").font(.caption).foregroundStyle(t.dim)
                }
                .padding(.top, 4)

                // 第一卡 今日要点：图标行，最多3条，异常警告底
                SpaceCard {
                    Text("今日要点").font(UIStyle.sectionFont)
                    VStack(spacing: 0) {
                        ForEach(Array(headlines.enumerated()), id: \.element.id) { i, h in
                            if i > 0 { Divider().overlay(t.border) }
                            Button { showDigestDetail = true } label: {
                                DigestSummaryRow(title: h.text,
                                    subtitle: [h.limitation, h.timeText].compactMap { $0 }.joined(separator: " · "), warning: h.isAbnormal)
                            }.buttonStyle(.plain)
                        }
                        if headlines.isEmpty {
                            IconRow(icon: vm.refreshingQuotes ? "clock" : "checkmark.circle", title: vm.refreshingQuotes ? "正在获取今日资料" : "今天没有待处理事项",
                                    sub: vm.refreshingQuotes ? "正在更新，请稍候；未取得数据不填数值" : "行情截至 \(DataFreshness.timeText(vm.quoteTime))", chevron: false)
                        }
                    }
                    if vm.reminders.contains(where: { !$0.read }) {
                        Divider().overlay(t.border)
                        Button { vm.moreRoute = "reminders"; tab = 4 } label: {
                            IconRow(icon: "bell", title: "提醒中心",
                                    sub: "\(vm.reminders.filter { !$0.read }.count) 条未读")
                        }.buttonStyle(.plain)
                    }
                    Divider().overlay(t.border)
                    Button { showDigestDetail.toggle() } label: {
                        HStack { Label(showDigestDetail ? "收起依据" : "查看依据", systemImage: "list.bullet.rectangle"); Spacer(); Image(systemName: "chevron.right") }
                            .font(.subheadline).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                    if showDigestDetail {
                        ForEach(TodayDigest.sections(digest)) { section in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(section.title).font(UIStyle.bodySemibold)
                                ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in
                                    Text(line).font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }

                // 第二卡 自选速览：标题+A/H分段同行，价格大字+涨跌胶囊
                SpaceCard {
                    HStack(spacing: 12) {
                        Text("自选速览").font(UIStyle.sectionFont)
                        Spacer()
                        Picker("市场", selection: $glanceMarket) {
                            Text("A股").tag(StockMarket.a)
                            Text("港股").tag(StockMarket.hk)
                        }.pickerStyle(.segmented).frame(width: 168)
                    }
                    if glance.isEmpty {
                        IconRow(icon: "star", title: "还没有\(glanceMarket.displayName)自选",
                                sub: "去自选页搜名称或代码添加", chevron: false)
                        Button("添加自选") { tab = 1 }
                            .font(UIStyle.bodySemibold).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: UIStyle.buttonHeight)
                            .background(t.accent).clipShape(RoundedRectangle(cornerRadius: 12))
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(glance.enumerated()), id: \.element.id) { i, stock in
                                if i > 0 { Divider().overlay(t.border) }
                                NavigationLink { StockDetailView(stock: stock) } label: {
                                    QuoteRow(stock: stock)
                                }.buttonStyle(.plain)
                            }
                        }
                        HStack(spacing: 6) {
                            if vm.refreshingQuotes && vm.quotes.isEmpty { ProgressView(); Text("正在更新，请稍候").font(UIStyle.secondaryFont).foregroundStyle(t.dim) }
                            else {
                            Image(systemName: vm.quotesStale ? "exclamationmark.circle" : "checkmark.circle")
                                .foregroundStyle(vm.quotesStale ? t.warningText : t.dim)
                            Text(vm.quotesStale ? "有行情不够新，相关信号和模拟已暂停"
                                 : "报价截至 \(DataFreshness.timeText(vm.quoteTime)) · \(vm.quoteSourceText.isEmpty ? "双源校验" : vm.quoteSourceText)")
                                .font(UIStyle.secondaryFont)
                                .foregroundStyle(vm.quotesStale ? t.warningText : t.dim)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                // 第三卡 模拟账户：总资产大数字 + 每户一行
                SpaceCard {
                    CardTitle(title: "模拟账户", sub: "纸上交易", trailing: "全部账户 ›") { tab = 3 }
                    if vm.accounts.isEmpty {
                        IconRow(icon: "chart.bar", title: "还没有模拟账户",
                                sub: "去模拟页新建一个跑几周", chevron: false)
                    } else {
                        Text("CNY与HKD逐户列示；期间绩效待建立基线").font(.caption).foregroundStyle(t.dim)
                        Divider().overlay(t.border)
                        VStack(spacing: 0) {
                            ForEach(Array(vm.accounts.enumerated()), id: \.element.id) { i, a in
                                let v = vm.accountValue(a)
                                if i > 0 { Divider().overlay(t.border) }
                                Button { tab = 3 } label: {
                                    HStack(spacing: 12) {
                                        Text("#\(i + 1)").font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(t.accent)
                                            .frame(width: 30, height: 30)
                                            .background(t.accent.opacity(0.12)).clipShape(Circle())
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(a.name).font(UIStyle.bodySemibold)
                                                .fixedSize(horizontal: false, vertical: true)
                                            Text(a.positions.isEmpty ? "空仓" : "持有 \(a.positions.map { "\($0.name) \($0.shares)股" }.joined(separator: "、"))")
                                                .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 8)
                                        VStack(alignment: .trailing, spacing: 2) {
                                            if vm.refreshingQuotes && !a.positions.isEmpty && !v.isFinite {
                                                RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)).frame(width: 110, height: 22).accessibilityLabel("正在获取账户估值")
                                            } else { Text(vm.accountMoney(v, account: a)).font(.system(size: 17, weight: .semibold).monospacedDigit()) }
                                        }
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(t.dim)
                                    }
                                    .frame(minHeight: UIStyle.rowMinHeight)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }

                Button {
                    refreshing = true
                    Task { await vm.refresh(); refreshing = false }
                } label: {
                    HStack(spacing: 8) {
                        if refreshing { ProgressView().tint(.white) }
                        Text(refreshing ? "刷新中…" : "刷新行情").font(UIStyle.bodySemibold)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: UIStyle.buttonHeight)
                    .background(t.accent).clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(refreshing || vm.refreshingQuotes)
                if vm.errorText != nil {
                    Text("刷新失败，上面是上次数据；点刷新行情重试。")
                        .font(UIStyle.secondaryFont).foregroundStyle(t.warningText)
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await vm.refresh() }
            .task {
                guard vm.allowsNetwork else { return }
                await vm.refresh()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    await vm.refresh(quotesOnly: true)
                }
            }
        }
    }

    /// 今日要点组装输入：只用已有数据，缺项由 TodayDigest 如实标注暂取不到
    private var digestInput: TodayDigestInput {
        let total = vm.aggregateAccountValue
        let principal = vm.accounts.reduce(0) { $0 + $1.principal }
        let pnl = Double.nan
        var input = TodayDigestInput()
        input.marketNote = vm.marketNote
        if let q = vm.quotes["A:510300"], DataFreshness.canDisplay(q) {
            input.index510300Text = "510300 现价 \(String(format: "%.3f", q.price))（\(pctText(q.changePct))，延迟行情，截至 \(DataFreshness.timeText(q.quoteTime))）。"
        }
        input.turnoverYi = vm.mood.turnoverYi
        input.upCount = vm.mood.upCount
        input.downCount = vm.mood.downCount
        input.flatCount = vm.mood.flatCount
        input.limitUp = vm.mood.limitUp
        input.limitDown = vm.mood.limitDown
        input.poolDate = vm.mood.poolDate
        input.marginYi = vm.mood.marginYi
        input.marginDate = vm.mood.marginDate
        input.moodProblem = vm.mood.problemNote
        input.topBoards = vm.boardsTop
        input.boardsNote = vm.boardsNote
        input.indices = vm.indices
        input.indicesNote = vm.indicesNote
        input.signals = vm.signals.map { sig in
            let q = vm.quotes[sig.stock.id]
            return DigestSignalLine(
                name: sig.stock.name, displayCode: sig.stock.displayCode,
                marketBadge: sig.stock.market.badge, action: sig.action,
                reason: sig.reason,
                priceText: q.map { "\(String(format: $0.price < 10 ? "%.3f" : "%.2f", $0.price))\(sig.stock.market.currencyName)" } ?? "暂无",
                trendText: vm.trendByStock[sig.stock.id]?.summaryText ?? "")
        }
        input.signalProblem = vm.signalProblem
        input.accounts = vm.accounts.map { a in
            let v = vm.accountValue(a); let p = Double.nan
            return DigestAccountLine(
                name: a.name, valueText: moneyText(v),
                pnlText: "绩效待建立基线；校准前区间不可比",
                positionsText: a.positions.isEmpty ? "空仓"
                    : "持有 " + a.positions.map { "\($0.name)（\($0.market.badge)）\($0.shares)股" }.joined(separator: "、"))
        }
        input.totalPnlText = vm.accounts.isEmpty ? ""
            : "参考总值 \(moneyText(total))；绩效待建立基线，校准前区间不可比"
        input.unreadReminders = vm.reminders.filter { !$0.read }.map(\.text)
        let today = QuoteService.beijingDayString(format: "yyyy-MM-dd")
        input.nextEvents = vm.calendar.filter { $0.date >= today }
        input.calendarNote = vm.calendarNote
        input.sourceText = vm.quoteSourceText.isEmpty ? DataFreshness.sourceName : vm.quoteSourceText
        input.quoteTimeText = DataFreshness.timeText(vm.quoteTime)
        input.fetchedText = DataFreshness.timeText(vm.updatedAt)
        if let e = vm.errorText { input.abnormalNotes = [e] }
        input.staleNote = vm.quotesStale
            ? "有行情不够新（触发须滞后≤3分钟、展示上限15分钟）/双源冲突/停牌/缓存：暂停新信号和模拟成交。" : nil
        return input
    }

}

struct SignalRow: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    let sig: SignalItem
    @State private var expanded = false
    var body: some View {
        let t = AppTheme.current(raw)
        let chip = sig.action == "要买" ? "买入" : (sig.action == "要卖" ? "卖出" : "空仓")
        let chipColor = sig.action == "要买" ? t.up : (sig.action == "要卖" ? t.down : t.dim)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(chip).font(.system(size: 14, weight: .bold)).foregroundStyle(chipColor)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(chipColor.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(sig.stock.name).font(.system(size: 17, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(sig.stock.displayCode) · \(sig.stock.market.badge)")
                        .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                }
                Spacer(minLength: 8)
                if let q = vm.quotes[sig.stock.id], DataFreshness.canDisplay(q) {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(String(format: q.price < 10 ? "%.3f" : "%.2f", q.price))
                            .font(.system(size: 20, weight: .semibold).monospacedDigit())
                        ChangePill(pct: q.changePct)
                    }
                }
            }
            Text(sig.reason).font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Button(expanded ? "收起" : "为什么是这个信号 ›") { expanded.toggle() }
                .font(UIStyle.secondaryFont.weight(.medium)).foregroundStyle(t.accent)
                .frame(minHeight: 36)
            if expanded {
                Text("规则：\(sig.rule)\(sig.asOf.isEmpty ? "" : " · 依据K线截至 \(sig.asOf)")")
                    .font(UIStyle.metaFont).foregroundStyle(t.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sig.limitation).font(UIStyle.metaFont).foregroundStyle(t.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: UIStyle.quoteRowMinHeight)
    }
}

/// 盈亏展示板：合计大数字 + 每户图标行（分隔线，不套盒子）
struct PnlBoard: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    var showTotal = true
    var body: some View {
        let t = AppTheme.current(raw)
        let total = vm.aggregateAccountValue
        let principal = vm.accounts.reduce(0) { $0 + $1.principal }
        let pnl = Double.nan
        VStack(alignment: .leading, spacing: 0) {
            if showTotal {
                VStack(alignment: .leading, spacing: 4) {
                    Text("总资产（参考估值）").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                    Text("¥\(moneyText(total).replacingOccurrences(of: "元", with: ""))")
                        .font(UIStyle.keyNumberFont)
                    Text("绩效待建立基线；校准前区间不可比")
                        .font(UIStyle.bodySemibold).foregroundStyle(t.changeColor(pnl))
                }
                .padding(.bottom, 8)
            }
            ForEach(Array(vm.accounts.enumerated()), id: \.element.id) { i, a in
                let v = vm.accountValue(a); let p = Double.nan
                if i > 0 { Divider().overlay(t.border) }
                HStack(spacing: 12) {
                    Text("#\(i + 1)").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(t.accent)
                        .frame(width: 30, height: 30)
                        .background(t.accent.opacity(0.12)).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name).font(UIStyle.bodySemibold)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(a.positions.isEmpty ? "空仓" : "持有 " + a.positions.map { "\($0.name) \($0.shares)股" }.joined(separator: "、"))
                            .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(moneyText(v)).font(.system(size: 17, weight: .semibold).monospacedDigit())
                        Text("绩效待建立基线；校准前区间不可比")
                            .font(UIStyle.secondaryFont).foregroundStyle(t.changeColor(p))
                    }
                }
                .frame(minHeight: UIStyle.rowMinHeight)
            }
        }
    }
}

struct QuoteRow: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    let stock: StockRef
    var body: some View {
        let t = AppTheme.current(raw)
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(stock.name).font(.system(size: 17, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(stock.market.badge) · \(stock.displayCode)")
                    .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                if stock.market == .hk, vm.confirmedLotSize(for: stock) == nil {
                    Text("交易单位待核实，模拟暂停")
                        .font(UIStyle.metaFont).foregroundStyle(t.warningText)
                } else if let q = vm.quotes[stock.id], !q.trusted {
                    Text("\(q.crossNote) · 截至\(DataFreshness.timeText(q.quoteTime))")
                        .font(UIStyle.metaFont).foregroundStyle(t.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let q = vm.quotes[stock.id], DataFreshness.canDisplay(q) {
                Text(String(format: q.price < 10 ? "%.3f" : "%.2f", q.price))
                    .font(UIStyle.priceFont)
                    .lineLimit(1).minimumScaleFactor(0.75)
                ChangePill(pct: q.changePct)
            } else if vm.quotes[stock.id] != nil {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("—").font(UIStyle.priceFont)
                    Text("数据过期/时间未知").font(UIStyle.metaFont).foregroundStyle(t.warningText)
                }
            } else if vm.refreshingQuotes {
                VStack(alignment: .trailing, spacing: 8) {
                    RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)).frame(width: 90, height: 24)
                    RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)).frame(width: 60, height: 18)
                }.accessibilityLabel("正在获取行情，尚无新价格")
            } else { Text("暂无行情").font(UIStyle.secondaryFont).foregroundStyle(t.dim) }
        }
        .frame(minHeight: UIStyle.quoteRowMinHeight)
        .contentShape(Rectangle())
    }
}

// MARK: 自选

struct WatchlistView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var newCode = ""
    @State private var showImport = false
    @State private var addNote = ""
    @State private var pendingDelete: StockRef? = nil
    @State private var marketFilter: StockMarket = .a
    var body: some View {
        let t = AppTheme.current(raw)
        NavigationStack {
            PageScroll {
                SpaceCard {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(t.dim)
                        TextField("搜股票：名称/代码，如 腾讯控股、00700、510300", text: $newCode)
                            .autocorrectionDisabled()
                        Button("添加") {
                            let k = newCode.trimmingCharacters(in: .whitespaces)
                            guard !k.isEmpty else {
                                addNote = "先输入股票名称或代码，如 腾讯控股、00700、700.HK、510300"
                                return
                            }
                            addNote = "正在查找 \(k)…"
                            Task {
                                guard let ref = await QuoteService.searchStock(k) else {
                                    addNote = "没找到「\(k)」。试试完整名称，或代码：A股6位（如510300）、港股5位（如00700、700.HK、HK00700）"
                                    return
                                }
                                if vm.watchlist.contains(where: { $0.id == ref.id }) {
                                    addNote = "\(ref.name)（\(ref.displayCode) · \(ref.market.badge)）已经在自选里了"
                                } else {
                                    if vm.commitLedger(change: { $0.watchlist.append(ref) }) { newCode = "" }
                                    addNote = "已添加 \(ref.name)（\(ref.displayCode) · \(ref.market.badge)），正在刷新行情"
                                    await vm.refresh()
                                }
                            }
                        }
                        .font(.body.bold()).foregroundStyle(t.onAccent)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(t.accent).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(10).background(t.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(t.border))
                    if !addNote.isEmpty {
                        Text(addNote).font(.caption).foregroundStyle(t.dim)
                    }
                    Button { showImport = true } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle")
                            Text("截图导入自选").font(.body.bold())
                            Text("选自选截图，自动识别").font(.footnote).foregroundStyle(t.dim)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(t.dim)
                        }
                    }
                    .foregroundStyle(.primary)
                }
                SpaceCard {
                    NavigationLink { HoldingsView() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "briefcase")
                            Text("持仓").font(.body.bold())
                            Text("截图导入 · 市值/浮盈亏").font(.footnote).foregroundStyle(t.dim)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(t.dim)
                        }
                    }
                    .foregroundStyle(.primary)
                }
                SpaceCard {
                    CardTitle(title: "我的自选", sub: "点开看详情 · 长按删除")
                    Picker("市场", selection: $marketFilter) {
                        Text("A股").tag(StockMarket.a)
                        Text("港股").tag(StockMarket.hk)
                    }.pickerStyle(.segmented)
                    VStack(spacing: 0) {
                    ForEach(Array(vm.watchlist.filter { $0.market == marketFilter }.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Divider().overlay(t.border) }
                        NavigationLink { StockDetailView(stock: s) } label: {
                            QuoteRow(stock: s)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) { pendingDelete = s }
                                label: { Label("删除自选", systemImage: "trash") }
                        }
                    }
                    }
                    if vm.watchlist.filter({ $0.market == marketFilter }).isEmpty {
                        DataStateView(state: .empty, title: "还没有\(marketFilter.displayName)自选", detail: "在上方添加代码或选择本地截图，核对后导入。")
                    }
                }
            }
            .navigationTitle("我的自选")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await vm.refresh() }
            .sheet(isPresented: $showImport) {
                WatchlistImportView().environmentObject(vm)
            }
            .alert("删除自选？", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } })) {
                Button("取消", role: .cancel) { pendingDelete = nil }
                Button("删除", role: .destructive) {
                    if let s = pendingDelete {
                        _ = vm.commitLedger { state in state.watchlist.removeAll { $0.id == s.id } }
                    }
                    pendingDelete = nil
                }
            } message: {
                Text("把 \(pendingDelete?.name ?? "")（\(pendingDelete?.displayCode ?? "") · \(pendingDelete?.market.badge ?? "")）从自选删掉？模拟账户持仓不受影响。")
            }
        }
    }
}

// MARK: 回测

struct BacktestView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var stock: StockRef = .infer(code: "510300")
    @State private var strategy: Strategy = .dualMA
    @State private var snapshot: BacktestPageSnapshot? = nil
    @State private var showResult = false
    @State private var result: BacktestResult? = nil
    @State private var rolling: RollingOOSResult? = nil
    @State private var historyLimit = 750
    @State private var busy = false
    @State private var note = ""
    var body: some View {
        let t = AppTheme.current(raw)
        NavigationStack {
            PageScroll {
                SpaceCard {
                    Text("1 选股票").font(.subheadline).foregroundStyle(t.dim)
                    if vm.watchlist.isEmpty {
                        Text("自选是空的，先去自选页添加股票再回测。").foregroundStyle(t.dim)
                    }
                    Picker("股票", selection: $stock) {
                        ForEach(vm.watchlist) { s in Text("\(s.name) \(s.displayCode) · \(s.market.badge)").tag(s) }
                    }.pickerStyle(.menu).tint(t.accent)
                        .disabled(vm.watchlist.isEmpty)
                    Divider().overlay(t.border)
                    Text("2 选打法").font(.subheadline).foregroundStyle(t.dim)
                    Picker("策略", selection: $strategy) {
                        ForEach(Strategy.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu).tint(t.accent)
                    Text(strategy.plain).font(.subheadline).foregroundStyle(t.dim)
                    Divider().overlay(t.border)
                    Text("回测区间与资金口径").font(.headline)
                    Picker("历史区间", selection: $historyLimit) {
                        Text("近1年（最多250日）").tag(250)
                        Text("近2年（最多500日）").tag(500)
                        Text("近3年（最多750日）").tag(750)
                    }.pickerStyle(.menu)
                    Text("实际交易日以返回数据为准；按净值起点1计算，不模拟整手数量和现金账户。")
                        .font(.caption).foregroundStyle(t.dim)
                    DisclosureGroup("费用与高级假设") {
                        Text(stock.market == .hk ? Backtester.feeNoteHK : Backtester.feeNote)
                            .font(.caption).foregroundStyle(t.dim)
                    }
                    if stock.market == .hk {
                        Text(Backtester.feeNoteHK).font(.caption).foregroundStyle(Color.warningGPT)
                            .fixedSize(horizontal: false, vertical: true)
                        ForEach(MarketRules.hkFeeBreakdown(amount: 100000).lines, id: \.self) { line in
                            Text(line).font(.caption).foregroundStyle(t.dim)
                        }
                    }
                    Button(busy ? "计算中…" : "开始回测") { Task { await run() } }
                        .disabled(busy || vm.watchlist.isEmpty)
                        .font(.headline).foregroundStyle(t.onAccent)
                        .frame(maxWidth: .infinity, minHeight: UIStyle.buttonHeight)
                        .background(t.accent).clipShape(RoundedRectangle(cornerRadius: 12))
                    if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(Color.warningGPT) }
                }
                if let snapshot {
                    NavigationLink("查看上次结果") { BacktestResultPage(snapshot: snapshot) }
                }
                #if DEBUG
                if ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_MODE"] == "1",
                   ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_BACKTEST_FIXTURE"] == "1",
                   let fixture = BacktestPageSnapshot.uiInteractionFixture {
                    NavigationLink("演示历史夹具 · 非生产回测") { BacktestResultPage(snapshot: fixture) }
                        .accessibilityIdentifier("test-backtest-fixture")
                }
                #endif
            }
            .navigationTitle("回测配置")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showResult) {
                if let snapshot { BacktestResultPage(snapshot: snapshot) }
            }
            .onAppear {
                if !vm.watchlist.contains(stock), let first = vm.watchlist.first { stock = first }
            }
            .onChange(of: stock) { _ in result = nil; rolling = nil; note = "" }
            .onChange(of: strategy) { _ in result = nil; rolling = nil; note = "" }
        }
    }
    private func run() async {
        guard vm.allowsNetwork else { note = "隔离测试不请求行情；请在真实数据可用时运行"; return }
        let selectedStock = stock
        let selectedStrategy = strategy
        let selectedLimit = historyLimit
        busy = true; note = ""
        defer { busy = false }
        do {
            let lines = try await QuoteService.klines(for: selectedStock, limit: selectedLimit)
            result = Backtester.run(closes: lines.map(\.close),
                                    dates: lines.map(\.date), strategy: selectedStrategy,
                                    feeRate: selectedStock.market == .hk ? Backtester.feeRateHK : 0.0015)
            rolling = selectedStrategy == .dualMA ? RollingOutOfSample.dualMAWalkForward(
                closes: lines.map(\.close), dates: lines.map(\.date),
                feeRate: selectedStock.market == .hk ? Backtester.feeRateHK : 0.0015) : nil
            if let result {
                let first = lines.first?.close ?? 0
                let benchmark = first > 0 ? lines.map { $0.close / first } : []
                snapshot = BacktestPageSnapshot(stock: selectedStock, strategy: selectedStrategy, result: result, rolling: rolling, fetchedAt: Date(), benchmarkEquity: benchmark)
                showResult = true
            }
            if result == nil { note = "数据不足（不足70个交易日），回测暂不支持这只，换一只试试" }
        } catch {
            // 失败卡内提示可重试，不清空：有旧结果保留并标注是上次的
            note = result == nil
                ? "日K拉取失败（东财专题），检查网络后点「开始回测」重试"
                : "日K本次拉取失败（东财专题），下面是上次结果、不是新结论；检查网络后点「开始回测」重试"
        }
    }
}

// MARK: 模拟

struct PaperView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var tradeStock: StockRef? = nil
    @State private var showNew = false
    @State private var pendingDeleteAccount: PaperAccount? = nil
    var body: some View {
        let t = AppTheme.current(raw)
        let total = vm.aggregateAccountValue
        let principal = vm.accounts.reduce(0) { $0 + $1.principal }
        let pnl = Double.nan
        let heldCount = vm.accounts.reduce(0) { $0 + $1.positions.count }
        let pausedHK = vm.watchlist.filter { vm.lotPauseReason(for: $0) != nil }
        NavigationStack {
            PageScroll {
                // 照稿：页题大字 + 资产卡大数字双列
                VStack(alignment: .leading, spacing: 4) {
                    Text("模拟账户").font(.system(size: 28, weight: .bold))
                    Text("纸上交易 · 本人研究试用").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                }
                SpaceCard {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("总资产（参考估值）").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                        Text("¥\(moneyText(total).replacingOccurrences(of: "元", with: ""))")
                            .font(UIStyle.keyNumberFont)
                    }
                    Divider().overlay(t.border)
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("可用现金").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                            Text("¥\(moneyText(vm.aggregateAccountCash).replacingOccurrences(of: "元", with: ""))")
                                .font(UIStyle.priceFont)
                        }
                        Rectangle().fill(t.border).frame(width: 1, height: 52)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("持仓市值").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                            Text("¥\(moneyText(total - vm.aggregateAccountCash).replacingOccurrences(of: "元", with: ""))")
                                .font(UIStyle.priceFont)
                        }
                        Spacer()
                    }
                    Divider().overlay(t.border)
                    HStack(spacing: 12) {
                        Text("绩效").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                        Text("绩效待建立基线；校准前区间不可比")
                            .font(.system(size: 17, weight: .semibold).monospacedDigit())
                            .foregroundStyle(t.changeColor(pnl))
                        Spacer()
                        Text("\(vm.accounts.count) 户 · 持有 \(heldCount) 只")
                            .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                    }
                }
                if !pausedHK.isEmpty {
                    SpaceCard {
                        ForEach(pausedHK) { stock in
                            IconRow(icon: "exclamationmark.triangle", title: "模拟暂停：\(stock.name)",
                                    sub: vm.lotPauseReason(for: stock) ?? "港股每手未确认",
                                    warning: true, chevron: false)
                        }
                    }
                }
                TradeReviewCard()
                SpaceCard {
                    NavigationLink { HoldingsView() } label: {
                        IconRow(icon: "briefcase", title: "持仓",
                                sub: vm.holdings.isEmpty ? "截图导入，逐只核对确认"
                                    : "已记 \(vm.holdings.count) 只 · 市值/浮盈亏分币种")
                    }.buttonStyle(.plain)
                }
                if let error = vm.ledgerError { Text(error).foregroundStyle(.red) }
                ForEach(Array(vm.accounts.enumerated()), id: \.element.id) { i, a in
                    let v = vm.accountValue(a); let p = Double.nan
                    SpaceCard {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading) {
                                Text("#\(i + 1) \(a.name)").font(UIStyle.sectionFont)
                                NavigationLink("账户币种与安全状态") { AccountSafetyReviewView(accountID: a.id) }
                                NavigationLink("查看报告") { AccountRiskReportView(accountID: a.id) }
                            }
                                .fixedSize(horizontal: false, vertical: true)
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            Menu {
                                Button(role: .destructive) { pendingDeleteAccount = a }
                                    label: { Label("删除账户", systemImage: "trash") }
                            } label: {
                                Text("管理").font(.subheadline)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .overlay(Capsule().strokeBorder(t.border))
                            }.foregroundStyle(.primary)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("总资产（参考估值）").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                            Text("\(vm.accountMoney(v, account: a).replacingOccurrences(of: "元", with: ""))")
                                .font(UIStyle.keyNumberFont)
                        }
                        Divider().overlay(t.border)
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("可用现金").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                                Text("\(vm.accountMoney(a.cash, account: a).replacingOccurrences(of: "元", with: ""))").font(UIStyle.priceFont)
                            }
                            Rectangle().fill(t.border).frame(width: 1, height: 52)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("持仓市值").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                                Text("\(vm.accountMoney(v - a.cash, account: a).replacingOccurrences(of: "元", with: ""))").font(UIStyle.priceFont)
                            }
                            Spacer()
                        }
                        HStack(spacing: 12) {
                            Text("绩效").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                            Text("绩效待建立基线；校准前区间不可比")
                                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                .foregroundStyle(t.changeColor(p))
                            Spacer()
                            Text("本金 \(vm.accountMoney(a.principal, account: a))").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                        }
                        Divider().overlay(t.border)
                        Text("当前持仓").font(UIStyle.sectionFont)
                        if a.positions.isEmpty {
                            IconRow(icon: "tray", title: "当前空仓", sub: "等策略信号", chevron: false)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(a.positions.enumerated()), id: \.element.id) { pi, pos in
                                    if pi > 0 { Divider().overlay(t.border) }
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(pos.name).font(.system(size: 17, weight: .semibold))
                                                .fixedSize(horizontal: false, vertical: true)
                                            Text("\(pos.market.badge) · \(pos.shares)股 · 成本 \(String(format: "%.3f", pos.cost))\(pos.market.currencyName)\(pos.market == .hk && vm.hkLotSizes[pos.id] == nil ? " · 交易单位待核实，模拟暂停" : "")")
                                                .font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        Spacer(minLength: 8)
                                        if let q = vm.quotes[pos.id], DataFreshness.canDisplay(q) {
                                            VStack(alignment: .trailing, spacing: 2) {
                                                Text("市值").font(UIStyle.metaFont).foregroundStyle(t.dim)
                                                Text(moneyText(q.price * Double(pos.shares)))
                                                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                            }
                                            VStack(alignment: .trailing, spacing: 2) {
                                                Text("占比").font(UIStyle.metaFont).foregroundStyle(t.dim)
                                                Text(v > 0 ? String(format: "%.0f%%", q.price * Double(pos.shares) / v * 100) : "—")
                                                    .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                                Text(pctText((q.price / pos.cost - 1) * 100))
                                                    .font(UIStyle.metaFont).foregroundStyle(t.changeColor(q.price - pos.cost))
                                            }
                                        }
                                    }
                                    .frame(minHeight: UIStyle.rowMinHeight)
                                }
                            }
                        }
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("对账：现金 \(vm.accountMoney(a.cash, account: a)) + 持仓市值 \(vm.accountMoney(v - a.cash, account: a)) = 总资产 \(vm.accountMoney(v, account: a))。本金保持原值；绩效待建立基线。")
                                    .font(UIStyle.metaFont).foregroundStyle(t.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                                if a.trades.isEmpty {
                                    Text("还没有成交记录。").font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                                }
                                ForEach(Array(a.trades.prefix(5))) { tr in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack {
                                            Text("\(tr.side) \(tr.name) \(tr.shares)股")
                                                .font(UIStyle.secondaryFont.weight(.semibold))
                                            Spacer()
                                            Text(vm.accountMoney(tr.amount, account: a)).font(UIStyle.secondaryFont)
                                        }
                                        Text("价 \(String(format: "%.3f", tr.price)) · 费用 \(vm.accountMoney(tr.fee, account: a)) · 行情截至 \(tr.quoteTimeText)\(tr.sourceText.map { " · 来源 \($0)" } ?? "") · 成交后现金 \(vm.accountMoney(tr.cashAfter, account: a))")
                                            .font(UIStyle.metaFont).foregroundStyle(t.dim)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(tr.reason).font(UIStyle.metaFont).foregroundStyle(t.dim)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(tr.signalAction == nil && tr.trendBias == nil
                                             ? "当时信号/趋势：未记录（旧流水）"
                                             : "当时信号：\(tr.signalAction ?? "未记录") · 趋势：\(tr.trendBias ?? "未记录")")
                                            .font(UIStyle.metaFont).foregroundStyle(t.dim)
                                    }
                                    .padding(.vertical, 4)
                                }
                                if a.trades.count > 5 {
                                    Text("只显示最近5笔，共 \(a.trades.count) 笔，全部在备份文件里。")
                                        .font(UIStyle.metaFont).foregroundStyle(t.dim)
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            IconRow(icon: "list.bullet.rectangle", title: "账户记录",
                                    sub: "模拟流水 · 费用与对账", chevron: false)
                        }
                        .tint(t.accent)
                        Button(vm.watchlist.isEmpty ? "先去自选页添加股票" : "买卖（纸上交易）") {
                            tradeStock = vm.watchlist.first
                        }
                        .disabled(vm.watchlist.isEmpty)
                            .font(.body.bold()).foregroundStyle(t.accent)
                            .frame(maxWidth: .infinity, minHeight: UIStyle.buttonHeight)
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.accent.opacity(0.6)))
                    }
                }
                Button(showNew ? "收起" : "＋ 新建模拟账户") { showNew.toggle() }
                    .font(.headline).foregroundStyle(t.onAccent)
                    .frame(maxWidth: .infinity, minHeight: UIStyle.buttonHeight)
                    .background(t.accent).clipShape(RoundedRectangle(cornerRadius: 12))
                if showNew {
                    SpaceCard {
                        Text("新建一个 10 万虚拟资金的模拟账户，和现有账户各算各的。")
                            .foregroundStyle(t.dim)
                        Button("确认新建（10万）") {
                            var n = vm.accounts.count + 1
                            while vm.accounts.contains(where: { $0.name == "模拟账户\(n)" }) { n += 1 }
                            vm.createAccount(name: "模拟账户\(n)")
                            showNew = false
                        }.font(.body.bold()).foregroundStyle(t.accent)
                    }
                }
            }
            .navigationTitle("模拟账户")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await vm.refresh() }
            .sheet(item: $tradeStock) { _ in TradeSheet() }
            .alert("删除模拟账户？", isPresented: Binding(
                get: { pendingDeleteAccount != nil },
                set: { if !$0 { pendingDeleteAccount = nil } })) {
                Button("取消", role: .cancel) { pendingDeleteAccount = nil }
                Button("删除", role: .destructive) {
                    if let a = pendingDeleteAccount {
                        vm.deleteAccount(a.id)
                    }
                    pendingDeleteAccount = nil
                }
            } message: {
                Text("删掉「\(pendingDeleteAccount?.name ?? "")」的现金、持仓和成交记录？删了找不回来，建议先去备份与恢复导出一份。")
            }
        }
    }
}


/// 交易复盘（收进模拟页，点开看）：按当时信号/趋势分组统计事后方向对错
struct TradeReviewCard: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var expanded = false
    var body: some View {
        let t = AppTheme.current(raw)
        SpaceCard {
            Button { expanded.toggle() } label: {
                IconRow(icon: "clipboard", title: "交易复盘",
                        sub: "看当时依据、费用与模拟结果", chevron: !expanded)
            }.buttonStyle(.plain)
            if expanded {
                let prices = Dictionary(uniqueKeysWithValues:
                    vm.quotes.map { ($0.key, $0.value.price) })
                ForEach(Array(TradeReview.summaryLines(accounts: vm.accounts,
                                                      currentPrices: prices).enumerated()),
                        id: \.offset) { _, line in
                    Text(line).font(.subheadline).foregroundStyle(t.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

struct TradeSheet: View {
    @EnvironmentObject var vm: AppViewModel
    @Environment(\.dismiss) var dismiss
    @State private var accountId: UUID? = nil
    @State private var stock: StockRef = .infer(code: "510300")
    @State private var lots = 1
    @State private var msg = ""
    var body: some View {
        NavigationStack {
            Form {
                Picker("账户", selection: Binding(
                    get: { accountId ?? vm.accounts.first?.id },
                    set: { accountId = $0 })) {
                    ForEach(Array(vm.accounts.enumerated()), id: \.element.id) { i, a in
                        Text("#\(i + 1) \(a.name)").tag(Optional(a.id))
                    }
                }
                Picker("股票", selection: $stock) {
                    ForEach(vm.watchlist) { s in Text("\(s.name) \(s.displayCode) · \(s.market.badge)").tag(s) }
                }
                if let pause = vm.lotPauseReason(for: stock) {
                    Text(pause).font(.caption).foregroundStyle(Color.warningGPT)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Stepper("手数：\(lots) 手（\(lots * (vm.confirmedLotSize(for: stock) ?? 100))股）", value: $lots, in: 1...100)
                }
                if let q = vm.quotes[stock.id], DataFreshness.canDisplay(q) {
                    Text("现价 \(String(format: "%.3f", q.price))\(stock.market.currencyName)（\(q.source) · \(q.crossNote)，行情截至 \(DataFreshness.timeText(q.quoteTime))，延迟行情），约 \(currencyText(q.price * Double(lots * (vm.confirmedLotSize(for: stock) ?? MarketRules.lotSize(market: stock.market))), market: stock.market))，买入费用约 \(currencyText(AppViewModel.tradeFee(amount: q.price * Double(lots * (vm.confirmedLotSize(for: stock) ?? MarketRules.lotSize(market: stock.market))), buy: true, stock: stock), market: stock.market))、卖出费用约 \(currencyText(AppViewModel.tradeFee(amount: q.price * Double(lots * (vm.confirmedLotSize(for: stock) ?? MarketRules.lotSize(market: stock.market))), buy: false, stock: stock), market: stock.market))（\(MarketRules.feeNote(market: stock.market))）。模拟按此价成交，真实市场未必能以此价成交。\(stock.market == .hk ? "港股持仓按港币名义值计入账户，未做汇率换算。" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let q = vm.quotes[stock.id], !DataFreshness.canTrigger(q) {
                    Text("这只行情不可触发（\(DataFreshness.triggerProblem(q) ?? q.crossNote)），暂停模拟成交。先回首页刷新行情。")
                        .font(.caption).foregroundStyle(Color.warningGPT)
                }
                if stock.market == .hk, let q = vm.quotes[stock.id] {
                    ForEach(MarketRules.hkFeeBreakdown(
                        amount: q.price * Double(lots * (vm.confirmedLotSize(for: stock) ?? 100))).lines,
                        id: \.self) { line in
                        Text(line).font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("买入") { doTrade(buy: true) }.buttonStyle(.borderedProminent)
                        .frame(minHeight: UIStyle.buttonHeight)
                        .disabled(vm.lotPauseReason(for: stock) != nil)
                    Spacer()
                    Button("卖出") { doTrade(buy: false) }.buttonStyle(.bordered)
                        .frame(minHeight: UIStyle.buttonHeight)
                        .disabled(vm.lotPauseReason(for: stock) != nil)
                }
                if !msg.isEmpty { Text(msg) }
                Text("本人研究试用、延迟数据，许可未确认。纸上交易模拟，不连真实账户、不自动下单。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .themeBackground()
            .navigationTitle("模拟买卖")
            .toolbar { Button("关闭") { dismiss() } }
            .onAppear {
                if !vm.watchlist.contains(stock), let first = vm.watchlist.first { stock = first }
            }
        }
    }
    private func doTrade(buy: Bool) {
        guard let id = accountId ?? vm.accounts.first?.id else { return }
        msg = vm.trade(accountId: id, stock: stock, lots: lots, buy: buy)
    }
}

// MARK: 更多 / 消息面

struct MoreView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var path: [String] = []
    var body: some View {
        let t = AppTheme.current(raw)
        let unread = vm.reminders.filter { !$0.read }.count
        NavigationStack(path: $path) {
            PageScroll {
                SpaceCard {
                    CardTitle(title: "更多", sub: "不常用的功能和设置都在这里")
                    moreRow(icon: "newspaper", "消息面", "国际 · 资金 · 板块 · 公告 · 日历", route: "news")
                    moreRow(icon: "bell", "提醒中心", unread > 0 ? "\(unread) 条未读" : "信号 · 调仓记录", route: "reminders")
                    moreRow(icon: "paintpalette", "换颜色主题", "当前：\(raw)", route: "theme")
                    moreRow(icon: "externaldrive", "备份与恢复", "导出/导入自选、模拟账、持仓、提醒", route: "backup")
                }
                SpaceCard {
                    Text("界面设置").font(.headline)
                    Text("简洁模式就是现在这样：首页只留结论，功能收进按键和页签。颜色在上面「换颜色主题」里换，涨跌红绿不变。")
                        .font(.subheadline).foregroundStyle(t.dim)
                    Text("数据来源：报价腾讯/新浪双源（A股与港股，港股港币计价）；国际/两市成交额/板块新浪专题；快讯/公告/龙虎榜/解禁/日K东财专题（港股公告暂无）。延迟数据，许可未确认/未获书面授权，只限本人研究试用，限频缓存、被限流停不绕过，不对外分发原始行情；不连真实账户、不自动下单。")
                        .font(.caption).foregroundStyle(t.dim)
                }
            }
            .navigationTitle("更多")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await vm.refresh() }
            .navigationDestination(for: String.self) { route in
                switch route {
                case "news": NewsView()
                case "reminders": RemindersView()
                case "theme": ThemePickerView()
                case "backup": BackupView()
                default: EmptyView()
                }
            }
            .onAppear {
                if let route = vm.moreRoute {
                    path = [route]
                    vm.moreRoute = nil
                }
            }
            .onChange(of: vm.moreRoute) { route in
                if let route {
                    path = [route]
                    vm.moreRoute = nil
                }
            }
        }
    }
    private func moreRow(icon: String, _ title: String, _ sub: String, route: String) -> some View {
        NavigationLink(value: route) {
            IconRow(icon: icon, title: title, sub: sub)
        }.buttonStyle(.plain)
    }
}

/// 消息面入口页：只放直达入口，不再把国际/快讯等内容堆在一页往下翻。
/// 公告/资金面/板块/龙虎榜/重要日历/国际/快讯各自一页，点哪个看哪个。
struct NewsView: View {
    var body: some View { NewsHubPage() }
}

/// 国际市场单独一页（原堆在消息面入口页下方）
struct LegacyIntlView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    var body: some View {
        let t = AppTheme.current(raw)
        PageScroll {
            SpaceCard {
                CardTitle(title: "国际市场", sub: "新浪专题（延迟）· 抓取于 \(DataFreshness.timeText(vm.indices.first?.fetchedAt))")
                if let note = vm.indicesNote {
                    Text(note).font(.caption).foregroundStyle(Color.warningGPT)
                } else if vm.indices.isEmpty { Text("还没有国际市场数据（暂无），下拉刷新").foregroundStyle(t.dim) }
                ForEach(vm.indices) { q in
                    HStack {
                        Text(q.name).fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)
                        Spacer(minLength: 8)
                        Text(String(format: "%.2f", q.price)).font(.system(size: 17, weight: .semibold).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(q.code == "DINIW" ? "—" : pctText(q.changePct)).font(.body.bold())
                            .foregroundStyle(q.code == "DINIW" ? t.dim
                                             : (q.changePct >= 0 ? t.up : t.down))
                            .frame(width: 84, alignment: .trailing)
                    }
                    .frame(minHeight: 52)
                }
            }
        }
        .navigationTitle("国际市场")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await vm.refresh() }
        .task { if vm.indices.isEmpty { await vm.refresh() } }
    }
}

/// 财经快讯单独一页（原堆在消息面入口页下方）
struct FlashNewsView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var relatedOnly = false
    private var items: [NewsItem] {
        vm.news.filter { item in !relatedOnly || vm.watchlist.contains { stock in
            item.title.contains(stock.code) || (!stock.name.isEmpty && item.title.contains(stock.name)) ||
            (item.body ?? "").contains(stock.code) || (!stock.name.isEmpty && (item.body ?? "").contains(stock.name))
        } }
    }
    var body: some View {
        AppPage(title: "财经快讯") {
            Toggle("仅看与自选相关", isOn: $relatedOnly).frame(minHeight: 44)
            if relatedOnly { Text("按名称或代码原文匹配，可能漏报；不判定对股价的影响。").font(.caption).foregroundStyle(.secondary) }
            if let note = vm.newsNote { DataStateView(state: .failed, title: "本次快讯更新未完成", detail: note) }
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(Color.secondary).padding(.top, 8).accessibilityHidden(true)
                    SpaceCard {
                        Text(item.time.isEmpty ? "来源时间未提供" : item.time).font(.caption).foregroundStyle(.secondary)
                        Text(item.title).font(.headline).lineLimit(2)
                        if let body = item.body, !body.isEmpty { Text(body).font(.subheadline).lineLimit(2) }
                        HStack {
                            Text(item.source.isEmpty ? "来源未注明" : item.source).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            if let url = URL(string: item.url), ["https", "http"].contains(url.scheme ?? "") { Link("查看原文", destination: url).font(.subheadline).frame(minHeight: 44) }
                        }
                    }
                }
            }
            if items.isEmpty { DataStateView(state: .empty, title: "此范围暂无可展示快讯", detail: "只说明已取得资料，不断言市场没有新消息。") }
            Button("刷新本页快讯") { Task { await vm.refresh() } }.buttonStyle(PrimaryPageButtonStyle())
        }.refreshable { await vm.refresh() }.task { if vm.news.isEmpty { await vm.refresh() } }
    }
}

/// 自选公告单独一页：汇总自选 A 股公告（港股暂无数据源如实标注），
/// 复用个股页 AnnouncementRow 大白话解读；失败保留上次并标注，不清空。
struct AnnouncementsView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    @State private var items: [(stock: StockRef, item: NewsItem)] = []
    @State private var note: String? = nil
    @State private var loading = false
    @State private var market: StockMarket = .a
    init(initialItems: [(stock: StockRef, item: NewsItem)] = []) { _items = State(initialValue: initialItems) }
    var body: some View {
        AppPage(title: "自选公告") {
            Picker("市场", selection: $market) { Text("A股").tag(StockMarket.a); Text("港股").tag(StockMarket.hk) }.pickerStyle(.segmented)
            HStack { Text("与我相关").font(.subheadline.weight(.semibold)).foregroundStyle(Color.blue); Spacer(); Button("全部（未接入）") {}.disabled(true) }.frame(minHeight: 44)
            Text("与自选相关的公告；全市场公告列表尚未接入，不把自选记录当全部公告。")
                .font(.caption).foregroundStyle(.secondary)
            if market == .hk {
                DataStateView(state: .empty, title: "港股公告尚未接入", detail: "不代表公司没有披露；请核对港交所披露易原文。")
            } else {
                if let note { DataStateView(state: .failed, title: "本次公告读取提示", detail: note) }
                if loading && items.isEmpty { DataStateView(state: .loading, title: "正在核对自选公告", detail: "来源证券代码需与当前标的一致。") }
                else if items.isEmpty && note == nil { DataStateView(state: .empty, title: "本次未查到对应公告", detail: "只说明当前返回，不替公司断言未披露。") }
                ForEach(Array(items.enumerated()), id: \.offset) { _, pair in
                    NavigationLink { AnnouncementReadingPage(item: pair.item, stock: pair.stock) } label: {
                        SpaceCard {
                            Text(pair.item.title).font(.body.weight(.semibold)).lineLimit(2)
                            Text("\(pair.stock.name) · \(pair.stock.code) · \(pair.item.time)").font(.caption).foregroundStyle(.secondary)
                            Text("\(pair.item.source)\(pair.item.title.contains("更正") ? " · 更正" : "")").font(.caption).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain)
                }
            }
        }.refreshable { await load() }.task { if items.isEmpty { await load() } }
    }
    private func load() async {
        guard vm.allowsNetwork else { note = "隔离夹具未接公告网络"; return }
        loading = true
        defer { loading = false }
        var collected: [(stock: StockRef, item: NewsItem)] = []
        var failed = false
        for stock in vm.watchlist where stock.market != .hk {
            if let anns = await QuoteService.announcements(for: stock) {
                collected.append(contentsOf: anns.prefix(5).map { (stock: stock, item: $0) })
            } else {
                failed = true
            }
        }
        if collected.isEmpty && failed {
            note = items.isEmpty ? "公告拉取失败，下拉重试" : "公告本次更新失败，显示上次数据"
            return
        }
        items = collected.sorted { $0.item.time > $1.item.time }
        note = failed ? "部分自选公告本次没拉到，下面是已拉到的" : nil
    }
}

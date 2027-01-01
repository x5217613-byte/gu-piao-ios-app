import Foundation

/// Safety metadata committed with the application's private atomic state package.
struct AccountSafetyState: Codable {
    enum Migration: String, Codable { case pendingReview, confirmed, quarantined }
    var market: StockMarket? = nil
    var currency: String? = nil
    var migration: Migration = .pendingReview
    var pauseReason: String? = nil // migration review and data-anomaly pause are orthogonal.
    var baselineAt: Date? = nil
    var pausedAt: Date? = nil
    var resumeAfter: Date? = nil
    var canTrade: Bool {
        migration == .confirmed && pauseReason == nil && market != nil &&
        currency == market?.currencyCode && baselineAt != nil
    }
}

struct LotConfirmationState: Codable {
    enum Source: String, Codable { case userConfirmed, officialVerified, legacyUnreviewed }
    var shares: Int
    var source: Source
    var confirmedAt: Date?
    var sourceURL: String?
    var verifiedAt: Date?
}

struct AccountStatePackage: Codable {
    var version = 2
    var revision: Int = 0
    var accounts: [PaperAccount]
    var safety: [UUID: AccountSafetyState]
    var lots: [String: LotConfirmationState] = [:]
    var priceAlerts: [PriceAlert] = []
    var processedRequestIDs: Set<String> = []
    var reminderDedupKeys: Set<String> = []
    var audit: [String] = []
    var watchlist: [StockRef] = []
    var holdings: [Position] = []
    var reminders: [ReminderItem] = []
    var recentTradeAt: [String: Date] = [:]
    var unknownAcquisition: Set<String> = []
    var performanceBaselineAt: [UUID: Date] = [:]
    var archivedSafety: [UUID: AccountSafetyState] = [:]
    var priceAlertLastCheckedAt: Date? = nil
    var theme: String? = nil
    var appearance: String? = nil
    var accent: String? = nil

    static func legacyPreview(accounts: [PaperAccount], now: Date) -> Self {
        var safety: [UUID: AccountSafetyState] = [:]
        for account in accounts {
            safety[account.id] = AccountSafetyState(baselineAt: now)
        }
        var state = Self(accounts: accounts, safety: safety)
        for account in accounts {
            for position in account.positions {
                state.unknownAcquisition.insert("\(account.id)|\(position.id)")
            }
        }
        return state
    }

    func validate() throws {
        guard appearance.map({ AppAppearance(rawValue: $0) != nil }) ?? true,
              accent.map({ AppAccent(rawValue: $0) != nil }) ?? true else { throw StateError.invalid }
        guard version == 2, revision >= 0,
              Set(accounts.map(\.id)).count == accounts.count,
              Set(safety.keys) == Set(accounts.map(\.id)),
              accounts.allSatisfy({ $0.cash.isFinite && $0.principal.isFinite &&
                  $0.cash >= 0 && $0.principal > 0 && $0.positions.allSatisfy {
                      $0.shares > 0 && $0.cost.isFinite && $0.cost > 0
                  } }),
              lots.values.allSatisfy({ $0.shares > 0 && $0.shares <= 1_000_000 }),
              Set(priceAlerts.map(\.id)).count == priceAlerts.count,
              Set(holdings.map(\.id)).count == holdings.count,
              Set(watchlist.map(\.id)).count == watchlist.count,
              watchlist.allSatisfy({ StockCodeParser.isValid(code: $0.code, market: $0.market) }) else { throw StateError.invalid }
        for value in safety.values where value.migration == .confirmed {
            guard let market = value.market, value.currency == market.currencyCode,
                  value.baselineAt != nil else { throw StateError.invalid }
        }
        for account in accounts {
            guard Set(account.positions.map(\.id)).count == account.positions.count,
                  Set(account.trades.map(\.id)).count == account.trades.count else { throw StateError.invalid }
            guard account.positions.allSatisfy({ StockCodeParser.isValid(code: $0.code, market: $0.market) }) else { throw StateError.invalid }
            guard account.trades.allSatisfy({ $0.accountId == account.id && $0.shares > 0 &&
                $0.price.isFinite && $0.price > 0 && $0.amount.isFinite && $0.amount > 0 &&
                $0.fee.isFinite && $0.fee >= 0 && $0.cashAfter.isFinite && $0.cashAfter >= 0 }) else { throw StateError.invalid }
            if let value = safety[account.id], value.migration == .confirmed, let market = value.market {
                guard account.positions.allSatisfy({ $0.market == market }),
                      account.trades.allSatisfy({ ($0.market == nil || $0.market == market) && StockCodeParser.isValid(code: $0.code, market: market) }) else { throw StateError.invalid }
            }
        }
        guard holdings.allSatisfy({ StockCodeParser.isValid(code: $0.code, market: $0.market) && $0.shares > 0 && $0.cost.isFinite && $0.cost > 0 }),
              priceAlerts.allSatisfy({ StockCodeParser.isValid(code: $0.code, market: $0.market) && $0.validRule }) else { throw StateError.invalid }
        for lot in lots.values {
            if lot.source == .userConfirmed && lot.confirmedAt == nil { throw StateError.invalid }
            if lot.source == .officialVerified && (lot.verifiedAt == nil || lot.sourceURL?.isEmpty != false) { throw StateError.invalid }
        }
    }
}

/// Main-actor owner for the application's private, non-shared state file.
/// No app extension or other process may share this URL.
@MainActor
final class LedgerSession {
    private let url: URL
    private let writer: (Data, URL) throws -> Void
    private(set) var state: AccountStatePackage
    #if DEBUG
    var testRejectNextWrite = false
    var testDiskBytes: Data? { try? Data(contentsOf: url) }
    func testCommitFromAnotherSession() throws {
        guard url.deletingLastPathComponent().lastPathComponent.hasPrefix("test-host-") else { throw StateError.invalid }
        let other = try LedgerSession(url: url, defaults: UserDefaults(suiteName: "test.external.\(UUID())")!, initialAccounts: [])
        try other.commit(expected: other.state.revision, requestID: UUID().uuidString) { $0.audit.append("测试夹具：独立会话修改") }
    }
    #endif

    init(url: URL, defaults: UserDefaults, initialAccounts: [PaperAccount],
         writer: @escaping (Data, URL) throws -> Void = { data, url in try data.write(to: url, options: .atomic) }) throws {
        self.url = url
        self.writer = writer
        if FileManager.default.fileExists(atPath: url.path) {
            state = try JSONDecoder().decode(AccountStatePackage.self, from: Data(contentsOf: url))
            try state.validate()
            return
        }
        let keys = ["accounts", "watchlist", "holdings", "reminders", "priceAlerts", "hkLotSizes"]
        let raw = Dictionary(uniqueKeysWithValues: keys.compactMap { key in
            defaults.data(forKey: key).map { (key, $0) }
        })
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let backup = url.deletingLastPathComponent().appendingPathComponent("legacy-original.json")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try JSONEncoder().encode(raw).write(to: backup, options: .atomic)
        }
        func decode<T: Decodable>(_ key: String, _ fallback: T) throws -> T {
            guard let bytes = raw[key] else { return fallback }
            return try JSONDecoder().decode(T.self, from: bytes)
        }
        let accounts = try decode("accounts", initialAccounts)
        state = .legacyPreview(accounts: accounts, now: Date())
        state.watchlist = try decode("watchlist", [StockRef]())
        state.holdings = try decode("holdings", [Position]())
        state.reminders = try decode("reminders", [ReminderItem]())
        state.priceAlerts = try decode("priceAlerts", [PriceAlert]())
        state.reminderDedupKeys = Set(state.reminders.compactMap(\.dedupKey))
        let lots = try decode("hkLotSizes", [String: Int]())
        for (key, shares) in lots {
            state.lots[key] = LotConfirmationState(shares: shares, source: .legacyUnreviewed)
        }
        try state.validate()
        let bytes = try JSONEncoder().encode(state)
        try writer(bytes, url)
        let reread = try JSONDecoder().decode(AccountStatePackage.self, from: Data(contentsOf: url))
        try reread.validate()
    }

    func commit(expected: Int, requestID: String, change: (inout AccountStatePackage) throws -> Void) throws {
        let disk = try JSONDecoder().decode(AccountStatePackage.self, from: Data(contentsOf: url))
        try disk.validate()
        state = disk
        if state.processedRequestIDs.contains(requestID) { return }
        guard state.revision == expected else { throw StateError.revisionConflict }
        var next = state
        try change(&next)
        next.revision = state.revision + 1
        next.processedRequestIDs.insert(requestID)
        try next.validate()
        #if DEBUG
        if testRejectNextWrite && url.deletingLastPathComponent().lastPathComponent.hasPrefix("test-host-") {
            testRejectNextWrite = false
            throw CocoaError(.fileWriteUnknown)
        }
        #endif
        try writer(JSONEncoder().encode(next), url)
        state = next
    }
}

enum StateError: Error { case invalid, revisionConflict, unsafeBoundaryChange }

enum LedgerFailureMessage {
    static func text(for error: Error) -> String {
        switch error {
        case StateError.revisionConflict:
            return "未写入，账目已保留：原账已有变化。请重新预览当前原账并再次核对后确认。"
        case StateError.invalid:
            return "未写入，账目已保留：资料不完整或格式不符合要求。请核对原文件，再重新预览。"
        case StateError.unsafeBoundaryChange:
            return "未写入，账目已保留：本次变更会影响已有安全边界。请取消并重新核对备份。"
        default:
            return "未写入，账目已保留：本机暂时无法保存。请检查存储空间与文件访问后重试。"
        }
    }
}

/// One-process serialized CAS + one atomic file replacement; no automatic migration or writes on init.
actor AtomicAccountStateFile {
    private let url: URL
    init(url: URL) { self.url = url }

    func read() throws -> AccountStatePackage {
        let state = try JSONDecoder().decode(AccountStatePackage.self, from: Data(contentsOf: url))
        try state.validate()
        return state
    }

    func commit(_ proposed: AccountStatePackage, expectedRevision: Int,
                requestID: String) throws -> AccountStatePackage {
        guard !requestID.isEmpty else { throw StateError.invalid }
        let old = FileManager.default.fileExists(atPath: url.path) ? try read() : nil
        if let old, old.processedRequestIDs.contains(requestID) { return old }
        guard (old?.revision ?? 0) == expectedRevision else { throw StateError.revisionConflict }
        var next = proposed
        if let old {
            // Clearing known safety boundaries requires a separately reviewed recovery operation.
            for (id, safety) in old.safety {
                guard let incoming = next.safety[id],
                      incoming.pausedAt == safety.pausedAt,
                      incoming.resumeAfter == safety.resumeAfter,
                      incoming.baselineAt == safety.baselineAt,
                      incoming.pauseReason == safety.pauseReason else { throw StateError.unsafeBoundaryChange }
            }
            next.processedRequestIDs.formUnion(old.processedRequestIDs)
            next.reminderDedupKeys.formUnion(old.reminderDedupKeys)
        }
        next.revision = expectedRevision + 1
        next.processedRequestIDs.insert(requestID)
        try next.validate()
        let bytes = try JSONEncoder().encode(next)
        try bytes.write(to: url, options: .atomic)
        return next
    }
}

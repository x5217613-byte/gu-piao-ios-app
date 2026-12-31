import Foundation

/// Not connected to production Store or AppViewModel yet. Callers must supply an isolated URL.
struct AccountSafetyState: Codable {
    enum Migration: String, Codable { case pendingReview, confirmed, quarantined }
    var market: StockMarket? = nil
    var currency: String? = nil
    var migration: Migration = .pendingReview
    var pauseReason: String? = "旧账待核对"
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

    static func legacyPreview(accounts: [PaperAccount], now: Date) -> Self {
        var safety: [UUID: AccountSafetyState] = [:]
        for account in accounts {
            safety[account.id] = AccountSafetyState(baselineAt: now)
        }
        return Self(accounts: accounts, safety: safety)
    }

    func validate() throws {
        guard version == 2, revision >= 0,
              Set(accounts.map(\.id)).count == accounts.count,
              Set(safety.keys) == Set(accounts.map(\.id)),
              accounts.allSatisfy({ $0.cash.isFinite && $0.principal.isFinite &&
                  $0.cash >= 0 && $0.principal > 0 && $0.positions.allSatisfy {
                      $0.shares > 0 && $0.cost.isFinite && $0.cost > 0
                  } }),
              lots.values.allSatisfy({ $0.shares > 0 }) else { throw StateError.invalid }
        for value in safety.values where value.migration == .confirmed {
            guard let market = value.market, value.currency == market.currencyCode,
                  value.baselineAt != nil else { throw StateError.invalid }
        }
    }
}

enum StateError: Error { case invalid, revisionConflict, unsafeBoundaryChange }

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

import Foundation
import SwiftUI
import CryptoKit

struct LedgerRestorePlan {
    let baseRevision: Int
    let requestID: String
    let bytes: Data
    let fingerprint: String
    let mode: String
}

struct HoldingAdjustmentRow: Identifiable {
    var id = UUID()
    var position: Position
    var action = "merge"
    var reviewed = false
}

extension AppViewModel {
    func resumeReviewedAccount(_ id: UUID) -> Bool {
        guard let account = accounts.first(where: { $0.id == id }),
              accountSafety[id]?.migration == .confirmed,
              account.positions.allSatisfy({ p in
                  DataFreshness.canTrigger(quotes[p.id]) &&
                  (p.market != .hk || hkLotSizes[p.id] != nil)
              }) else { ledgerError = "账户未核对，或行情/每手尚未有效，不能恢复"; return false }
        return commitLedger { state in
            state.safety[id]?.pauseReason = nil
            state.safety[id]?.resumeAfter = Date()
            state.safety[id]?.baselineAt = Date()
            state.audit.append("手动恢复新决策基线，不补过去成交：\(id)")
        }
    }
    func previewAdjustment(accountID: UUID, rows: [HoldingAdjustmentRow], cashChoice: String,
                           newCash: Double?) throws -> LedgerRestorePlan {
        guard let ledger, let index = ledger.state.accounts.firstIndex(where: { $0.id == accountID }),
              let safety = ledger.state.safety[accountID], safety.migration == .confirmed,
              let market = safety.market, safety.currency == market.currencyCode,
              cashChoice == "keep" || cashChoice == "set" else { throw StateError.invalid }
        var next = ledger.state
        if cashChoice == "set" {
            guard let newCash, newCash.isFinite, newCash >= 0 else { throw StateError.invalid }
            next.accounts[index].cash = newCash
            next.audit.append("cashAdjustment \(accountID) \(ledger.state.accounts[index].cash) -> \(newCash); user-selected balance; not a trade or inferred inflow")
        }
        guard Set(rows.map { $0.position.id }).count == rows.count else { throw StateError.invalid }
        for row in rows {
            let p = row.position
            guard p.market == market, p.shares > 0, p.cost.isFinite, p.cost > 0,
                  ["merge", "replace", "skip"].contains(row.action) else { throw StateError.invalid }
            if row.action == "skip" { continue }
            if let existing = next.accounts[index].positions.firstIndex(where: { $0.id == p.id }) {
                let old = next.accounts[index].positions[existing]
                if row.action == "merge" {
                    guard old.shares <= Int.max - p.shares else { throw StateError.invalid }
                    let shares = old.shares + p.shares
                    next.accounts[index].positions[existing].cost =
                        (old.cost * Double(old.shares) + p.cost * Double(p.shares)) / Double(shares)
                    next.accounts[index].positions[existing].shares = shares
                } else { next.accounts[index].positions[existing] = p }
            } else { next.accounts[index].positions.append(p) }
            next.unknownAcquisition.insert("\(accountID)|\(p.id)")
        }
        // Adjustment is audit, never a fabricated trade, deposit, or strategy return.
        next.performanceBaselineAt[accountID] = Date()
        next.audit.append("holdingAdjustment \(accountID) cash \(ledger.state.accounts[index].cash) -> \(next.accounts[index].cash); principal unchanged; acquisition unknown; performance incomparable")
        try next.validate()
        let bytes = try JSONEncoder().encode(next)
        return LedgerRestorePlan(baseRevision: ledger.state.revision, requestID: UUID().uuidString,
            bytes: bytes, fingerprint: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), mode: "holdingAdjustment")
    }

    func previewRestore(_ payload: BackupPayload, mode: String) throws -> LedgerRestorePlan {
        guard let ledger, Self.backupProblem(payload) == nil,
              mode == "merge" || mode == "replace" else { throw StateError.invalid }
        var incoming: AccountStatePackage
        if payload.version == 2 {
            guard let state = payload.ledger else { throw StateError.invalid }
            try state.validate(); incoming = state
        } else {
            incoming = .legacyPreview(accounts: payload.accounts, now: Date())
            incoming.watchlist = payload.watchlist; incoming.holdings = payload.holdings ?? []
            incoming.reminders = payload.reminders; incoming.priceAlerts = payload.priceAlerts ?? []
            incoming.reminderDedupKeys = Set(payload.reminders.compactMap(\.dedupKey))
            for (key, shares) in payload.hkLotSizes ?? [:] {
                incoming.lots[key] = LotConfirmationState(shares: shares, source: .legacyUnreviewed)
            }
        }
        let current = ledger.state
        incoming.theme = payload.theme
        incoming.archivedSafety.merge(current.archivedSafety) { _, old in old }
        incoming.archivedSafety.merge(current.safety) { _, old in old }
        incoming.recentTradeAt.merge(current.recentTradeAt) { a, b in max(a, b) }
        incoming.performanceBaselineAt.merge(current.performanceBaselineAt) { a, b in max(a, b) }
        incoming.priceAlertLastCheckedAt = [incoming.priceAlertLastCheckedAt, current.priceAlertLastCheckedAt].compactMap { $0 }.max()
        incoming.unknownAcquisition.formUnion(current.unknownAcquisition)
        if mode == "merge" {
            // Existing same-ID account conflicts must be resolved explicitly, never silently overwritten.
            guard Set(current.accounts.map(\.id)).isDisjoint(with: incoming.accounts.map(\.id)) else {
                throw StateError.revisionConflict
            }
            incoming.accounts += current.accounts
            incoming.safety.merge(current.safety) { _, old in old }
            incoming.watchlist += current.watchlist.filter { old in !incoming.watchlist.contains { $0.id == old.id } }
            incoming.holdings += current.holdings.filter { old in !incoming.holdings.contains { $0.id == old.id } }
            incoming.priceAlerts += current.priceAlerts.filter { old in !incoming.priceAlerts.contains { $0.id == old.id } }
            incoming.reminders += current.reminders.filter { old in !incoming.reminders.contains { $0.id == old.id } }
        }
        for account in incoming.accounts {
            incoming.performanceBaselineAt[account.id] = Date()
            var safety = incoming.safety[account.id] ?? AccountSafetyState(baselineAt: Date())
            if let old = current.safety[account.id] ?? current.archivedSafety[account.id] {
                safety.pausedAt = [old.pausedAt, safety.pausedAt].compactMap { $0 }.min()
                safety.resumeAfter = [old.resumeAfter, safety.resumeAfter].compactMap { $0 }.max()
                safety.baselineAt = [old.baselineAt, safety.baselineAt, Date()].compactMap { $0 }.max()
                safety.pauseReason = old.pauseReason ?? safety.pauseReason
            }
            // Restoring never authorizes a new trade or clears an anomaly by itself.
            safety.pauseReason = safety.pauseReason ?? "恢复后安全暂停，需确认新手动决策基线"
            incoming.safety[account.id] = safety
        }
        incoming.audit = current.audit + incoming.audit + ["备份恢复预览：\(mode)"]
        incoming.processedRequestIDs.formUnion(current.processedRequestIDs)
        incoming.reminderDedupKeys.formUnion(current.reminderDedupKeys)
        for i in incoming.priceAlerts.indices {
            var alert = incoming.priceAlerts[i]
            if let old = current.priceAlerts.first(where: { $0.id == alert.id }) {
                guard alert.ruleVersion == old.ruleVersion else { throw StateError.revisionConflict }
                guard alert.code == old.code, alert.market == old.market, alert.direction == old.direction,
                      (alert.missingCondition || alert.condition == old.condition), alert.targetPrice == old.targetPrice,
                      alert.targetChangePct == old.targetChangePct, (alert.missingRepeatMode || alert.repeatMode == old.repeatMode) else {
                    throw StateError.revisionConflict
                }
                if alert.missingCondition { alert.condition = old.condition }
                if alert.missingRepeatMode { alert.repeatMode = old.repeatMode }
                alert.triggerCount = max(alert.triggerCount, old.triggerCount)
                if old.repeatMode == "once" { alert.repeatMode = "once" }
                alert.armed = alert.armed && old.armed
                alert.enabled = alert.enabled && old.enabled
                if alert.repeatMode == "once" && alert.triggerCount > 0 { alert.enabled = false; alert.armed = false }
                alert.lastCheckedAt = [alert.lastCheckedAt, old.lastCheckedAt].compactMap { $0 }.max()
                incoming.priceAlerts[i] = alert
            }
        }
        incoming.lots.merge(current.lots) { candidate, old in
            candidate.source == .officialVerified && old.source != .officialVerified ? candidate : old
        }
        try incoming.validate()
        let bytes = try JSONEncoder().encode(incoming)
        return LedgerRestorePlan(baseRevision: current.revision, requestID: UUID().uuidString,
            bytes: bytes, fingerprint: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), mode: mode)
    }

    @discardableResult
    func confirmRestore(_ plan: LedgerRestorePlan) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_MODE"] == "1" { testLastRestorePlan = plan }
        #endif
        guard let ledger else { return false }
        if ledger.state.processedRequestIDs.contains(plan.requestID) { return true }
        guard ledger.state.revision == plan.baseRevision else {
            ledgerError = LedgerFailureMessage.text(for: StateError.revisionConflict); return false
        }
        guard SHA256.hash(data: plan.bytes).map({ String(format: "%02x", $0) }).joined() == plan.fingerprint,
              let incoming = try? JSONDecoder().decode(AccountStatePackage.self, from: plan.bytes) else {
            ledgerError = "未写入，账目已保留：恢复预览资料已失效，请重新预览并核对原文件。"; return false
        }
        let success = commitLedger(requestID: plan.requestID) { state in
            state = incoming
        }
        if success && plan.mode != "holdingAdjustment" {
            quotes = quotes.mapValues { value in
                var quote = value; quote.fromCache = true; quote.trusted = false
                quote.crossNote = "恢复前留存参考，须重新刷新；不算来源、不触发"
                return quote
            }
        }
        return success
    }
}

struct AccountSafetyReviewView: View {
    @EnvironmentObject var vm: AppViewModel
    let accountID: UUID
    @State private var market: StockMarket = .a
    @State private var showAdjustment = false
    var body: some View {
        Form {
            Text("核对原账户市场和币种。混市场账户保留原账，只读待核对，不自动拆户或换汇。")
            if let account = vm.accounts.first(where: { $0.id == accountID }) {
                Text("原现金 \(account.cash) · 原本金 \(account.principal)（未确认前不赋予币种）")
                ForEach(account.positions) { position in
                    Text("\(position.market.rawValue) \(position.code) · \(position.shares)股 · 原成本\(position.cost)")
                }
                Text("原流水\(account.trades.count)笔，原值保留")
            }
            Picker("市场币种", selection: $market) {
                Text("A股 · CNY").tag(StockMarket.a)
                Text("港股 · HKD").tag(StockMarket.hk)
            }.accessibilityIdentifier("account-market-picker")
            if vm.accountSafety[accountID]?.migration == .confirmed { Text("已确认账户不能在设置中改币或换汇；选不同币种会拒绝，原账及暂停保留。") }
            Text(vm.accountSafety[accountID]?.pauseReason ?? "无已记录暂停原因")
            Text("绩效待建立基线；持仓校准前后区间不可直接比较，不将估值变化视为策略收益。")
            Button("导入记账持仓校准") { showAdjustment = true }
            NavigationLink("查看报告") { AccountRiskReportView(accountID: accountID) }
            Button("恢复后的新手动决策（重新建立基线）") { _ = vm.resumeReviewedAccount(accountID) }
            Button("确认市场币种（不解除数据异常）") { _ = vm.confirmAccount(accountID, market: market) }
            if let error = vm.ledgerError { Text(error) }
        }.navigationTitle("账户核对")
            .onAppear { market = vm.accountSafety[accountID]?.market ?? .a }
            .sheet(isPresented: $showAdjustment) { AccountAdjustmentView(accountID: accountID) }
    }
}

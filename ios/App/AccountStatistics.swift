import Foundation
import SwiftUI

struct StatisticHolding {
    var code: String
    var shares: Int
    var currency: String
    var currentPrice: Double?
    var referencePrice: Double? = nil
    var referenceAt: Date? = nil
}
struct AccountStatisticResult {
    var cash: Double
    var currency: String
    var equity: Double?
    var knownMarketValue: Double
    var pricedCount: Int
    var totalCount: Int
    var positionWeightPct: Double?
    var scenarioDrop5: Double?
    var scenarioDrop5Pct: Double?
    var coverageByCountPct: Double { totalCount == 0 ? 100 : Double(pricedCount) / Double(totalCount) * 100 }
}
enum AccountStatistics {
    static func calculate(cash: Double, currency: String, positions: [StatisticHolding]) -> AccountStatisticResult? {
        guard cash.isFinite, cash >= 0, ["CNY", "HKD"].contains(currency),
              positions.allSatisfy({ $0.currency == currency && $0.shares >= 0 }) else { return nil }
        let held = positions.filter { $0.shares > 0 }
        let priced = held.filter { p in p.currentPrice.map { $0.isFinite && $0 > 0 } ?? false }
        let marketValue = priced.reduce(0) { $0 + Double($1.shares) * ($1.currentPrice ?? 0) }
        guard marketValue.isFinite, (cash + marketValue).isFinite else { return nil }
        let complete = held.count == priced.count
        let equity: Double? = complete ? cash + marketValue : nil
        func weight(_ value: Double) -> Double? {
            guard let equity, equity > 0 else { return nil }
            return value / equity * 100
        }
        return AccountStatisticResult(cash: cash, currency: currency, equity: equity, knownMarketValue: marketValue,
            pricedCount: priced.count, totalCount: held.count, positionWeightPct: complete ? weight(marketValue) : nil,
            scenarioDrop5: complete ? marketValue * 0.05 : nil, scenarioDrop5Pct: complete ? weight(marketValue * 0.05) : nil)
    }
}

struct AccountRiskReportView: View {
    @EnvironmentObject var vm: AppViewModel
    let accountID: UUID
    var body: some View {
        Form {
            if let account = vm.accounts.first(where: { $0.id == accountID }),
               vm.accountSafety[accountID]?.migration == .confirmed,
               let currency = vm.accountSafety[accountID]?.currency,
               let value = AccountStatistics.calculate(cash: account.cash, currency: currency, positions: account.positions.map({ p in
                   StatisticHolding(code: p.code, shares: p.shares, currency: p.market.currencyCode,
                       currentPrice: QuoteValidation.currentPrice(vm.quotes[p.id]))
               })) {
                Section(account.name) {
                    Text("\(currency) · 现金 \(value.cash)")
                    Text("有效报价覆盖 \(value.pricedCount)/\(value.totalCount) 只（按只数，不是市值覆盖率）")
                    if let equity = value.equity {
                        Text("总资产 \(equity)；现金已计入分母")
                        Text("持仓占比 \(value.positionWeightPct.map { String(format: "%.1f%%", $0) } ?? "—")")
                        Text("一起跌5%情景：\(value.scenarioDrop5 ?? 0) \(currency)，总资产约-\(value.scenarioDrop5Pct.map { String(format: "%.1f%%", $0) } ?? "—")，不是预测")
                    } else {
                        Text("总资产待完整估值；已知资产下限 \(account.cash + value.knownMarketValue)，不拿成本或旧参考补缺价")
                    }
                    Text("绩效待建立基线；校准前区间不可比")
                }
                Section("原报价参考（不进当前估值）") {
                    ForEach(account.positions) { p in
                        if let quote = vm.quotes[p.id], QuoteValidation.currentPrice(quote) == nil {
                            Text("\(p.code) · \(QuoteValidation.priceText(quote.price)) · \(DataFreshness.timeText(quote.quoteTime))")
                        }
                    }
                }
            } else { Text("账户市场币种待核对或原账异常，不能合计估值") }
        }.navigationTitle("账户风险报告")
    }
}

struct BacktestReportView: View {
    let result: BacktestResult
    let stock: StockRef
    let strategy: Strategy
    var body: some View {
        Form {
            Section("\(stock.name) · \(strategy.rawValue)") {
                Text("\(result.startDate) 至 \(result.endDate) · \(result.bars)个交易日")
                Text(result.conclusion)
                LabeledContent("累计收益（扣费后）", value: pctText(result.totalReturnPct))
                LabeledContent("同期持有", value: pctText(result.benchmarkPct))
                LabeledContent("最大回撤", value: pctText(result.maxDrawdownPct))
                LabeledContent("已平仓次数", value: "\(result.closedTrades)")
                Text(result.diagnosis)
                Text(stock.market == .hk ? Backtester.feeNoteHK : Backtester.feeNote)
                Text("同一次实际回测结果；后30%仅时段参考，不冒充独立选参验证。历史表现不代表未来。")
            }
        }.navigationTitle("回测报告")
    }
}

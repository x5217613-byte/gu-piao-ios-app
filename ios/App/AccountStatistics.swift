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
        AppPage(title: "组合风险") {
            if let account = vm.accounts.first(where: { $0.id == accountID }),
               vm.accountSafety[accountID]?.migration == .confirmed,
               let currency = vm.accountSafety[accountID]?.currency,
               let value = AccountStatistics.calculate(cash: account.cash, currency: currency, positions: account.positions.map({ p in
                   StatisticHolding(code: p.code, shares: p.shares, currency: p.market.currencyCode,
                       currentPrice: QuoteValidation.currentPrice(vm.quotes[p.id]))
               })) {
                Text("\(account.name) · \(currency)").font(.headline)
                Text("有效报价覆盖 \(value.pricedCount)/\(value.totalCount) 只（按只数）").font(.caption).foregroundStyle(.secondary)
                if let equity = value.equity, equity > 0 {
                    let ordered = account.positions.sorted { a, b in
                        (QuoteValidation.currentPrice(vm.quotes[a.id]) ?? 0) * Double(a.shares) > (QuoteValidation.currentPrice(vm.quotes[b.id]) ?? 0) * Double(b.shares)
                    }
                    SpaceCard {
                        if let top = ordered.first, let price = QuoteValidation.currentPrice(vm.quotes[top.id]) {
                            Label("结论：单股最高占总资产 \(String(format: "%.1f%%", price * Double(top.shares) / equity * 100))", systemImage: "exclamationmark.triangle").font(.title2.weight(.semibold))
                                .padding().background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                            Text(top.name).foregroundStyle(.secondary)
                        } else { Text("当前空仓，资产为现金").font(.headline) }
                        Text("总资产 \(vm.accountMoney(equity, account: account))；现金已计入分母").font(.subheadline)
                    }
                    SpaceCard {
                        Text("集中度 · 同一账户").font(.headline)
                        ForEach(ordered) { position in
                            if let price = QuoteValidation.currentPrice(vm.quotes[position.id]) {
                                let fraction = price * Double(position.shares) / equity
                                HStack { Text(position.name); Spacer(); Text(String(format: "%.1f%%", fraction * 100)).monospacedDigit() }
                                ProgressView(value: min(1, max(0, fraction))).tint(.blue)
                            }
                        }
                        LabeledContent("现金", value: "\(String(format: "%.1f%%", account.cash / equity * 100)) · \(vm.accountMoney(account.cash, account: account))")
                    }
                    SpaceCard {
                        Text("假设全部持仓一起下跌").font(.headline)
                        ForEach([5, 10], id: \.self) { drop in
                            let loss = value.knownMarketValue * Double(drop) / 100
                            LabeledContent("下跌\(drop)%", value: "−\(vm.accountMoney(loss, account: account))")
                            Text("总资产约 −\(String(format: "%.1f%%", loss / equity * 100))").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text("只改变持仓价格，现金不变；未计额外交易费用。这是情景测算，不是未来概率或预测。") .font(.caption).foregroundStyle(.secondary)
                    }
                    NavigationLink {
                        AppPage(title: "同币持仓明细") {
                            Text("\(currency) · 总资产含现金 \(vm.accountMoney(equity, account: account))")
                            ForEach(ordered) { position in
                                if let price = QuoteValidation.currentPrice(vm.quotes[position.id]) {
                                    LabeledContent(position.name, value: "\(position.shares)股 · \(vm.accountMoney(price * Double(position.shares), account: account))")
                                }
                            }
                            LabeledContent("现金", value: vm.accountMoney(account.cash, account: account))
                        }
                    } label: { Label("查看持仓明细", systemImage: "doc.text") }
                    NavigationLink {
                        AppPage(title: "情景依据") {
                            Text("仅对本账户同币种有效估值持仓施加统一价格跌幅，现金保持不变；不合并CNY与HKD。")
                            Text("损失 = 有效持仓市值 × 跌幅；总资产变化比例 = 损失 ÷（现金 + 全部有效持仓市值）。缺任一持仓有效价格则不输出精确占比。")
                            Text("市值 \(vm.accountMoney(value.knownMarketValue, account: account))；现金 \(vm.accountMoney(account.cash, account: account))")
                            Text("5%损失 \(vm.accountMoney(value.knownMarketValue * 0.05, account: account))；10%损失 \(vm.accountMoney(value.knownMarketValue * 0.1, account: account))")
                            Text("未模拟卖出、交易成本、流动性、停牌或相关性变化；没有未来概率，不作预测。")
                        }
                    } label: { Label("查看情景依据", systemImage: "book") }
                } else if value.equity == 0 {
                    SpaceCard {
                        Text("当前总资产为零").font(.headline)
                        Text(vm.accountMoney(0, account: account))
                        Text("没有持仓或现金，不计算占比与下跌比例。").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    SpaceCard {
                        Text("总资产待完整有效估值").font(.headline)
                        Text("已知资产下限 \(vm.accountMoney(account.cash + value.knownMarketValue, account: account))")
                        Text("不拿成本或旧报价补缺价，不计算精确集中度。").foregroundStyle(.secondary)
                    }
                }
                DisclosureGroup("原报价参考 · 不进当前估值") {
                    ForEach(account.positions) { p in
                        if let quote = vm.quotes[p.id], QuoteValidation.currentPrice(quote) == nil {
                            Text("\(p.code) · \(QuoteValidation.priceText(quote.price)) · \(DataFreshness.timeText(quote.quoteTime))")
                        }
                    }
                }
                NavigationLink("查看对应账户") { AccountDetailPage(context: AccountPageContext(accountID: account.id)) }.buttonStyle(PrimaryPageButtonStyle())
            } else { DataStateView(state: .empty, title: "账户市场币种待核对", detail: "原账异常或币种未明时不能合计估值。") }
        }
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

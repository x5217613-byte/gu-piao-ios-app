import SwiftUI

/// Session-only evidence, never persisted into an account or used by signal engines.
struct ResearchHistoryEvidence {
    let stockID: String
    let lines: [KLine]
    let source: String
    let fetchedAt: Date?
}
struct ResearchCashEvidence {
    let stockID: String
    let currency: String
    let result: CashBacktestResult
    let windows: [CashValidationWindow]
    let source: String
    let fetchedAt: Date
    let computedAt: Date
}
struct ResearchTrendEvidence {
    let stockID: String
    let result: TrendAssessment
    let observations: Int
    let source: String
    let fetchedAt: Date
}
struct ResearchEvidence {
    let price: Double?
    let volatility: Double?
    let trendText: String?
    let cash: ResearchCashEvidence?
    let missing: [String]

    static func make(stock: StockRef, quote: Quote?, history: ResearchHistoryEvidence?, trend: ResearchTrendEvidence?, cash: ResearchCashEvidence?, now: Date) -> ResearchEvidence {
        var missing: [String] = []
        let today = BacktestDate.text(now)
        let price = quote?.id == stock.id && quote?.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? QuoteValidation.currentPrice(quote, now: now) : nil
        if price == nil { missing.append("当前报价缺失、过期、冲突或来源时间未知；不显示为有效当前价。") }
        var volatility: Double?
        if let history, history.stockID == stock.id, !history.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let fetchedAt = history.fetchedAt, fetchedAt <= now,
           !history.lines.isEmpty,
           history.lines.allSatisfy({ CashBacktestParameters.validDate($0.date) && $0.date <= today && $0.date <= BacktestDate.text(fetchedAt) }),
           zip(history.lines, history.lines.dropFirst()).allSatisfy({ $0.0.date < $0.1.date }) {
            volatility = HealthFacts.volatilityPct(history.lines.map(\.close))
        }
        if volatility == nil { missing.append("本会话未取得可追溯的21日以上体检历史；不填波动或行业排名。") }
        var trendText: String?
        if let trend, trend.stockID == stock.id, !trend.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           trend.fetchedAt <= now, price != nil,
           CashBacktestParameters.validDate(trend.result.asOf), trend.result.asOf <= today,
           trend.result.asOf <= BacktestDate.text(trend.fetchedAt),
           quote?.id == stock.id, TrendProbability.blockReason(quote: quote, now: now) == nil {
            trendText = trend.result.summaryText
        }
        if trendText == nil { missing.append("未取得日期明确且通过原统计守卫的相似历史结果；不补样本或占比。") }
        var acceptedCash: ResearchCashEvidence?
        if let cash, cash.stockID == stock.id, cash.currency == stock.market.currencyCode,
           !cash.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, cash.fetchedAt <= cash.computedAt, cash.computedAt <= now,
           (try? cash.result.parameters.validated()) != nil,
           cash.result.parameters.endDate <= today, !cash.result.days.isEmpty,
           cash.result.days.allSatisfy({ CashBacktestParameters.validDate($0.date) && $0.date <= today && $0.date <= BacktestDate.text(cash.fetchedAt) }),
           cash.windows.allSatisfy({ validWindow($0, parent: cash.result) }) {
            acceptedCash = cash
        }
        if acceptedCash == nil { missing.append("本会话尚无此标的、同币种且来源日期与分段口径合格的现金回测结果；未计算或口径不符不填收益。") }
        missing.append("完整财务、成交量历史与统一评分未接入；不把缺项填成中性分。")
        return ResearchEvidence(price: price, volatility: volatility, trendText: trendText, cash: acceptedCash, missing: missing)
    }
    var hasEvidence: Bool { price != nil || volatility != nil || trendText != nil || cash != nil }
    private static func validWindow(_ window: CashValidationWindow, parent: CashBacktestResult) -> Bool {
        guard parent.strategy == .dualMA else { return false }
        let p = parent.parameters, train = window.training.parameters, test = window.validation.parameters
        guard train.endDate < test.startDate, train.startDate >= p.startDate, test.endDate <= p.endDate else { return false }
        for result in [window.training, window.validation] {
            let value = result.parameters
            guard (try? value.validated()) != nil, result.strategy == .dualMA,
                  result.movingAverage == window.chosen,
                  value.initialCash == p.initialCash, value.feeRate == p.feeRate,
                  value.slippageRate == p.slippageRate, value.lotSize == p.lotSize,
                  value.lotConfirmation == p.lotConfirmation, !result.days.isEmpty,
                  result.days.allSatisfy({ CashBacktestParameters.validDate($0.date) && $0.date >= value.startDate && $0.date <= value.endDate }) else { return false }
        }
        return true
    }
}

@MainActor
struct ResearchEvidenceReportPage: View {
    @EnvironmentObject var vm: AppViewModel
    let stock: StockRef
    private var quote: Quote? { vm.quotes[stock.id] }
    private var history: ResearchHistoryEvidence? { vm.researchHistories[stock.id] }
    private var evidence: ResearchEvidence {
        ResearchEvidence.make(stock: stock, quote: quote, history: history, trend: vm.researchTrendResults[stock.id], cash: vm.researchCashResults[stock.id], now: Date())
    }
    var body: some View {
        AppPage(title: "综合证据报告") {
            Text("\(stock.name) · \(stock.displayCode) · \(stock.market.currencyCode)").font(.title3.weight(.semibold))
            Text("只读已有部分证据，不评分、不预测、不推荐买卖；不写入账户，不触发信号、模拟或提醒。")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("研究快照只保留本次会话；重启清空，不是持久研究日志。") .font(.caption).foregroundStyle(.secondary)
            Text(evidence.hasEvidence ? "已有部分证据；各结果按原时点独立查看" : "暂时没有可用证据，请先取得有效行情或运行原研究页面。")
                .font(.headline).accessibilityIdentifier("research-evidence-summary")
            facts
            statistics
            sources
            SpaceCard {
                Text("缺失与实验限制").font(.headline)
                ForEach(evidence.missing, id: \.self) { Text($0).font(.subheadline) }
                Text("不同币种不合计，不用汇率猜换算；行情、历史统计与回测的时点不同，不合成精确跨时点结论。历史统计不代表未来。")
                Text(CashBacktestResult.executionNote).font(.caption)
                Text("历史单源未双源核实，缺OHLC、停牌可成交信息与分红复权股数；不能当真实成交保证。") .font(.caption)
            }
            SpaceCard {
                Text("原结果与参数入口").font(.headline)
                AHResearchEntry(stock: stock)
                NavigationLink("查看原体检") { StockHealthPage(context: StockPageContext(stock: stock)) }.frame(minHeight: 44)
                NavigationLink("查看原相似历史") { SimilarHistoryPage(context: StockPageContext(stock: stock)) }.frame(minHeight: 44)
                NavigationLink("查看原仓位风险") { StockPositionRiskPage(context: StockPageContext(stock: stock)) }.frame(minHeight: 44)
                if let cash = evidence.cash {
                    NavigationLink("查看原现金回测结果") { CashBacktestReportPage(result: cash.result, windows: cash.windows, stock: stock, source: cash.source) }.frame(minHeight: 44)
                    NavigationLink("查看原现金样本外结果") { CashValidationPage(windows: cash.windows, strategy: cash.result.strategy, stock: stock, source: cash.source) }.frame(minHeight: 44)
                } else {
                    NavigationLink("配置并运行此标的回测") { BacktestView(initialStock: stock) }.frame(minHeight: 44)
                    Text("尚无该次现金样本外结果，不用旧比例模型替代。") .font(.caption)
                }
            }
        }
    }
    private var facts: some View {
        SpaceCard {
            Text("已知事实").font(.headline)
            if let price = evidence.price { Text("有效当前价 \(QuoteValidation.priceText(price)) \(stock.market.currencyCode)").accessibilityIdentifier("research-evidence-price") }
            else { Text("有效当前价不可用；旧参考不作为当前事实。") }
            Text("以下账户逐户、逐币种列示原账事实，不跨户合计；精确估值请看原仓位风险。") .font(.caption)
            ForEach(vm.accounts.filter { $0.positions.contains { $0.id == stock.id } }) { account in
                Text("账户：\(account.name) · 币种\(vm.accountSafety[account.id]?.currency ?? "未知")")
                if vm.accountSafety[account.id]?.migration == .confirmed && vm.accountSafety[account.id]?.currency == stock.market.currencyCode {
                    Text("账面现金：\(String(format: "%.2f", account.cash)) \(stock.market.currencyCode)；不是与历史回测共时点的总资产。")
                } else { Text("账户币种未确认或与标的币种不同，不展示精确金额或合计。") }
                if let position = account.positions.first(where: { $0.id == stock.id }) { Text("原账持有 \(position.shares)股 · \(position.market.currencyCode)") }
            }
        }
    }
    private var statistics: some View {
        SpaceCard {
            Text("原有统计与实际参数").font(.headline)
            if let value = evidence.volatility { Text("历史截至\(history?.lines.last?.date ?? "未知")：日收益年化波动 \(String(format: "%.2f%%", value))；沿用体检252日假设，非当前行情事实或未来风险概率。") }
            if let trend = evidence.trendText {
                Text("历史相似统计截至\(vm.researchTrendResults[stock.id]?.result.asOf ?? "未知")，独立于当前行情时点。") .font(.caption)
                Text(trend)
            }
            if let cash = evidence.cash {
                let p = cash.result.parameters
                Text("现金回测 · \(cash.result.strategy.rawValue) · \(cash.currency)")
                if let ma = cash.result.movingAverage { Text("实际计算参数：\(ma.text)") }
                Text("\(p.startDate) 至 \(p.endDate)；初始资金\(String(format: "%.2f", p.initialCash))；整手\(p.lotSize ?? 0)股（\(p.lotConfirmation)）")
                Text("每边费用\(String(format: "%.4f%%", p.feeRate * 100))；滑点\(String(format: "%.4f%%", p.slippageRate * 100))")
                Text("原结果期末资产 \(String(format: "%.2f", cash.result.finalEquity)) \(cash.currency)；费用\(String(format: "%.2f", cash.result.fees))；滑点成本\(String(format: "%.2f", cash.result.slippageCost))")
                    .accessibilityIdentifier("research-evidence-cash")
                Text("样本外分段\(cash.windows.count)段，沿用该次实际参数；未运行则不生成分段。") .font(.caption)
                Text(CashBacktestResult.feeNote).font(.caption)
            }
        }
    }
    private var sources: some View {
        DisclosureGroup("展开来源与时刻") {
            Text("来源不是抓取时刻；以下各时点独立，未知保持未知。") .font(.caption)
            Text("来源记录用于诊断，不代表全部可用；统计通过各自守卫后才在上方显示。") .font(.caption)
            Text("行情来源：\(quote?.source.isEmpty == false ? quote!.source : "未知")")
            Text("行情源时刻：\(DataFreshness.timeText(quote?.quoteTime))；抓取：\(DataFreshness.timeText(quote?.fetchedAt))")
            if let q = quote { Text(q.crossNote) }
            if let history {
                Text("体检历史来源：\(history.source)；截至\(history.lines.last?.date ?? "未知")；抓取\(DataFreshness.timeText(history.fetchedAt))")
            } else { Text("体检历史来源/日期：本会话尚未取得") }
            if let trend = vm.researchTrendResults[stock.id] {
                Text("相似历史来源：\(trend.source)；截至\(trend.result.asOf)；抓取\(DataFreshness.timeText(trend.fetchedAt))；原输入\(trend.observations)条收盘，之后5交易日、样本不足20不报占比。")
            } else { Text("相似历史来源/日期/抓取：本会话尚未取得") }
            if let cash = evidence.cash { Text("回测来源：\(cash.source)；历史截至\(cash.result.days.last?.date ?? "未知")；抓取\(DataFreshness.timeText(cash.fetchedAt))；计算\(DataFreshness.timeText(cash.computedAt))") }
        }.accessibilityIdentifier("research-evidence-sources")
    }
}

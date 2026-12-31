import Foundation

// MARK: - 仓位风险计算：只算“最多能买多少不超风险预算”，不作买卖建议
// A股100股一手；港股已确认每手按确认值，未确认时100股只作明确标注的情景估算
// （保守口径假设），与正式模拟账分开、绝不驱动模拟成交。费用计入风险与资金占用。

struct PositionSizeResult {
    var lots: Int
    var shares: Int
    var amount: Double          // 买入金额（不含费）
    var buyFee: Double
    var totalCost: Double       // 金额+买入费用
    var lossAtInvalidation: Double  // 到失效价预计亏损（含买卖费用估算）
    var riskBudget: Double
    var note: String
}

enum PositionSizer {
    /// - totalCapital: 总资金（与股票同币种口径）
    /// - riskAmount: 可接受亏损金额；与 riskPct 二选一，riskAmount 优先
    /// - entryPrice: 计划买入价；invalidationPrice: 判断失效价（低于买入价）
    /// - volatilityPct: 用波动估算失效距离时传百分比（如 5 表示失效价=买入价×95%）
    static func calculate(totalCapital: Double, riskAmount: Double? = nil,
                          riskPct: Double? = nil, entryPrice: Double,
                          invalidationPrice: Double? = nil,
                          volatilityPct: Double? = nil,
                          market: StockMarket, isETF: Bool = false,
                          confirmedLotSize: Int? = nil) -> PositionSizeResult? {
        guard totalCapital > 0, entryPrice > 0 else { return nil }
        let budget = riskAmount ?? riskPct.map { totalCapital * $0 / 100 } ?? 0
        guard budget > 0 else { return nil }
        let invalid: Double
        if let invalidationPrice, invalidationPrice > 0 {
            invalid = invalidationPrice
        } else if let volatilityPct, volatilityPct > 0, volatilityPct < 100 {
            invalid = entryPrice * (1 - volatilityPct / 100)
        } else {
            return nil
        }
        guard invalid < entryPrice else { return nil }
        let lot = (market == .hk ? confirmedLotSize : nil) ?? MarketRules.lotSize(market: market)
        let perShareRisk = entryPrice - invalid
        // 先按风险粗算手数，再逐手下调直到资金与风险（含费用）都装得下
        var lots = Int(budget / (perShareRisk * Double(lot)))
        lots = min(lots, Int(totalCapital / (entryPrice * Double(lot))) + 1)
        while lots > 0 {
            let shares = lots * lot
            let amount = Double(shares) * entryPrice
            let buyFee = MarketRules.fee(amount: amount, buy: true, market: market, isETF: isETF)
            let sellAmount = Double(shares) * invalid
            let sellFee = MarketRules.fee(amount: sellAmount, buy: false, market: market, isETF: isETF)
            let loss = Double(shares) * perShareRisk + buyFee + sellFee
            if amount + buyFee <= totalCapital && loss <= budget {
                return PositionSizeResult(
                    lots: lots, shares: shares, amount: amount, buyFee: buyFee,
                    totalCost: amount + buyFee, lossAtInvalidation: loss,
                    riskBudget: budget,
                    note: "\(market == .hk && confirmedLotSize == nil ? "情景估算（假设100股一手、保守口径，真实每手可能不同；每手未确认，与正式模拟账分开，不驱动模拟成交）：" : "")按\(market.displayName)\(lot)股一手取整\(market == .hk && confirmedLotSize != nil ? "（每手已由你确认）" : "")，费用估算已计入\(market == .hk ? "（港股按统一口径估算：佣金最低5港元、印花税双边向上取整、征费各计至仙）" : "")。只是仓位上限测算，不是买卖建议；实际亏损可能超过失效价测算（跳空/停牌/滑点）。")
            }
            lots -= 1
        }
        return PositionSizeResult(
            lots: 0, shares: 0, amount: 0, buyFee: 0, totalCost: 0,
            lossAtInvalidation: 0, riskBudget: budget,
            note: "\(market == .hk && confirmedLotSize == nil ? "情景估算（假设100股一手、保守口径，与正式模拟账分开，不驱动模拟成交）：" : "")\(market == .hk && confirmedLotSize != nil ? "每手已由你确认。" : "")按这个风险预算连一手都装不下（\(lot)股一手取整、费用估算计入后超预算或超总资金）。只是测算，不是买卖建议。")
    }
}

// MARK: - 提醒去重：同股票同类型同日/同事件只一条，不刷屏

enum ReminderDedup {
    /// dedupKey 形如 trend-invalid:HK:00700:2026-12-31:偏强>偏弱 /
    /// ann:600519:2026-12-31:标题 / data-conflict:A:510300:2026-12-31
    static func shouldAdd(existing: [ReminderItem], text: String,
                          date: String, dedupKey: String?) -> Bool {
        if let dedupKey, !dedupKey.isEmpty {
            return !existing.contains { $0.dedupKey == dedupKey }
        }
        return !existing.contains { $0.text == text && $0.date == date }
    }
}

// MARK: - 交易复盘：按当时信号/趋势分组看事后方向对错
// 旧流水没有记录信号/趋势的如实归入「未记录」，不倒推编造。

struct ReviewGroupStat: Identifiable {
    var group: String       // 如 信号·要买 / 趋势·偏强 / 未记录
    var samples: Int
    var correct: Int
    var winRatePct: Double { samples > 0 ? Double(correct) / Double(samples) * 100 : 0 }
    var id: String { group }
}

enum TradeReview {
    /// 事后方向是否与当时动作一致：买入后现价高于成交价、卖出后现价低于成交价算对。
    /// 这是方向统计，不是盈亏统计（不含费用/仓位/持有期差异）。
    static func isCorrect(trade: TradeRecord, currentPrice: Double) -> Bool? {
        guard currentPrice > 0, trade.price > 0 else { return nil }
        if trade.side.contains("买入") { return currentPrice > trade.price }
        if trade.side.contains("卖出") { return currentPrice < trade.price }
        return nil
    }

    static func stats(accounts: [PaperAccount],
                      currentPrices: [String: Double]) -> [ReviewGroupStat] {
        var buckets: [String: (samples: Int, correct: Int)] = [:]
        func add(_ group: String, _ correct: Bool) {
            var b = buckets[group] ?? (0, 0)
            b.samples += 1
            if correct { b.correct += 1 }
            buckets[group] = b
        }
        for account in accounts {
            for trade in account.trades {
                let key = "\((trade.market ?? .a).rawValue):\(trade.code)"
                guard let price = currentPrices[key],
                      let correct = isCorrect(trade: trade, currentPrice: price)
                else { continue }
                if let signal = trade.signalAction, !signal.isEmpty {
                    add("信号·\(signal)", correct)
                }
                if let bias = trade.trendBias, !bias.isEmpty {
                    add("趋势·\(bias)", correct)
                }
                if (trade.signalAction ?? "").isEmpty && (trade.trendBias ?? "").isEmpty {
                    add("未记录（旧流水）", correct)
                }
            }
        }
        let order = ["信号·要买", "信号·要卖", "信号·不动",
                     "趋势·偏强", "趋势·偏弱", "趋势·中性", "未记录（旧流水）"]
        return buckets.map { ReviewGroupStat(group: $0.key, samples: $0.value.samples,
                                             correct: $0.value.correct) }
            .sorted {
                (order.firstIndex(of: $0.group) ?? 99) < (order.firstIndex(of: $1.group) ?? 99)
            }
    }

    static func summaryLines(accounts: [PaperAccount],
                             currentPrices: [String: Double]) -> [String] {
        let totalTrades = accounts.reduce(0) { $0 + $1.trades.count }
        if totalTrades == 0 {
            return ["还没有模拟成交记录。买卖时会自动记下当时信号、历史相似走势和理由，之后在这里复盘。"]
        }
        let stats = stats(accounts: accounts, currentPrices: currentPrices)
        if stats.isEmpty {
            return ["有\(totalTrades)笔模拟成交，但现在拿不到对应现价，暂时算不了事后对错，刷新行情后再看。"]
        }
        var lines = stats.map {
            "\($0.group)：样本\($0.samples)笔，事后方向对\($0.correct)笔（\(String(format: "%.0f%%", $0.winRatePct))）"
        }
        lines.append("口径：买入后现价高于成交价、卖出后现价低于成交价算方向对；这是方向统计不是盈亏统计，样本少时参考价值有限。旧流水没记信号/趋势的归入「未记录」，不倒推。")
        return lines
    }
}

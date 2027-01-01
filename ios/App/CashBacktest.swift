import Foundation

struct CashBacktestParameters: Equatable {
    var startDate: String
    var endDate: String
    var initialCash: Double
    /// All-in scenario rate charged on EACH side, not a round-trip total.
    var feeRate: Double
    var slippageRate: Double
    var lotSize: Int?
    var lotConfirmation: String

    func validated() throws -> CashBacktestParameters {
        guard Self.validDate(startDate), Self.validDate(endDate), startDate <= endDate else {
            throw CashBacktestError.invalid("起止日期无效或顺序错误")
        }
        guard initialCash.isFinite, initialCash >= 0.01, initialCash <= 1e12,
              abs(initialCash * 100 - (initialCash * 100).rounded()) < 0.001 else {
            throw CashBacktestError.invalid("初始资金须为0.01至1万亿，最多两位小数")
        }
        guard feeRate.isFinite, feeRate >= 0, feeRate < 1,
              slippageRate.isFinite, slippageRate >= 0, slippageRate < 1 else {
            throw CashBacktestError.invalid("单边费率和滑点须为0%至小于100%")
        }
        guard let lotSize, lotSize > 0, lotSize <= 1_000_000,
              !lotConfirmation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CashBacktestError.invalid("交易单位未确认，不默认100股，不计算")
        }
        return self
    }
    static func validDate(_ value: String) -> Bool {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"; format.isLenient = false
        guard value.count == 10, let date = format.date(from: value) else { return false }
        return format.string(from: date) == value
    }
}

enum CashBacktestError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case let .invalid(message) = self { return message }; return nil }
}

struct CashMAParameters: Equatable {
    let fast: Int
    let slow: Int
    var text: String { "双均线\(fast)/\(slow)" }
}
struct CashBacktestTrade: Identifiable, Equatable {
    let signalDate: String
    let date: String
    let buying: Bool
    let shares: Int
    let referenceClose: Double
    let executionPrice: Double
    let gross: Double
    let fee: Double
    let slippageCost: Double
    let cashAfter: Double
    let sharesAfter: Int
    var id: String { date }
}
struct CashBacktestDay: Identifiable, Equatable {
    let date: String
    let cash: Double
    let shares: Int
    let close: Double
    let equity: Double
    let note: String
    var id: String { date }
}
struct CashBacktestResult {
    let parameters: CashBacktestParameters
    let strategy: Strategy
    let movingAverage: CashMAParameters?
    let days: [CashBacktestDay]
    let trades: [CashBacktestTrade]
    let maxDrawdownPct: Double
    var benchmark: CashBenchmarkResult? = nil
    var finalEquity: Double { days.last?.equity ?? parameters.initialCash }
    var returnPct: Double { (finalEquity / parameters.initialCash - 1) * 100 }
    var fees: Double { trades.reduce(0) { $0 + $1.fee } }
    var slippageCost: Double { trades.reduce(0) { $0 + $1.slippageCost } }
    static let executionNote = "研究成交假设：前一交易日收盘后生成信号，下一交易日收盘价买入加滑点、卖出减滑点；不按前日收盘成交、不提前获得当日涨幅。仅有前复权收盘数据，不代表真实开盘价或可成交量；未模拟停牌、涨跌停、分红现金及复权股数变化。期末按收盘价估值，不强制平仓。"
    static let feeNote = "手续费为自定义全部费用情景率，每次买入、卖出各收一次（单边），不是往返合计；成交金额四舍五入至分，费用向上取整至分。滑点计入成交价，不再重复扣现金。不是券商实际税费规则。"
}

struct CashBenchmarkResult {
    let days: [CashBacktestDay]
    let trades: [CashBacktestTrade]
    let initialCash: Double
    var finalEquity: Double { days.last?.equity ?? initialCash }
    var returnPct: Double { (finalEquity / initialCash - 1) * 100 }
    static let note = "基准为预先固定买入持有：同一历史、起止区间、初始现金、整手及每边费用滑点；在区间首个有前日观测的收盘尝试买入，之后只持有，不择时。资金不足则保留现金，期末不强平、不扣假想卖出费。不是无成本指数收益。"
}

enum CashBacktester {
    static func history(_ lines: [KLine], parameters: CashBacktestParameters) throws -> [KLine] {
        _ = try parameters.validated()
        guard !lines.isEmpty, lines.allSatisfy({ CashBacktestParameters.validDate($0.date) }),
              zip(lines, lines.dropFirst()).allSatisfy({ pair in pair.0.date < pair.1.date }) else {
            throw CashBacktestError.invalid("历史日期缺失、重复或未按时间递增")
        }
        let prefix = lines.filter { $0.date <= parameters.endDate }
        guard prefix.allSatisfy({ $0.close.isFinite && $0.close > 0 && $0.close <= 1e12 }),
              prefix.filter({ $0.date >= parameters.startDate }).count >= 2 else {
            throw CashBacktestError.invalid("所选区间不足两个有效交易日，或历史价格无效；不外推、不补造数据")
        }
        return prefix
    }

    static func run(lines: [KLine], parameters: CashBacktestParameters, strategy: Strategy,
                    movingAverage: CashMAParameters? = nil) throws -> CashBacktestResult {
        guard strategy != .grid && strategy != .dca else {
            throw CashBacktestError.invalid("网格和定投尚无真实挂单/定期现金流模型，当前现金回测不支持")
        }
        let prefix = try history(lines, parameters: parameters)
        let closes = prefix.map(\.close)
        let signals: [Bool]
        if let movingAverage {
            guard strategy == .dualMA, movingAverage.fast > 0, movingAverage.fast < movingAverage.slow else {
                throw CashBacktestError.invalid("均线参数无效")
            }
            signals = maSignals(closes, parameters: movingAverage)
        } else { signals = Backtester.positionSignals(closes: closes, strategy: strategy) }
        var result = try execute(lines: prefix, signals: signals, parameters: parameters,
                                 strategy: strategy, movingAverage: movingAverage)
        let holding = try execute(lines: prefix, signals: Array(repeating: true, count: prefix.count),
                                  parameters: parameters, strategy: strategy, singleBuyAttempt: true)
        result.benchmark = CashBenchmarkResult(days: holding.days, trades: holding.trades, initialCash: parameters.initialCash)
        return result
    }

    static func maSignals(_ closes: [Double], parameters: CashMAParameters) -> [Bool] {
        closes.indices.map { i in
            guard i >= parameters.slow - 1 else { return false }
            let fast = closes[(i - parameters.fast + 1)...i].reduce(0, +) / Double(parameters.fast)
            let slow = closes[(i - parameters.slow + 1)...i].reduce(0, +) / Double(parameters.slow)
            return fast > slow
        }
    }

    /// Signals refer to the close of their own day. Execution ONLY reads i-1.
    /// Also used by deterministic execution tests; no production UI accepts supplied signals.
    static func execute(lines: [KLine], signals: [Bool], parameters: CashBacktestParameters,
                        strategy: Strategy, movingAverage: CashMAParameters? = nil,
                        singleBuyAttempt: Bool = false) throws -> CashBacktestResult {
        _ = try parameters.validated()
        guard lines.count == signals.count, let lot = parameters.lotSize else { throw CashBacktestError.invalid("信号或交易单位无效") }
        var cash = parameters.initialCash, shares = 0
        var days: [CashBacktestDay] = [], trades: [CashBacktestTrade] = []
        var peak = cash, drawdown = 0.0
        var attemptedBuy = false
        func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        func fee(_ gross: Double) -> Double { ceil(gross * parameters.feeRate * 100 - 1e-9) / 100 }
        for i in lines.indices where lines[i].date >= parameters.startDate && lines[i].date <= parameters.endDate {
            let line = lines[i]
            var note = i == 0 ? "首日无前日信号，不成交" : "保持现金或原持仓"
            if i > 0 {
                let buying = signals[i - 1]
                if (buying && shares == 0 && !(singleBuyAttempt && attemptedBuy)) || (!buying && shares > 0) {
                    if buying { attemptedBuy = true }
                    let price = line.close * (1 + (buying ? parameters.slippageRate : -parameters.slippageRate))
                    let affordableLots = floor(cash / (price * (1 + parameters.feeRate)) / Double(lot))
                    guard price.isFinite, price > 0, affordableLots.isFinite,
                          affordableLots < Double(Int.max / lot) else { throw CashBacktestError.invalid("成交金额或股数超出计算范围") }
                    var quantity = buying ? Int(max(0, affordableLots)) * lot : shares
                    while buying && quantity > 0 && cents(Double(quantity) * price) + fee(cents(Double(quantity) * price)) > cash {
                        quantity -= lot
                    }
                    if quantity > 0 {
                        let gross = cents(Double(quantity) * price), cost = fee(gross)
                        let nextCash = cents(cash + (buying ? -gross - cost : gross - cost))
                        guard nextCash >= 0, nextCash.isFinite else { throw CashBacktestError.invalid("现金不足，拒绝透支") }
                        cash = nextCash; shares = buying ? quantity : 0
                        trades.append(CashBacktestTrade(signalDate: lines[i - 1].date, date: line.date,
                            buying: buying, shares: quantity, referenceClose: line.close, executionPrice: price,
                            gross: gross, fee: cost, slippageCost: Double(quantity) * abs(price - line.close),
                            cashAfter: cash, sharesAfter: shares))
                        note = buying ? "按确认整手买入" : "卖出全部模型持仓"
                    } else { note = "资金不足一手，未成交；不透支、不买碎股" }
                }
            }
            let equity = cash + Double(shares) * line.close
            guard equity.isFinite else { throw CashBacktestError.invalid("净值超出计算范围") }
            peak = max(peak, equity); drawdown = max(drawdown, (peak - equity) / peak)
            days.append(CashBacktestDay(date: line.date, cash: cash, shares: shares, close: line.close, equity: equity, note: note))
        }
        return CashBacktestResult(parameters: parameters, strategy: strategy, movingAverage: movingAverage,
                                  days: days, trades: trades, maxDrawdownPct: drawdown * 100)
    }
}

struct CashValidationWindow: Identifiable {
    let training: CashBacktestResult
    let validation: CashBacktestResult
    let chosen: CashMAParameters
    var id: String { validation.parameters.startDate }
}
enum CashWalkForward {
    /// Each window starts with the configured cash, with independent books.
    /// Do not compound/reset open holdings into an invented continuous portfolio.
    static func run(lines: [KLine], parameters: CashBacktestParameters,
                    trainDays: Int = 120, testDays: Int = 60) throws -> [CashValidationWindow] {
        let history = try CashBacktester.history(lines, parameters: parameters)
        let indices = history.indices.filter { history[$0].date >= parameters.startDate }
        guard trainDays >= 70, testDays >= 2, indices.count >= trainDays + testDays else { return [] }
        let candidates = [CashMAParameters(fast: 5, slow: 20), CashMAParameters(fast: 10, slow: 30),
                          CashMAParameters(fast: 5, slow: 60), CashMAParameters(fast: 10, slow: 60)]
        var windows: [CashValidationWindow] = []
        var offset = 0
        while offset + trainDays + testDays <= indices.count {
            let first = indices[offset], split = indices[offset + trainDays], last = indices[offset + trainDays + testDays - 1]
            var trainConfig = parameters
            trainConfig.startDate = history[first].date; trainConfig.endDate = history[split - 1].date
            // Candidate selection cannot access even the first validation close.
            let trainingHistory = Array(history[...(split - 1)])
            var best: (CashMAParameters, CashBacktestResult)?
            for candidate in candidates {
                let result = try CashBacktester.run(lines: trainingHistory, parameters: trainConfig, strategy: .dualMA, movingAverage: candidate)
                if best == nil || result.finalEquity > best!.1.finalEquity { best = (candidate, result) }
            }
            guard let best else { break }
            var testConfig = parameters
            testConfig.startDate = history[split].date; testConfig.endDate = history[last].date
            let test = try CashBacktester.run(lines: Array(history[...last]), parameters: testConfig, strategy: .dualMA, movingAverage: best.0)
            windows.append(CashValidationWindow(training: best.1, validation: test, chosen: best.0))
            offset += testDays
        }
        return windows
    }
}

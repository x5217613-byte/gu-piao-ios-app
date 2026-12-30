import Foundation

enum Strategy: String, CaseIterable, Identifiable {
    case dualMA = "双均线"
    case momentum = "动量择时"
    case rsi = "RSI"
    case macd = "MACD"
    case bollinger = "布林带"
    case turtle = "海龟突破"
    case grid = "网格"
    case dca = "定投"
    var id: String { rawValue }
    var plain: String {
        switch self {
        case .dualMA: return "短期均线在长期之上就持有"
        case .momentum: return "比60天前涨就持有"
        case .rsi: return "强弱指标偏强就持有"
        case .macd: return "MACD金叉持有、死叉空仓"
        case .bollinger: return "站上布林中轨持有"
        case .turtle: return "突破20日新高持有，跌破10日新低离场"
        case .grid: return "跌了分批买、涨了分批卖（简化）"
        case .dca: return "一直持有，相当于分批买入后拿住"
        }
    }
}

struct BacktestResult {
    var totalReturnPct: Double
    var annualPct: Double
    var maxDrawdownPct: Double
    var trades: Int
    var winRatePct: Double
    var equity: [Double]
    var holding: Bool
    var sharpe: Double = 0
    var diagnosis: String = ""
    var mcMedianPct: Double = 0
    var mcWorstPct: Double = 0
    var mcBestPct: Double = 0
}

/// 简化回测：全仓进出、双边费用0.15%近似；仅研究学习，不构成投资建议。
enum Backtester {
    static func run(closes: [Double], strategy: Strategy) -> BacktestResult? {
        guard closes.count > 70 else { return nil }
        let signals = positionSignals(closes: closes, strategy: strategy)
        var equity = 1.0, peak = 1.0, maxDD = 0.0
        var curve: [Double] = [1.0]
        var daily: [Double] = []
        var trades = 0, wins = 0
        var entryEquity: Double? = nil
        for i in 1..<closes.count {
            let before = equity
            let held = signals[i - 1]
            if held != (entryEquity != nil) {
                equity *= (1 - 0.0015)
                if held { entryEquity = equity; trades += 1 }
                else if let e = entryEquity { if equity > e { wins += 1 }; entryEquity = nil }
            }
            if held, closes[i - 1] > 0 { equity *= closes[i] / closes[i - 1] }
            daily.append(before > 0 ? equity / before - 1 : 0)
            peak = max(peak, equity)
            maxDD = max(maxDD, peak > 0 ? (peak - equity) / peak : 0)
            curve.append(equity)
        }
        let years = Double(closes.count) / 250.0
        let annual = years > 0 ? (pow(equity, 1 / years) - 1) * 100 : 0
        let mean = daily.isEmpty ? 0 : daily.reduce(0, +) / Double(daily.count)
        let variance = daily.isEmpty ? 0 : daily.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(daily.count)
        let sharpe = variance > 0 ? mean / sqrt(variance) * sqrt(250) : 0
        var r = BacktestResult(
            totalReturnPct: (equity - 1) * 100, annualPct: annual,
            maxDrawdownPct: -maxDD * 100, trades: trades,
            winRatePct: trades > 0 ? Double(wins) / Double(trades) * 100 : 0,
            equity: curve, holding: signals.last ?? false, sharpe: sharpe)
        r.diagnosis = diagnose(r, strategy: strategy)
        let mc = monteCarlo(daily: daily)
        r.mcMedianPct = mc.0; r.mcWorstPct = mc.1; r.mcBestPct = mc.2
        return r
    }

    static func diagnose(_ r: BacktestResult, strategy: Strategy) -> String {
        var parts: [String] = []
        if r.maxDrawdownPct < -30 { parts.append("回撤很大（\(Int(r.maxDrawdownPct))%），拿着会很难受") }
        else if r.maxDrawdownPct < -15 { parts.append("回撤中等，要能扛住\(Int(-r.maxDrawdownPct))%的下跌") }
        else { parts.append("回撤相对小") }
        if r.trades > 60 { parts.append("交易很频繁，费用和滑点会吃掉收益") }
        else if r.trades < 5 { parts.append("交易很少，结论靠少数几次，参考价值有限") }
        if r.winRatePct < 40 && r.trades >= 5 { parts.append("胜率偏低，靠少数大赚覆盖多次小亏") }
        if r.sharpe > 1 { parts.append("风险调整后表现不错") }
        else if r.sharpe < 0 { parts.append("这段时间这个打法没跑赢空仓") }
        parts.append("过去不代表以后，只作研究")
        return parts.joined(separator: "；") + "。"
    }

    /// 蒙特卡洛：把每日收益打乱重抽500次，看一年后收益分布（只看分布，不预测）
    static func monteCarlo(daily: [Double]) -> (Double, Double, Double) {
        guard daily.count > 30 else { return (0, 0, 0) }
        var finals: [Double] = []
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            var e = 1.0
            for _ in 0..<250 { e *= (1 + daily[Int.random(in: 0..<daily.count, using: &rng)]) }
            finals.append((e - 1) * 100)
        }
        finals.sort()
        return (finals[250], finals[25], finals[475])
    }

    /// 今天信号 + 大白话理由（双均线口径，与空间一致）
    static func todaySignal(closes: [Double]) -> (action: String, reason: String) {
        guard closes.count >= 21, let f = sma(closes, 5, closes.count - 1),
              let s = sma(closes, 20, closes.count - 1),
              let pf = sma(closes, 5, closes.count - 2),
              let ps = sma(closes, 20, closes.count - 2) else {
            return ("不动", "数据不够，先观察")
        }
        if pf <= ps && f > s { return ("要买", "短期均线刚上穿长期均线，趋势转强") }
        if pf >= ps && f < s { return ("要卖", "短期均线刚下穿长期均线，趋势转弱") }
        if f > s { return ("不动", "趋势偏强，继续拿着观察") }
        return ("不动", "趋势偏弱，空仓等待")
    }

    private static func sma(_ closes: [Double], _ n: Int, _ i: Int) -> Double? {
        guard i >= n - 1 else { return nil }
        return closes[(i - n + 1)...i].reduce(0, +) / Double(n)
    }

    private static func emaSeries(_ closes: [Double], _ n: Int) -> [Double] {
        let k = 2.0 / Double(n + 1)
        var out: [Double] = []
        var prev = closes.first ?? 0
        for (i, c) in closes.enumerated() {
            prev = i == 0 ? c : c * k + prev * (1 - k)
            out.append(prev)
        }
        return out
    }

    private static func positionSignals(closes: [Double], strategy: Strategy) -> [Bool] {
        switch strategy {
        case .macd:
            let fast = emaSeries(closes, 12), slow = emaSeries(closes, 26)
            let dif = zip(fast, slow).map(-)
            let dea = emaSeries(dif.map { $0 + 1000 }, 9).map { $0 - 1000 }
            return closes.indices.map { $0 >= 26 && dif[$0] > dea[$0] }
        case .turtle:
            var holding = false
            return closes.indices.map { i in
                if i >= 20 {
                    let hi = closes[(i - 20)..<i].max() ?? 0
                    let lo = closes[max(0, i - 10)..<i].min() ?? 0
                    if !holding && closes[i] > hi { holding = true }
                    else if holding && closes[i] < lo { holding = false }
                }
                return holding
            }
        case .grid, .dca:
            return closes.indices.map { $0 >= 20 }
        default:
            return closes.indices.map { i in
                switch strategy {
                case .dualMA:
                    guard let f = sma(closes, 5, i), let s = sma(closes, 20, i) else { return false }
                    return f > s
                case .momentum:
                    guard i >= 60 else { return false }
                    return closes[i] > closes[i - 60]
                case .rsi:
                    guard i >= 14 else { return false }
                    var gain = 0.0, loss = 0.0
                    for j in (i - 13)...i {
                        let d = closes[j] - closes[j - 1]
                        if d > 0 { gain += d } else { loss -= d }
                    }
                    let rsi = loss == 0 ? 100.0 : 100 - 100 / (1 + gain / loss)
                    return rsi > 50
                case .bollinger:
                    guard let mid = sma(closes, 20, i) else { return false }
                    return closes[i] > mid
                default:
                    return false
                }
            }
        }
    }
}

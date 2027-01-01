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

struct BacktestSwitchRecord: Identifiable {
    let index: Int
    let signalDate: String
    let returnDate: String
    let entering: Bool
    let referenceClose: Double
    let feeRate: Double
    let normalizedFee: Double
    var id: Int { index }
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
    // 可信度披露
    var startDate: String = ""
    var endDate: String = ""
    var bars: Int = 0
    var benchmarkPct: Double = 0      // 同期一直拿着（买入持有）收益
    var excessPct: Double = 0         // 策略减基准
    var laterSegmentPct: Double = 0   // 后30%时段策略收益（样本外参考）
    var closedTrades: Int = 0         // 已平仓次数，胜率按它算
    var conclusion: String = ""       // 一句话结论先行
    var switches: [BacktestSwitchRecord] = []
}

/// App比例净值近似（与空间整手/滑点模型不同）：前复权日线；信号在收盘后产生、次日才计收益；
/// 全仓进出、每次切换扣0.15%费用近似；未模拟滑点、涨跌停、停牌无法成交。
/// 仅研究学习，不构成投资建议，过去不代表以后。
enum Backtester {
    static let feeNote = "口径：前复权日线，信号收盘后产生、次日计收益；每次进出扣0.15%费用近似，未模拟滑点、涨跌停和停牌无法成交。"
    /// 港股回测每边费用率：按统一详细口径在10万港元折算约0.138%/边
    /// （137.70/100000≈0.00138）；小额最低佣金5港元与印花税向上取整
    /// 未逐笔模拟，小额交易实际费率会更高。
    static let feeRateHK = 0.00138
    static let feeNoteHK = "港股口径：前复权日线（港币，未做汇率换算），信号收盘后产生、次日计收益；港股无涨跌停、T+0。每手假设：回测按全仓比例进出、不按每手股数取整，每手未确认时结果只是情景估算、不代表能按该股数成交。费用估算：每次进出扣约0.138%（单边口径折算：佣金max(5港元, 0.025%)计至仙+印花税0.1%双边向上取整至港元+证监会0.0027%/会财局0.00015%/港交所0.00565%/CCASS0.0042%各计至仙；137.70港元只是10万港元单边模型示例、非通用费率，小额如100港元单边6.01港元、1500港元单边7.18港元；小额最低收费与印花税取整未逐笔模拟，小额实际费率更高，各券商不同），未模拟滑点和停牌无法成交。"
    static let mcNote = "蒙特卡洛是把历史每日收益打乱重抽500次看分布，假设以后和过去长得像；不是未来盈利概率。"

    static func run(closes: [Double], dates: [String] = [], strategy: Strategy,
                    feeRate: Double = 0.0015) -> BacktestResult? {
        guard closes.count > 70, closes.allSatisfy({ $0.isFinite && $0 > 0 }),
              dates.isEmpty || dates.count == closes.count, feeRate.isFinite, feeRate >= 0, feeRate < 1 else { return nil }
        let signals = positionSignals(closes: closes, strategy: strategy)
        var equity = 1.0, peak = 1.0, maxDD = 0.0
        var curve: [Double] = [1.0]
        var daily: [Double] = []
        var trades = 0, wins = 0, closed = 0
        var entryEquity: Double? = nil
        var switches: [BacktestSwitchRecord] = []
        for i in 1..<closes.count {
            let before = equity
            let held = signals[i - 1]
            if held != (entryEquity != nil) {
                switches.append(BacktestSwitchRecord(index: i, signalDate: dates.indices.contains(i - 1) ? dates[i - 1] : "第\(i)日",
                    returnDate: dates.indices.contains(i) ? dates[i] : "第\(i + 1)日", entering: held, referenceClose: closes[i - 1], feeRate: feeRate, normalizedFee: equity * feeRate))
                equity *= (1 - feeRate)
                if held { entryEquity = equity; trades += 1 }
                else if let e = entryEquity {
                    closed += 1
                    if equity > e { wins += 1 }
                    entryEquity = nil
                }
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
        guard equity.isFinite, annual.isFinite, sharpe.isFinite, curve.allSatisfy(\.isFinite) else { return nil }
        var r = BacktestResult(
            totalReturnPct: (equity - 1) * 100, annualPct: annual,
            maxDrawdownPct: -maxDD * 100, trades: trades,
            winRatePct: closed > 0 ? Double(wins) / Double(closed) * 100 : 0,
            equity: curve, holding: signals.last ?? false, sharpe: sharpe)
        r.closedTrades = closed
        r.switches = switches
        r.bars = closes.count
        r.startDate = dates.first ?? ""
        r.endDate = dates.last ?? ""
        // 基准：同期一直拿着不动
        if let first = closes.first, let last = closes.last, first > 0 {
            r.benchmarkPct = (last / first - 1) * 100
        }
        r.excessPct = r.totalReturnPct - r.benchmarkPct
        // 后30%时段表现：当样本外参考；反复改参数后它就不再是独立验证
        let split = Int(Double(curve.count) * 0.7)
        if split > 0 && split < curve.count && curve[split] > 0 {
            r.laterSegmentPct = (curve[curve.count - 1] / curve[split] - 1) * 100
        }
        r.conclusion = conclude(r, strategy: strategy)
        r.diagnosis = diagnose(r, strategy: strategy)
        let mc = monteCarlo(daily: daily)
        r.mcMedianPct = mc.0; r.mcWorstPct = mc.1; r.mcBestPct = mc.2
        return r
    }

    /// 一句话结论：先说跑没跑赢一直拿着，再说代价（回撤/次数）
    static func conclude(_ r: BacktestResult, strategy: Strategy) -> String {
        if strategy == .dca || strategy == .grid {
            return "结论：当前为简化比例仓位序列，未模拟定期现金流或实际网格挂单，不能作为真实定投或网格成交结果。"
        }
        let vs = r.excessPct >= 0
            ? "比一直拿着多赚 \(String(format: "%.1f", r.excessPct)) 个百分点"
            : "比一直拿着少赚 \(String(format: "%.1f", abs(r.excessPct))) 个百分点"
        return "结论：这段时间\(strategy.rawValue)\(vs)，最大回撤 \(String(format: "%.0f", abs(r.maxDrawdownPct)))%，开仓 \(r.trades) 次。过去不代表以后。"
    }

    static func diagnose(_ r: BacktestResult, strategy: Strategy) -> String {
        var parts: [String] = []
        if r.maxDrawdownPct < -30 { parts.append("回撤很大（\(Int(r.maxDrawdownPct))%），拿着会很难受") }
        else if r.maxDrawdownPct < -15 { parts.append("回撤中等，要能扛住\(Int(-r.maxDrawdownPct))%的下跌") }
        else { parts.append("回撤相对小") }
        if r.trades > 60 { parts.append("交易很频繁，费用和滑点会吃掉收益") }
        else if r.trades < 5 { parts.append("交易很少，结论靠少数几次，参考价值有限") }
        if r.winRatePct < 40 && r.closedTrades >= 5 { parts.append("胜率偏低，靠少数大赚覆盖多次小亏") }
        if r.sharpe > 1 { parts.append("风险调整后表现不错") }
        else if r.sharpe < 0 { parts.append("这段时间这个打法没跑赢空仓") }
        if r.closedTrades < 5 { parts.append("已平仓不到5次，样本太少，别当结论") }
        parts.append("后30%时段收益 \(String(format: "%+.1f", r.laterSegmentPct))%，可当样本外参考；反复改参数挑最好看的，会把历史噪声挑成好策略")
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

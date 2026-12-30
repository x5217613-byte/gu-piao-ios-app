import Foundation

enum Strategy: String, CaseIterable, Identifiable {
    case dualMA = "双均线"
    case momentum = "动量择时"
    case rsi = "RSI"
    var id: String { rawValue }
}

struct BacktestResult {
    var totalReturnPct: Double
    var annualPct: Double
    var maxDrawdownPct: Double
    var trades: Int
    var winRatePct: Double
    var equity: [Double]   // 净值（起点1）
    var holding: Bool      // 最新信号是否持有
}

/// 简化回测：全仓进出、含双边费用0.15%近似；仅研究学习，不构成投资建议。
enum Backtester {
    static func run(closes: [Double], strategy: Strategy) -> BacktestResult? {
        guard closes.count > 70 else { return nil }
        let signals = positionSignals(closes: closes, strategy: strategy)
        var equity = 1.0, peak = 1.0, maxDD = 0.0
        var curve: [Double] = [1.0]
        var trades = 0, wins = 0
        var entryEquity: Double? = nil
        for i in 1..<closes.count {
            let held = signals[i - 1]
            if held != (entryEquity != nil) {
                equity *= (1 - 0.0015)
                if held { entryEquity = equity; trades += 1 }
                else if let e = entryEquity { if equity > e { wins += 1 }; entryEquity = nil }
            }
            if held, closes[i - 1] > 0 {
                equity *= closes[i] / closes[i - 1]
            }
            peak = max(peak, equity)
            maxDD = max(maxDD, peak > 0 ? (peak - equity) / peak : 0)
            curve.append(equity)
        }
        let years = Double(closes.count) / 250.0
        let annual = years > 0 ? (pow(equity, 1 / years) - 1) * 100 : 0
        return BacktestResult(
            totalReturnPct: (equity - 1) * 100,
            annualPct: annual,
            maxDrawdownPct: -maxDD * 100,
            trades: trades,
            winRatePct: trades > 0 ? Double(wins) / Double(trades) * 100 : 0,
            equity: curve,
            holding: signals.last ?? false)
    }

    private static func sma(_ closes: [Double], _ n: Int, _ i: Int) -> Double? {
        guard i >= n - 1 else { return nil }
        return closes[(i - n + 1)...i].reduce(0, +) / Double(n)
    }

    private static func positionSignals(closes: [Double], strategy: Strategy) -> [Bool] {
        closes.indices.map { i in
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
            }
        }
    }
}

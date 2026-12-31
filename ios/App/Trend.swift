import Foundation

// MARK: - 历史相似走势（实验）：历史类似情况统计，只翻译不预测
// 口径可复现、无未来函数：
// - 「类似情况」只用当时及以前的数据定义：收盘价在20日均线之上/之下、
//   5日均线在20日均线之上/之下、近10个交易日涨跌为正/负，三项分桶。
// - 历史样本逐日取状态（只看该日及以前），统计其后未来5个交易日的涨跌；
//   当前这一天没有未来数据，不计入样本。
// - 样本 <20 不给占比；行情过期/双源冲突/缓存时不给占比，如实标注原因。
// - 文案禁用确定性表述，不给目标价、不承诺收益。

struct TrendAssessment {
    var bias: String              // 偏强 / 偏弱 / 中性
    var basis: String             // 依据（均线位置等）
    var sampleCount: Int          // 历史类似样本数
    var upPct: Double? = nil      // 后续5日上涨占比（样本足且数据可信才有）
    var downPct: Double? = nil    // 后续5日下跌占比
    var worstAdversePct: Double? = nil  // 最大不利幅度（见 adverseNote）
    var adverseNote: String = ""
    var invalidation: String      // 判断失效条件
    var blockedReason: String? = nil    // 不给占比的原因（样本不足/过期/冲突）
    var asOf: String = ""         // 依据K线最后日期

    /// 卡片默认可见的一行结论：样本数与限制（样本不足/数据受限）不折叠
    var headlineText: String {
        if let up = upPct, let down = downPct {
            return String(format: "当前%@ · 样本%d个 · 之后5个交易日上涨占比%.0f%%、下跌占比%.0f%%（其余走平）",
                          bias, sampleCount, up, down)
        }
        return "当前\(bias) · 样本\(sampleCount)个 · \(blockedReason ?? "样本<20不给占比")"
    }

    /// 界面一段文案（详情展开与今日要点依据共用）
    var summaryText: String {
        var parts = ["历史相似走势（实验）：当前\(bias)。依据：\(basis)。"]
        if let up = upPct, let down = downPct {
            parts.append(String(format: "历史上类似情况共%d个样本，之后5个交易日上涨占比%.0f%%、下跌占比%.0f%%（其余走平）。",
                                sampleCount, up, down))
            if let adverse = worstAdversePct {
                parts.append(String(format: "最大不利幅度约%.1f%%（%@）。", adverse, adverseNote))
            }
        } else if let reason = blockedReason {
            parts.append("统计口径是之后5个交易日，样本\(sampleCount)个。\(reason)")
        }
        parts.append("判断失效条件：\(invalidation)。")
        parts.append("这是历史统计，不是预测；过去类似情况不代表以后。")
        return parts.joined()
    }
}

enum TrendProbability {
    static let minSamples = 20
    static let horizonDays = 5

    /// 行情门卫：过期/双源冲突/缓存/没行情时不给占比，返回原因；可给返回 nil。
    /// 滞后3–15分钟只展示的行情仍可看历史统计（不触发信号），但冲突与缓存不行。
    static func blockReason(quote: Quote?, now: Date = Date()) -> String? {
        guard let quote else { return "没拉到行情，不给占比，先刷新行情。" }
        if quote.fromCache {
            return "行情是上次缓存（仅供参考），不给占比，先刷新行情。"
        }
        if quote.crossNote.contains("双源冲突") || quote.crossNote.contains("双源都不可用") {
            return "双源行情冲突/不可用，不给占比，等行情恢复一致再看。"
        }
        if !QuoteValidation.canDisplay(quote, now: now) {
            return "行情已过期或时间未知，不给占比，先刷新行情。"
        }
        return nil
    }

    private struct Bucket: Equatable {
        var aboveMA20: Bool
        var ma5AboveMA20: Bool
        var ret10Positive: Bool
    }

    private static func sma(_ closes: [Double], _ n: Int, _ i: Int) -> Double? {
        guard i >= n - 1, i < closes.count else { return nil }
        return closes[(i - n + 1)...i].reduce(0, +) / Double(n)
    }

    /// 某日状态分桶：只用该日及以前的数据（无未来函数）
    private static func bucket(closes: [Double], at i: Int) -> Bucket? {
        guard i >= 20, closes[i] > 0, closes[i - 10] > 0,
              let ma5 = sma(closes, 5, i), let ma20 = sma(closes, 20, i)
        else { return nil }
        return Bucket(aboveMA20: closes[i] > ma20,
                      ma5AboveMA20: ma5 > ma20,
                      ret10Positive: closes[i] >= closes[i - 10])
    }

    /// 评估当前趋势。closes 为前复权日线收盘（旧→新），最后一根是当前。
    /// blockedReason 非空（过期/冲突等）时只给偏强偏弱与依据，不给占比。
    static func assess(closes: [Double], asOf: String = "",
                       blockedReason: String? = nil) -> TrendAssessment? {
        let last = closes.count - 1
        guard last >= 20, let current = bucket(closes: closes, at: last)
        else { return nil }
        let ret10 = closes[last - 10] > 0
            ? (closes[last] / closes[last - 10] - 1) * 100 : 0
        let score = (current.aboveMA20 ? 1 : 0) + (current.ma5AboveMA20 ? 1 : 0)
            + (current.ret10Positive ? 1 : 0)
        let bias = score >= 2 ? "偏强" : (score <= 1 ? "偏弱" : "中性")
        let basis = "收盘价\(current.aboveMA20 ? "在" : "不在")20日均线之上"
            + "，5日均线\(current.ma5AboveMA20 ? "在" : "不在")20日均线之上"
            + String(format: "，近10个交易日%+.1f%%", ret10)
            + (asOf.isEmpty ? "" : "（K线截至\(asOf)）")
        let invalidation = bias == "偏强"
            ? "收盘跌破20日均线且5日均线下穿20日均线，偏强判断失效"
            : "收盘站上20日均线且5日均线升穿20日均线，偏弱判断失效"

        // 历史样本：状态只用当时及以前，统计其后5个交易日；当前日不计入
        var samples = 0, ups = 0, downs = 0
        var worstDown = 0.0   // 其后5日内最低收盘相对当日跌幅（负数或0）
        var worstUp = 0.0     // 其后5日内最高收盘相对当日涨幅
        if last - horizonDays >= 20 {
            for i in 20...(last - horizonDays) {
                guard bucket(closes: closes, at: i) == current, closes[i] > 0
                else { continue }
                samples += 1
                let future = closes[(i + 1)...(i + horizonDays)]
                if let end = future.last {
                    if end > closes[i] { ups += 1 }
                    else if end < closes[i] { downs += 1 }
                }
                if let lo = future.min() {
                    worstDown = min(worstDown, (lo / closes[i] - 1) * 100)
                }
                if let hi = future.max() {
                    worstUp = max(worstUp, (hi / closes[i] - 1) * 100)
                }
            }
        }

        var result = TrendAssessment(
            bias: bias, basis: basis, sampleCount: samples,
            invalidation: invalidation, asOf: asOf)
        if let blockedReason {
            result.blockedReason = blockedReason
        } else if samples < minSamples {
            result.blockedReason = "历史类似样本只有\(samples)个（样本<\(minSamples)），样本太少不给占比，只看偏强偏弱和依据。"
        } else {
            result.upPct = Double(ups) / Double(samples) * 100
            result.downPct = Double(downs) / Double(samples) * 100
            // 最大不利幅度：偏强怕跌，看最深回落；偏弱怕涨，看最大反弹
            if bias == "偏强" {
                result.worstAdversePct = abs(worstDown)
                result.adverseNote = "类似样本之后5日内最深一次回落"
            } else {
                result.worstAdversePct = worstUp
                result.adverseNote = "类似样本之后5日内最大一次反弹"
            }
        }
        return result
    }
}

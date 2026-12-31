import SwiftUI
import Charts

struct BacktestPageSnapshot {
    let stock: StockRef
    let strategy: Strategy
    let result: BacktestResult
    let rolling: RollingOOSResult?
    let fetchedAt: Date
}

struct BacktestResultPage: View {
    let snapshot: BacktestPageSnapshot
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    var body: some View {
        let t = AppTheme.current(raw)
        let r = snapshot.result
        let stock = snapshot.stock
        let strategy = snapshot.strategy
        let rolling = snapshot.rolling
        AppPage(title: "回测结果") {
            Text("\(stock.name) · \(strategy.rawValue)").font(.headline)
            PageEvidenceLine(sourceTime: "\(r.startDate) 至 \(r.endDate)", fetchedAt: snapshot.fetchedAt)
                    SpaceCard {
                        CardTitle(title: "3 看结果",
                                  sub: r.startDate.isEmpty ? "近3年 · 前复权" : "\(r.startDate) 至 \(r.endDate) · \(r.bars)个交易日")
                        Text(r.conclusion).font(.system(size: 17, weight: .semibold)).lineSpacing(3)
                        NavigationLink("查看报告") { BacktestReportView(result: r, stock: stock, strategy: strategy) }
                        Text(r.holding ? "最新信号：持有" : "最新信号：空仓等待").font(.headline)
                        metric("累计收益（扣费后）", pctText(r.totalReturnPct), r.totalReturnPct >= 0 ? t.up : t.down)
                        metric("同期一直拿着", pctText(r.benchmarkPct), nil)
                        metric("比一直拿着", "\(r.excessPct >= 0 ? "多赚" : "少赚") \(String(format: "%.1f", abs(r.excessPct))) 个百分点",
                               r.excessPct >= 0 ? t.up : t.down)
                        metric("后30%时段（样本外参考）", pctText(r.laterSegmentPct), nil)
                        metric("年化收益", pctText(r.annualPct), nil)
                        metric("最大回撤", pctText(r.maxDrawdownPct), t.down)
                        metric("进出次数", "\(r.trades) 次（已平仓 \(r.closedTrades) 次）", nil)
                        metric("胜率（按已平仓）", r.closedTrades > 0 ? String(format: "%.0f%%", r.winRatePct) : "还没平仓", nil)
                        metric("夏普比率", String(format: "%.2f", r.sharpe), nil)
                        Text("数据来源：东财专题前复权日K（延迟，许可未确认）\(stock.market == .hk ? "，港股价格为港币、未做汇率换算" : "")；区间以实际返回为准。")
                            .font(.caption).foregroundStyle(t.dim)
                        Text("策略诊断：\(r.diagnosis)").font(.subheadline)
                        Text(stock.market == .hk ? Backtester.feeNoteHK : Backtester.feeNote)
                            .font(.caption).foregroundStyle(t.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        if let rolling {
                            Text(rolling.note).font(.caption).foregroundStyle(Color.warningGPT)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(Array(rolling.windows.enumerated()), id: \.offset) { _, w in
                                Text("训练\(w.trainRange)选\(w.chosenParams) → 测试\(w.testRange)：\(pctText(w.testReturnPct))")
                                    .font(.caption).foregroundStyle(t.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if strategy != .dualMA { Text("滚动样本外目前仅支持双均线，不以双均线结果代替所选策略。").font(.caption).foregroundStyle(t.dim) }
                        Text(HistoryCrossCheck.check(primary: [], secondary: nil).note)
                            .font(.caption).foregroundStyle(t.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("蒙特卡洛（打乱重抽500次，一年后）：中位 \(pctText(r.mcMedianPct))，差的情况 \(pctText(r.mcWorstPct))，好的情况 \(pctText(r.mcBestPct))。\(Backtester.mcNote)")
                            .font(.caption).foregroundStyle(t.dim)
                        Chart(Array(r.equity.enumerated()), id: \.offset) { i, v in
                            LineMark(x: .value("天", i), y: .value("净值", v))
                                .foregroundStyle(t.accent)
                        }.frame(height: 160)
                    }
        }.navigationTitle("回测结果")
    }
    private func metric(_ k: String, _ v: String, _ color: Color?) -> some View {
        let t = AppTheme.current(raw)
        return HStack(alignment: .firstTextBaseline) {
            Text(k).font(UIStyle.secondaryFont).foregroundStyle(t.dim)
                .fixedSize(horizontal: false, vertical: true).layoutPriority(1)
            Spacer(minLength: 8)
            Text(v).font(.system(size: 17, weight: .semibold).monospacedDigit()).foregroundStyle(color ?? t.primaryText)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44)
    }
}

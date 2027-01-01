import SwiftUI
import Charts

struct BacktestPageSnapshot {
    let stock: StockRef
    let strategy: Strategy
    let result: BacktestResult
    let rolling: RollingOOSResult?
    let fetchedAt: Date
    var benchmarkEquity: [Double] = []
    var sourceNote = "东财专题前复权日K（延迟；单历史源，未双源核实）"
}

#if DEBUG
extension BacktestPageSnapshot {
    /// Deterministic offline history; calculated by the production engines, never saved to an account.
    static var uiInteractionFixture: BacktestPageSnapshot? {
        let closes = (0..<320).map { 10 + Double($0) * 0.01 + sin(Double($0) / 9) }
        guard let result = Backtester.run(closes: closes, strategy: .dualMA) else { return nil }
        return BacktestPageSnapshot(stock: StockRef(code: "510300", name: "演示历史夹具", market: .a),
            strategy: .dualMA, result: result,
            rolling: RollingOutOfSample.dualMAWalkForward(closes: closes, trainDays: 70, testDays: 40),
            fetchedAt: Date(timeIntervalSince1970: 1_700_000_000),
            benchmarkEquity: closes.map { $0 / closes[0] },
            sourceNote: "测试夹具生成的确定性历史序列；不是真实证券历史；不写入生产账户")
    }
}
#endif

struct BacktestResultPage: View {
    let snapshot: BacktestPageSnapshot
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
    var body: some View {
        let r = snapshot.result
        AppPage(title: "回测 · 结果") {
            SpaceCard {
                Text("\(snapshot.stock.name) · \(snapshot.strategy.rawValue)").font(.headline)
                Text("\(r.startDate.isEmpty ? "历史起点未提供" : r.startDate) — \(r.endDate.isEmpty ? "历史终点未提供" : r.endDate)").font(.caption).foregroundStyle(.secondary)
                Text(r.excessPct >= 0 ? "本段扣费收益高于同期持有基准" : "本段扣费收益低于同期持有基准").font(.body.weight(.semibold))
                Text("历史末日策略状态：\(r.holding ? "持有" : "空仓")；仅回测结果，不是当前行情信号。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard { LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                metric("扣费收益", pctText(r.totalReturnPct))
                metric("同期基准差", pctText(r.excessPct))
                metric("最大回撤", pctText(r.maxDrawdownPct))
                metric("开仓次数", "\(r.trades) 次")
            } }
            SpaceCard {
                Text("历史净值 · 起点1").font(.headline)
                chart
                Text("同期持有基准未扣费。曲线只到历史末日，不延长到未来。")
                    .font(.caption).foregroundStyle(.secondary)
                Text(snapshot.sourceNote).font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard {
                Text("费用：每次进出\(snapshot.stock.market == .hk ? "约0.138%" : "0.15%")比例近似；未模拟整手和滑点，与空间模型不同。").font(.caption).foregroundStyle(.secondary)
                DisclosureGroup("费用与成交假设") { Text(snapshot.stock.market == .hk ? Backtester.feeNoteHK : Backtester.feeNote).font(.caption).foregroundStyle(.secondary) }
                NavigationLink("查看报告") {
                    BacktestReportView(result: r, stock: snapshot.stock, strategy: snapshot.strategy)
                }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
            }
            SpaceCard {
                NavigationLink { BacktestRollingResultPage(snapshot: snapshot) } label: {
                    CompactMenuRow(icon: "arrow.triangle.2.circlepath", title: "滚动样本外验证", subtitle: snapshot.strategy == .dualMA ? "训练选参后按时间验证" : "当前所选策略尚不支持")
                }.buttonStyle(.plain)
                NavigationLink { BacktestSwitchesPage(snapshot: snapshot) } label: { CompactMenuRow(icon: "list.bullet.rectangle", title: "逐次仓位切换", subtitle: "比例模型记录，不是实际股数成交") }.buttonStyle(.plain)
                DisclosureGroup("计算依据与局限") { evidence }
            }
        }
    }
    @ViewBuilder private var chart: some View {
        let r = snapshot.result
        let theme = AppTheme.current(raw)
        Chart {
            ForEach(Array(r.equity.enumerated()), id: \.offset) { i, value in
                LineMark(x: .value("交易日序号", i), y: .value("净值", value), series: .value("曲线", "策略（扣费）"))
                    .foregroundStyle(by: .value("曲线", "策略（扣费）"))
            }
            if snapshot.benchmarkEquity.count == r.equity.count {
                ForEach(Array(snapshot.benchmarkEquity.enumerated()), id: \.offset) { i, value in
                    LineMark(x: .value("交易日序号", i), y: .value("净值", value), series: .value("曲线", "同期持有（未扣费）"))
                        .foregroundStyle(by: .value("曲线", "同期持有（未扣费）"))
                }
            }
        }
        .chartForegroundStyleScale(["策略（扣费）": theme.accent, "同期持有（未扣费）": Color.gray])
        .frame(height: 155)
        if snapshot.benchmarkEquity.count != r.equity.count {
            Text("未保留逐日基准数据，不补画基准曲线。").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var evidence: some View {
        let r = snapshot.result
        return VStack(alignment: .leading, spacing: 10) {
            Text("年化 \(pctText(r.annualPct)) · 已平仓 \(r.closedTrades) 次")
            Text(r.closedTrades > 0 ? "已平仓胜率 \(String(format: "%.0f%%", r.winRatePct))" : "尚无平仓样本，不显示胜率")
            Text("后30%时段收益 \(pctText(r.laterSegmentPct))；同一策略参数，不能称严格训练选参后的样本外。")
            Text(r.diagnosis)
            Text("历史表现不代表未来；未知费用、交易限制或资料缺口不能填设计稿示例值。")
        }.font(.caption).foregroundStyle(.secondary)
    }
    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.8)
        }
    }
}

struct BacktestSwitchesPage: View {
    let snapshot: BacktestPageSnapshot
    var body: some View {
        AppPage(title: "回测切换记录") {
            Text("同一次回测的仓位变化与扣费依据，不是券商成交或整手账簿。") .font(.subheadline).foregroundStyle(.secondary)
            ForEach(snapshot.result.switches) { row in
                SpaceCard {
                    Text(row.entering ? "进入持仓" : "转为空仓").font(.headline)
                    Text("信号日 \(row.signalDate) · 计收益日 \(row.returnDate)")
                    Text("昨收参考 \(QuoteValidation.priceText(row.referenceClose))；不代表真实次日开盘成交价。").font(.subheadline)
                    Text("扣费率 \(String(format: "%.3f%%", row.feeRate * 100)) · 归一化费用 \(String(format: "%.6f", row.normalizedFee))").font(.caption)
                }
            }
            if snapshot.result.switches.isEmpty { DataStateView(state: .empty, title: "没有保留切换记录", detail: "旧结果不根据总次数倒造逐笔记录。") }
        }
    }
}

struct BacktestRollingResultPage: View {
    let snapshot: BacktestPageSnapshot
    var body: some View {
        AppPage(title: "滚动样本外验证") {
            Text("\(snapshot.stock.name) · \(snapshot.strategy.rawValue)").font(.headline)
            if snapshot.strategy != .dualMA {
                DataStateView(state: .empty, title: "当前策略尚不支持", detail: "不把双均线结果替换成所选策略的样本外结果。")
            } else if let rolling = snapshot.rolling {
                DisclosureGroup("验证概览与局限") {
                    Text(rolling.note).font(.subheadline).foregroundStyle(.secondary)
                }
                Text("逐段训练与验证").font(.headline)
                ForEach(Array(rolling.windows.enumerated()), id: \.offset) { index, window in
                    SpaceCard {
                        Text("第 \(index + 1) 段").font(.headline)
                        Label("训练：\(window.trainRange)", systemImage: "rectangle.split.3x1")
                        Label("验证：\(window.testRange)", systemImage: "checkmark.rectangle")
                        Text("所选参数 \(window.chosenParams)").font(.subheadline)
                        Text("样本外收益 \(pctText(window.testReturnPct))").font(.title3)
                        Text("样本外最大回撤 \(String(format: "%.2f%%", window.testDrawdownPct))").font(.subheadline)
                    }
                }
            } else {
                DataStateView(state: .empty, title: "尚无本次验证结果", detail: "历史资料不足时不生成折数、收益或准确率。")
            }
            Text("训练仅使用各段之前的历史；不使用未来数据。不同区间结果可能差异很大。")
                .font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("训练参数与计算版本") {
                Text("计算版本：双均线滚动验证 v2（逐段净值回撤）；每段参数与训练/验证范围见上方实际结果。")
                if let rolling = snapshot.rolling {
                    Text("训练窗口 \(rolling.trainDays)日；验证窗口 \(rolling.testDays)日；候选快/慢均线 5/20、10/30、5/60、10/60。")
                    Text("持仓切换费用率 \(String(format: "%.3f%%", rolling.feeRate * 100))；回撤取本验证段扣费净值峰值至低点的最大降幅。")
                }
                Text(snapshot.sourceNote)
                Text("资料获取：\(PageDateText.beijing(snapshot.fetchedAt))（北京时间）；不是行情来源时间。")
                Text("参数仅由训练段选择，验证段不参与选参；历史不足时不生成结果。")
            }.accessibilityIdentifier("rolling-parameters")
        }
    }
}

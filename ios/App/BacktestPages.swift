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
                PageEvidenceLine(sourceTime: "\(r.startDate) 至 \(r.endDate)", fetchedAt: snapshot.fetchedAt)
                Text(r.conclusion).font(.body.weight(.semibold))
                Text("历史末日策略状态：\(r.holding ? "持有" : "空仓")；仅回测结果，不是当前行情信号。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                metric("扣费收益", pctText(r.totalReturnPct))
                metric("同期基准差", pctText(r.excessPct))
                metric("最大回撤", pctText(r.maxDrawdownPct))
                metric("进出次数", "\(r.trades) 次")
            }
            SpaceCard {
                Text("历史净值 · 起点1").font(.headline)
                chart
                Text("同期持有基准未扣费。曲线只到历史末日，不延长到未来。")
                    .font(.caption).foregroundStyle(.secondary)
                Text(snapshot.sourceNote).font(.caption).foregroundStyle(.secondary)
            }
            SpaceCard {
                Text("费用与成交假设").font(.headline)
                Text(snapshot.stock.market == .hk ? Backtester.feeNoteHK : Backtester.feeNote)
                    .font(.caption).foregroundStyle(.secondary)
                Text("本端为比例净值近似模型，未逐笔按股数记账；不能与空间整手/滑点模型直接当作同口径收益。")
                    .font(.caption).foregroundStyle(.secondary)
                NavigationLink("查看报告") {
                    BacktestReportView(result: r, stock: snapshot.stock, strategy: snapshot.strategy)
                }.buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 48)
            }
            SpaceCard {
                NavigationLink { BacktestRollingResultPage(snapshot: snapshot) } label: {
                    IconRow(icon: "arrow.triangle.2.circlepath", title: "滚动样本外验证", sub: snapshot.strategy == .dualMA ? "训练选参后按时间验证" : "当前所选策略尚不支持")
                }.buttonStyle(.plain)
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
        .frame(height: 190)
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
        SpaceCard {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.8)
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
                Text(rolling.note).font(.subheadline).foregroundStyle(.secondary)
                ForEach(Array(rolling.windows.enumerated()), id: \.offset) { index, window in
                    SpaceCard {
                        Text("第 \(index + 1) 段").font(.headline)
                        Label("训练：\(window.trainRange)", systemImage: "rectangle.split.3x1")
                        Label("验证：\(window.testRange)", systemImage: "checkmark.rectangle")
                        Text("所选参数 \(window.chosenParams)").font(.subheadline)
                        Text("样本外收益 \(pctText(window.testReturnPct))").font(.title3)
                    }
                }
            } else {
                DataStateView(state: .empty, title: "尚无本次验证结果", detail: "历史资料不足时不生成折数、收益或准确率。")
            }
            Text("训练仅使用各段之前的历史；不使用未来数据。不同区间结果可能差异很大。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

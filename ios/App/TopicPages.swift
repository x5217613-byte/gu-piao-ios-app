import SwiftUI

struct MoodView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var market: StockMarket = .a
    var body: some View {
        AppPage(title: "资金面与情绪") {
            Picker("市场", selection: $market) { Text("A股").tag(StockMarket.a); Text("港股").tag(StockMarket.hk) }.pickerStyle(.segmented)
            if market == .hk {
                DataStateView(state: .empty, title: "港股资金与情绪资料未接入", detail: "不使用沪深数据替代港股指标。")
            } else {
                if let problem = vm.mood.problemNote {
                    DataStateView(state: .failed, title: "本次部分资料未取得", detail: problem)
                    Text("失败尝试：\(DataFreshness.timeText(vm.moodFailedAt))").font(.caption).foregroundStyle(.secondary)
                }
                if !vm.moodRetainedFields.isEmpty {
                    Text("以下字段保留历史参考：\(vm.moodRetainedFields.sorted().joined(separator: "、"))。不作为本次新数据。")
                        .font(.subheadline).foregroundStyle(Color.warningGPT)
                }
                SpaceCard {
                    Text("成交与市场分布").font(.headline)
                    LabeledContent("沪深成交额", value: vm.mood.turnoverYi.map { String(format: "%.0f 亿元", $0) } ?? "资料不足")
                    if let up = vm.mood.upCount, let down = vm.mood.downCount {
                        LabeledContent("涨跌家数", value: "涨 \(up) · 跌 \(down)")
                    } else { LabeledContent("涨跌家数", value: "资料不足") }
                    Text("成交额与涨跌家数的源日期未单独返回，不能用抓取时刻替代。未接可靠资金净流入或统一情绪模型，不填评分。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                SpaceCard {
                    Text("详细指标与日期").font(.headline)
                    LabeledContent("涨停家数", value: vm.mood.limitUp.map(String.init) ?? "资料不足")
                    LabeledContent("跌停家数", value: vm.mood.limitDown.map(String.init) ?? "资料不足")
                    Text("涨跌停池原日期：\(vm.mood.poolDate.isEmpty ? "未知" : vm.mood.poolDate)").font(.caption)
                    LabeledContent("融资余额", value: vm.mood.marginYi.map { String(format: "%.0f 亿元", $0) } ?? "资料不足")
                    Text("融资资料原日期：\(vm.mood.marginDate.isEmpty ? "未知" : vm.mood.marginDate)").font(.caption)
                    Text(vm.mood.sourceNote).font(.caption).foregroundStyle(.secondary)
                    Text("本次获取尝试：\(DataFreshness.timeText(vm.moodAttemptedAt))").font(.caption).foregroundStyle(.secondary)
                }
                Text("平台统计与估算不是实际机构交易记录，也不代表下一阶段涨跌。\(vm.mood.northNote)")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("重试本页资料") { Task { await vm.refreshMood() } }.buttonStyle(PrimaryPageButtonStyle())
            }
        }.task { await vm.refreshMood() }.refreshable { await vm.refreshMood() }
    }
}

struct RemindersView: View {
    @EnvironmentObject var vm: AppViewModel
    @State private var manage = false
    var body: some View {
        AppPage(title: "提醒中心") {
            HStack(spacing: 4) {
                reminderTab("待处理", selected: !manage) { manage = false }
                reminderTab("规则管理", selected: manage) { manage = true }
            }.padding(4).background(Color.blue.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
            Text("最近检查 \(DataFreshness.timeText(vm.priceAlertLastCheckedAt)) · 仅前台检查，后台可能不提醒。")
                .font(.caption).foregroundStyle(.secondary)
            if manage {
                NavigationLink { GlobalPriceAlertsPage() } label: { CompactMenuRow(icon: "bell.badge", title: "价格提醒规则", subtitle: "查看、暂停和创建") }.buttonStyle(.plain)
            } else {
                let pending = vm.reminders.filter { !$0.read }
                if pending.isEmpty { DataStateView(state: .empty, title: "没有待处理提醒", detail: "前往规则管理创建价格提醒，或核对已有规则的检查状态。") }
                ForEach(pending) { reminder in
                    SpaceCard {
                        Label(category(reminder.text), systemImage: icon(reminder.text)).font(.headline)
                        Text(reminder.text).font(.subheadline)
                        Text(reminder.date).font(.caption).foregroundStyle(.secondary)
                        Button("标为已读") { _ = vm.commitLedger { state in
                            if let i = state.reminders.firstIndex(where: { $0.id == reminder.id }) { state.reminders[i].read = true }
                        } }.frame(minHeight: 44)
                    }
                }
            }
            DisclosureGroup("已有记录") {
                ForEach(vm.reminders.filter(\.read)) { reminder in
                    Text("\(reminder.date) · \(reminder.text)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
    private func reminderTab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.blue : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private func category(_ text: String) -> String {
        if text.contains("数据冲突") || text.contains("数据过期") || text.contains("数据异常") { return "数据异常暂停" }
        if text.hasPrefix("价格提醒") { return "价格条件提醒" }
        if text.contains("失效") { return "规则条件变化" }
        return "信息记录"
    }
    private func icon(_ text: String) -> String {
        category(text) == "数据异常暂停" ? "exclamationmark.circle" : category(text) == "价格条件提醒" ? "bell" : "doc.text"
    }
}

struct IntlView: View {
    @EnvironmentObject var vm: AppViewModel
    var body: some View {
        AppPage(title: "国际市场") {
            Text("各市场时点独立。原日期或当地时区未返回时如实标未知，不把抓取时间当交易日。")
                .font(.subheadline).foregroundStyle(.secondary)
            if let note = vm.indicesNote { DataStateView(state: .failed, title: "本次更新未全部成功", detail: note) }
            ForEach(vm.indices) { quote in
                SpaceCard {
                    Text(quote.name).font(.headline)
                    Text(market(quote.code)).font(.subheadline).foregroundStyle(.secondary)
                    Text(String(format: "%.3f", quote.price)).font(.title2.weight(.semibold)).monospacedDigit()
                    if quote.changeKnown { ChangePill(pct: quote.changePct) } else { Text("涨跌幅 —").font(.subheadline) }
                    Text("来源数据时间：\(DataFreshness.timeText(quote.quoteTime))；缺少完整来源日期时仅为参考值。")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("抓取时间：\(DataFreshness.timeText(quote.fetchedAt)) · \(quote.source)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if vm.indices.isEmpty { DataStateView(state: .empty, title: "暂无国际行情", detail: "未取得的数据不填数值；没有历史序列就不画走势。") }
            Button("刷新本页资料") { Task { await vm.refresh() } }.buttonStyle(PrimaryPageButtonStyle())
        }.task { if vm.indices.isEmpty { await vm.refresh() } }.refreshable { await vm.refresh() }
    }
    private func market(_ code: String) -> String {
        switch code {
        case "int_sp500", "int_nasdaq": return "美国 · 指数点；当地交易日未提供"
        case "int_hangseng": return "香港 · 指数点；当地交易日未提供"
        case "int_nikkei": return "日本 · 指数点；当地交易日未提供"
        case "fx_susdcnh": return "汇率方向：1 USD 对 CNH；来源完整时刻待核对"
        case "DINIW": return "美元指数 · 指数点；涨跌幅未提供时不填0"
        default: return "海外商品参考 · 合约单位与当地时区未单独返回"
        }
    }
}

struct CalendarView: View {
    @EnvironmentObject var vm: AppViewModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: String?
    var body: some View {
        AppPage(title: "重要日历") {
            SpaceCard {
                Text("入口直达").font(.title3.weight(.semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 1 : 3), spacing: 8) {
                    calendarEntry("财报披露", icon: "doc.text", kind: "财报")
                    calendarEntry("权益分派", icon: "cylinder", kind: "分红")
                    calendarEntry("市场休市", icon: "calendar", kind: "休市")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(weekDates, id: \.self) { day in
                        Button { selected = selected == day ? nil : day } label: {
                            Text(String(day.suffix(5))).font(.caption.weight(.semibold)).padding(8).frame(minWidth: 44, minHeight: 48)
                                .background(selected == day ? Color.blue.opacity(0.15) : Color.secondary.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain).accessibilityLabel("事件日期 \(day)")
                    }
                }
            }
            Text("日期条用于筛选事件，不是官方交易日或休市日历。预计排期不等于已经发生。")
                .font(.caption).foregroundStyle(.secondary)
            if let note = vm.calendarNote { DataStateView(state: .failed, title: "本次部分日历资料未取得", detail: note) }
            let events = vm.calendar.filter { selected == nil || $0.date == selected }
            Text("事件安排").font(.title3.weight(.semibold))
            ForEach(events.sorted { $0.date < $1.date }) { item in
                HStack(alignment: .top, spacing: 12) {
                    VStack { Circle().stroke(.blue, lineWidth: 3).frame(width: 12, height: 12); Rectangle().fill(.secondary.opacity(0.3)).frame(width: 1) }.frame(width: 16)
                SpaceCard {
                    Text(item.title).font(.headline)
                    Text("事件日期：\(item.date)").font(.subheadline)
                    Text("\(item.kind) · \(item.title.contains("预计") || item.kind == "预计" ? "预计" : item.title.contains("已确认") ? "来源标为已确认" : "来源未标最终确认状态")")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(item.announcementDate.map { "公告日期：\($0)" } ?? "公告日期未单独提供，不以事件日期代替公告日期。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                }
            }
            if events.isEmpty { DataStateView(state: .empty, title: "此范围暂无可展示事件", detail: "当前未取得可展示资料，不代表没有事件。可查看全部已取得事件或稍后刷新。") }
            if selected != nil { Button("查看全部已取得事件") { selected = nil }.frame(minHeight: 48) }
            Text("解禁资料最近抓取：\(DataFreshness.timeText(vm.liftUpdatedAt))；抓取时间不是来源事件日。")
                .font(.caption).foregroundStyle(.secondary)
        }.task { await vm.refreshCalendar() }.refreshable { await vm.refreshCalendar() }
    }
    private func calendarEntry(_ title: String, icon: String, kind: String) -> some View {
        NavigationLink {
            AppPage(title: title) {
                if kind == "休市" { Text("官方休市日历尚未核实；不将工作日近似或来源未知排期标为已核实休市。") }
                let items = vm.calendar.filter { $0.kind.contains(kind) || $0.title.contains(kind) }
                if items.isEmpty { Text("尚未取得此类事件，不补造示例排期。") }
                ForEach(items) { item in
                    SpaceCard { Text(item.title).font(.headline); Text("事件日期：\(item.date)"); Text(item.announcementDate.map { "公告日期：\($0)" } ?? "公告日期：未知，不能用事件日期代替") }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.title3)
                Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, minHeight: 64, alignment: .leading).padding(10)
                .background(.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityIdentifier("calendar-entry-" + kind)
    }
    private var weekDates: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        calendar.firstWeekday = 2
        let start = calendar.dateInterval(of: .weekOfYear, for: Date())?.start ?? calendar.startOfDay(for: Date())
        let formatter = DateFormatter(); formatter.calendar = calendar; formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map { formatter.string(from: $0) }
    }
}

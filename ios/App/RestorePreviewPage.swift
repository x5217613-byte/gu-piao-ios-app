import SwiftUI

struct RestorePreviewPage: View {
    @EnvironmentObject var vm: AppViewModel
    let payload: BackupPayload
    let plan: LedgerRestorePlan
    let fileIntegrity: BackupFileIntegrity?
    let confirm: () -> Void
    let cancel: () -> Void
    @State private var overwriteAcknowledged = false
    @State private var replacementPlan: LedgerRestorePlan?
    @State private var modeError: String?
    @State private var previewStatus = ""
    @State private var selectedMode: String
    init(payload: BackupPayload, plan: LedgerRestorePlan, fileIntegrity: BackupFileIntegrity? = nil, confirm: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.payload = payload; self.plan = plan; self.confirm = confirm; self.cancel = cancel
        self.fileIntegrity = fileIntegrity
        _selectedMode = State(initialValue: plan.mode)
    }
    private var activePlan: LedgerRestorePlan { replacementPlan ?? plan }
    var body: some View {
        AppPage(title: "恢复预览") {
            if !previewStatus.isEmpty { Text(previewStatus).accessibilityIdentifier("restore-preview-status") }
            #if DEBUG
            if ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_MODE"] == "1", ProcessInfo.processInfo.environment["GUPIAO_UI_TEST_LEDGER_CONTROLS"] == "1" {
                LedgerUITestControls(prefix: "confirm")
            }
            #endif
            SpaceCard {
                CardTitle(title: "核对备份", sub: "v\(payload.version) · \(backupDateText)")
                if let fileIntegrity { BackupFileIntegrityView(integrity: fileIntegrity, prefix: "backup-import") }
                Picker("恢复方式", selection: Binding(get: { selectedMode }, set: { mode in
                    selectedMode = mode
                    overwriteAcknowledged = false
                    do { replacementPlan = try vm.previewRestore(payload, mode: mode); modeError = nil }
                    catch { modeError = "无法生成所选方式的预览，请取消后核对备份。" }
                })) {
                    Text("合并").tag("merge"); Text("覆盖").tag("replace")
                }.pickerStyle(.segmented)
                Text(selectedMode == "merge" ? "合并：同ID账户冲突拒绝" : "覆盖：保留已知安全边界")
                if let modeError { Text(modeError).foregroundStyle(Color.warningGPT) }
            }
            if modeError == nil, let next = try? JSONDecoder().decode(AccountStatePackage.self, from: activePlan.bytes) {
                SpaceCard {
                    Text("恢复影响 · 当前 → 恢复后").font(.headline)
                    VStack(spacing: 0) {
                        count("账户", vm.accounts.count, next.accounts.count)
                        count("自选", vm.watchlist.count, next.watchlist.count)
                        count("独立持仓", vm.holdings.count, next.holdings.count)
                        count("价格提醒", vm.priceAlerts.count, next.priceAlerts.count)
                        count("提醒记录", vm.reminders.count, next.reminders.count)
                    }
                }
                SpaceCard {
                    Text("账户与安全边界").font(.headline)
                    ForEach(next.accounts) { account in
                        DisclosureGroup(account.name) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(account.name).font(.headline)
                            Text("现金 \(String(format: "%.2f", account.cash)) · 本金 \(String(format: "%.2f", account.principal)) · \(next.safety[account.id]?.currency ?? "币种待核对")")
                            Text("持仓\(account.positions.count)只 · 流水\(account.trades.count)笔")
                            Text(next.safety[account.id]?.pauseReason ?? "恢复后安全暂停")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 8)
                        }
                    }
                    Text("本页仅预览，尚未写入。恢复后不补过去成交，不自动解禁异常；绩效重新建立比较基线，此前区间不可比。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 16) {
                    if vm.ledger?.state.revision != activePlan.baseRevision {
                        Text("原账已有变化，请取消后重新预览。当前数据保持原样。")
                            .foregroundStyle(Color.warningGPT)
                    }
                    if activePlan.mode == "replace" { Toggle("我已备份当前数据，理解覆盖会替换业务内容；安全边界与提醒完成记录仍保留", isOn: $overwriteAcknowledged).font(.subheadline) }
                    Button("确认按所选方式恢复") {
                        if let replacementPlan {
                            if vm.confirmRestore(replacementPlan) { cancel() }
                            else { modeError = vm.ledgerError ?? "恢复未确认，请重新预览" }
                        } else { confirm() }
                    }.buttonStyle(PrimaryPageButtonStyle())
                        .frame(minHeight: 48).disabled(modeError != nil || vm.ledger?.state.revision != activePlan.baseRevision || (activePlan.mode == "replace" && !overwriteAcknowledged))
                }
            } else { Text("当前方式没有有效预览，请重新选择方式或取消；尚未写入。") }
            Button(action: cancel) {
                Text("取消，保留当前数据").frame(maxWidth: .infinity, minHeight: 48)
            }.buttonStyle(.bordered).padding(.bottom, 24)
            if vm.ledgerError != nil || modeError != nil || vm.ledger?.state.revision != activePlan.baseRevision {
                Button("重新预览当前原账") {
                    do {
                        replacementPlan = try vm.previewRestore(payload, mode: selectedMode)
                        overwriteAcknowledged = false; modeError = nil
                        previewStatus = "已生成新的预览，尚未写入；请重新核对并开启覆盖确认。"
                    } catch { modeError = "无法生成新的预览，请取消后核对备份。原账保留。" }
                }.buttonStyle(.bordered).accessibilityIdentifier("restore-refresh-preview")
            }
        }
    }
    private func count(_ title: String, _ before: Int, _ after: Int) -> some View {
        HStack { Text(title); Spacer(); Text("\(before) → \(after)").monospacedDigit() }.frame(minHeight: 44)
    }
    private var backupDateText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy年M月d日 HH:mm（北京时间）"
        return formatter.string(from: payload.exportedAt)
    }
}

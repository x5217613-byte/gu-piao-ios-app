import SwiftUI
import UniformTypeIdentifiers

struct AccountAdjustmentView: View {
    @EnvironmentObject var vm: AppViewModel
    let accountID: UUID
    @State private var path: [AccountAdjustmentStep] = []
    @State private var csv = ""
    @State private var rows: [HoldingAdjustmentRow] = []
    @State private var cashChoice = ""
    @State private var cash = ""
    @State private var plan: LedgerRestorePlan?
    @State private var message = ""
    @State private var showFile = false
    var body: some View {
        NavigationStack(path: $path) {
        AppPage(title: "导入来源") {
            SpaceCard {
                CardTitle(title: "导入来源", sub: "记账持仓校准 · 不生成成交")
                Text("目标：\(vm.accounts.first { $0.id == accountID }?.name ?? "未知账户") · \(vm.accountSafety[accountID]?.currency ?? "币种待核对")")
                Text("仅记账持仓校准，不生成成交，不改本金，不猜测外部流入。旧独立持仓不会自动搬入。")
                Button("选择本地CSV文件") { showFile = true }.frame(minHeight: 44)
                Text("每行代码,股数,每股成本；仅支持1MB内UTF-8。图片识别不在此入口提供。")
                    .font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $csv).frame(minHeight: 130).accessibilityLabel("持仓CSV文本")
                Button("解析并逐项核对") { parse(); if !rows.isEmpty { path.append(.review) } }
                    .buttonStyle(.borderedProminent).frame(minHeight: 44)
                if !message.isEmpty { Text(message).accessibilityIdentifier("adjustment-message") }
            }
        }
        .navigationTitle("导入来源")
        .navigationDestination(for: AccountAdjustmentStep.self) { step in
            switch step {
            case .review:
                AccountAdjustmentReviewPage(accountID: accountID, rows: $rows, cashChoice: $cashChoice, cash: $cash) {
                    do {
                        plan = try vm.previewAdjustment(accountID: accountID, rows: rows,
                            cashChoice: cashChoice, newCash: Double(cash))
                        path.append(.confirm)
                    } catch { plan = nil; message = "未生成计划：核对币种、数值、现金选择及重复行" }
                } message: { message }
            case .confirm:
                if let plan {
                    AccountAdjustmentConfirmPage(accountID: accountID, rows: rows, cashChoice: cashChoice, plan: plan) {
                        message = vm.confirmRestore(plan) ? "校准已保存，不生成成交" : (vm.ledgerError ?? "未写入")
                        self.plan = nil; path.removeAll()
                    } cancel: { self.plan = nil; path.removeLast() }
                } else { Text("预览已失效，请返回重新核对；尚未写入") }
            }
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result else { message = "已取消，未写入"; return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count <= 1048576,
                  let text = String(data: data, encoding: .utf8) else { message = "文件无法读取；仅支持1MB内UTF-8模板CSV"; return }
            csv = text; rows = []; plan = nil
            message = "已读入本地文件，尚未写账；请解析并核对"
        }
        .onChange(of: csv) { _ in plan = nil }
        .onChange(of: cashChoice) { _ in plan = nil }
        .onChange(of: cash) { _ in plan = nil }
        }
    }
    private func parse() {
        plan = nil
        guard let market = vm.accountSafety[accountID]?.market else { message = "先核对账户市场币种"; return }
        var parsed: [HoldingAdjustmentRow] = []
        for line in csv.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if fields == ["code", "shares", "cost"] || fields == ["代码", "股数", "成本"] { continue }
            guard fields.count == 3, StockCodeParser.isValid(code: fields[0], market: market),
                  let shares = Int(fields[1]), shares > 0, let cost = Double(fields[2]), cost.isFinite, cost > 0 else {
                rows = []; message = "存在无效行，尚未写入"; return
            }
            parsed.append(HoldingAdjustmentRow(position: Position(code: fields[0], name: fields[0], shares: shares, cost: cost, market: market)))
        }
        rows = parsed; message = "逐项核对；取消和预览不写账"
    }
}

private enum AccountAdjustmentStep: Hashable { case review, confirm }

struct AccountAdjustmentReviewPage: View {
    @EnvironmentObject var vm: AppViewModel
    let accountID: UUID
    @Binding var rows: [HoldingAdjustmentRow]
    @Binding var cashChoice: String
    @Binding var cash: String
    let preview: () -> Void
    let message: () -> String
    var body: some View {
        AppPage(title: "导入核对") {
            SpaceCard {
                CardTitle(title: "逐项核对", sub: "目标账户市场币种明确后才能生成计划")
                Text(vm.accounts.first { $0.id == accountID }?.name ?? "账户不存在")
                ForEach($rows) { $row in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(row.position.code) · \(row.position.shares)股 · 每股成本\(row.position.cost)")
                        Picker("处理", selection: $row.action) {
                            Text("合并").tag("merge"); Text("替换").tag("replace"); Text("跳过").tag("skip")
                        }.pickerStyle(.segmented)
                    }.padding(.vertical, 8)
                }
            }
            SpaceCard {
                Text("现金必须明确选择").font(.headline)
                Picker("现金处理", selection: $cashChoice) {
                    Text("未选择").tag(""); Text("保留现有现金").tag("keep"); Text("填写新余额").tag("set")
                }
                if cashChoice == "set" { TextField("新现金余额", text: $cash).keyboardType(.decimalPad).textFieldStyle(.roundedBorder) }
                Text("本金保持不变。买入日未知，不自动赋予T+1卖出资格；暂停边界保留。")
                    .font(.caption).foregroundStyle(.secondary)
                Button("生成确认预览", action: preview).buttonStyle(.borderedProminent)
                    .frame(minHeight: 44).disabled(rows.isEmpty || cashChoice.isEmpty)
                if !message().isEmpty { Text(message()) }
            }
        }.navigationTitle("导入核对")
    }
}

struct AccountAdjustmentConfirmPage: View {
    @EnvironmentObject var vm: AppViewModel
    let accountID: UUID
    let rows: [HoldingAdjustmentRow]
    let cashChoice: String
    let plan: LedgerRestorePlan
    let confirm: () -> Void
    let cancel: () -> Void
    var body: some View {
        AppPage(title: "导入确认") {
            if let next = try? JSONDecoder().decode(AccountStatePackage.self, from: plan.bytes),
               let account = next.accounts.first(where: { $0.id == accountID }) {
                SpaceCard {
                    CardTitle(title: "确认变更", sub: account.name)
                    Text("现金：\(vm.accounts.first { $0.id == accountID }?.cash ?? 0) → \(account.cash)")
                    Text(cashChoice == "keep" ? "已选择：保留现有现金" : "已选择：填写新现金余额（独立现金校准审计）")
                    ForEach(rows) { row in
                        let old = vm.accounts.first { $0.id == accountID }?.positions.first { $0.id == row.position.id }
                        let changed = account.positions.first { $0.id == row.position.id }
                        Text("\(row.position.code) · \(row.action == "skip" ? "跳过" : row.action == "merge" ? "合并" : "替换")：\(old?.shares ?? 0)股 / 成本\(old?.cost ?? 0) → \(changed?.shares ?? 0)股 / 成本\(changed?.cost ?? 0)")
                    }
                    Text("本金保持\(account.principal)；持仓\(account.positions.count)只。买入日未知，A股卖出暂停；绩效待建立基线，此前区间不可比。暂停边界保留。")
                        .font(.caption).foregroundStyle(.secondary)
                    if vm.ledger?.state.revision != plan.baseRevision {
                        Text("原账已有变化，预览失效。请返回重新核对。").foregroundStyle(Color.warningGPT)
                    }
                    Button("确认持仓校准", action: confirm).buttonStyle(.borderedProminent)
                        .frame(minHeight: 44).disabled(vm.ledger?.state.revision != plan.baseRevision)
                    Button("返回修改/取消", action: cancel).frame(minHeight: 44)
                }
            } else { Text("计划数据无效，未写入。请返回重新核对。") }
        }.navigationTitle("导入确认")
    }
}

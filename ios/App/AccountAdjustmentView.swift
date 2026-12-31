import SwiftUI
import UniformTypeIdentifiers

struct AccountAdjustmentView: View {
    @EnvironmentObject var vm: AppViewModel
    let accountID: UUID
    @State private var csv = ""
    @State private var rows: [HoldingAdjustmentRow] = []
    @State private var cashChoice = ""
    @State private var cash = ""
    @State private var plan: LedgerRestorePlan?
    @State private var message = ""
    @State private var showFile = false
    var body: some View {
        Form {
            Text("仅记账持仓校准，不生成成交，不改本金，不猜测外部流入。旧独立持仓不会自动搬入。")
            Text("目标：\(vm.accounts.first { $0.id == accountID }?.name ?? "未知账户") · \(vm.accountSafety[accountID]?.currency ?? "币种待核对")")
            Section("1 资料：每行代码,股数,每股成本") {
                Button("选择本地CSV文件") { showFile = true }
                TextEditor(text: $csv).frame(minHeight: 100)
                Button("解析并逐项核对") { parse() }
            }
            Section("2 逐项处理") {
                ForEach($rows) { $row in
                    VStack(alignment: .leading) {
                        Text("\(row.position.code) · \(row.position.shares)股 · 成本\(row.position.cost)")
                        Picker("处理", selection: $row.action) {
                            Text("合并").tag("merge"); Text("替换").tag("replace"); Text("跳过").tag("skip")
                        }.onChange(of: row.action) { _ in plan = nil }
                    }
                }
                Picker("现金必须明确选择", selection: $cashChoice) {
                    Text("未选择").tag(""); Text("保留现有现金").tag("keep"); Text("填写新余额").tag("set")
                }
                if cashChoice == "set" { TextField("新现金余额", text: $cash).keyboardType(.decimalPad) }
                Button("生成确认预览") {
                    do {
                        plan = try vm.previewAdjustment(accountID: accountID, rows: rows,
                            cashChoice: cashChoice, newCash: Double(cash))
                    } catch { plan = nil; message = "未生成计划：核对币种、数值、现金选择及重复行" }
                }.disabled(rows.isEmpty || cashChoice.isEmpty)
            }
            if let plan, let next = try? JSONDecoder().decode(AccountStatePackage.self, from: plan.bytes),
               let account = next.accounts.first(where: { $0.id == accountID }) {
                Section("3 确认写入") {
                    Text("现金：\(vm.accounts.first { $0.id == accountID }?.cash ?? 0) → \(account.cash)")
                    Text(cashChoice == "keep" ? "已选择：保留现有现金" : "已选择：填写新现金余额（独立现金校准审计）")
                    ForEach(rows) { row in
                        let old = vm.accounts.first { $0.id == accountID }?.positions.first { $0.id == row.position.id }
                        let changed = account.positions.first { $0.id == row.position.id }
                        Text("\(row.position.code) · \(row.action == "skip" ? "跳过" : row.action == "merge" ? "合并" : "替换")：\(old?.shares ?? 0)股 / 成本\(old?.cost ?? 0) → \(changed?.shares ?? 0)股 / 成本\(changed?.cost ?? 0)")
                    }
                    Text("本金保持\(account.principal)；持仓\(account.positions.count)只。买入日未知，A股卖出暂停；绩效待建立基线，此前区间不可比。暂停边界保留。")
                    Button("确认持仓校准") {
                        message = vm.confirmRestore(plan) ? "校准已保存，不生成成交" : (vm.ledgerError ?? "未写入")
                        self.plan = nil
                    }
                    Button("返回修改/取消") { self.plan = nil }
                }
            }
            Text(message)
        }
        .navigationTitle("账户持仓校准")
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

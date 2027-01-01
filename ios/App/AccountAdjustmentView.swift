import SwiftUI
import UniformTypeIdentifiers
import PhotosUI
import UIKit

struct AccountAdjustmentView: View {
    @EnvironmentObject var vm: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var csvFocused: Bool
    let accountID: UUID
    @State private var path: [AccountAdjustmentStep] = []
    @State private var csv = ""
    @State private var rows: [HoldingAdjustmentRow] = []
    @State private var cashChoice = ""
    @State private var cash = ""
    @State private var plan: LedgerRestorePlan?
    @State private var confirmationPlan: LedgerRestorePlan?
    @State private var confirmationRows: [HoldingAdjustmentRow] = []
    @State private var confirmationCashChoice = ""
    @State private var message = ""
    @State private var showFile = false
    @State private var source = "csv"
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var previewImages: [UIImage] = []
    @State private var recognizing = false
    var body: some View {
        NavigationStack(path: $path) {
        AppPage(title: "持仓导入 · 选择资料") {
            ImportStepHeading(step: 1, title: "先选择资料")
            SpaceCard {
                CardTitle(title: "目标账户", sub: vm.accounts.first { $0.id == accountID }?.name ?? "未知账户")
                Text("\(vm.accountSafety[accountID]?.market?.displayName ?? "市场待核对") · \(vm.accountSafety[accountID]?.currency ?? "币种待核对")")
            }
            SpaceCard {
                CardTitle(title: "选择资料来源", sub: "记账持仓校准 · 确认前不写入")
                PhotosPicker(selection: $photoItems, maxSelectionCount: 3, matching: .images) {
                    CompactMenuRow(icon: "viewfinder", title: "截图本地识别", subtitle: "Vision本地处理，图片和文字不上传")
                }.disabled(recognizing)
                Button { showFile = true } label: { CompactMenuRow(icon: "doc.text", title: "CSV文件", subtitle: "UTF-8模板：代码、股数、每股成本") }.buttonStyle(.plain).disabled(recognizing)
                if recognizing { ProgressView("正在本地识别，尚未写账…") }
                if source == "image", !previewImages.isEmpty {
                    ScrollView(.horizontal) { HStack { ForEach(Array(previewImages.enumerated()), id: \.offset) { _, image in Image(uiImage: image).resizable().scaledToFit().frame(width: 70, height: 92).clipShape(RoundedRectangle(cornerRadius: 8)) } } }
                    Text("本地识别到\(rows.count)项；数量或成本不明会留待修改，不拿现价代替成本。").font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup("手工填写或查看CSV") {
                    Text("每行代码,股数,每股成本；仅支持1MB内UTF-8。").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $csv).frame(minHeight: 110).accessibilityLabel("持仓CSV文本").disabled(recognizing)
                        .focused($csvFocused)
                        .onChange(of: csv) { _ in source = "csv"; rows = []; previewImages = [] }
                }
                Button("下一步：逐只核对") { if source == "csv" { parse() }; if !rows.isEmpty { path.append(.review) } }
                    .buttonStyle(PrimaryPageButtonStyle()).frame(minHeight: 44)
                    .disabled(recognizing || (source == "csv" ? csv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : rows.isEmpty))
                if !message.isEmpty { Text(message).accessibilityIdentifier("adjustment-message") }
            }
            Text("仅记账持仓校准，不生成成交，不改本金，不猜测外部流入。旧独立持仓不会自动搬入。").font(.caption).foregroundStyle(.secondary)
        }
        .navigationTitle("导入来源")
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button("取消导入") { csvFocused = false; dismiss() } }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("完成输入") { csvFocused = false } }
        }
        .navigationDestination(for: AccountAdjustmentStep.self) { step in
            switch step {
            case .review:
                AccountAdjustmentReviewPage(accountID: accountID, rows: Binding(get: { rows }, set: { plan = nil; rows = $0 }), cashChoice: Binding(get: { cashChoice }, set: { plan = nil; cashChoice = $0 }), cash: Binding(get: { cash }, set: { plan = nil; cash = $0 })) {
                    do {
                        guard HoldingImportParser.canPreview(rows, market: vm.accountSafety[accountID]?.market, cashChoice: cashChoice, cash: cash) else { throw StateError.invalid }
                        plan = try vm.previewAdjustment(accountID: accountID, rows: rows,
                            cashChoice: cashChoice, newCash: Double(cash))
                        confirmationPlan = plan
                        confirmationRows = rows; confirmationCashChoice = cashChoice
                        if let plan { path.append(.confirm(ImportConfirmationSnapshot(plan: plan, rows: rows, cashChoice: cashChoice))) }
                    } catch { plan = nil; message = "未生成计划：核对币种、数值、现金选择及重复行" }
                } message: { message }
            case .confirm(let snapshot):
                let plan = snapshot.plan
                    AccountAdjustmentConfirmPage(accountID: accountID, rows: snapshot.rows, cashChoice: snapshot.cashChoice, plan: plan) {
                        if vm.confirmRestore(plan) {
                            message = "校准已保存，不生成成交"
                            self.plan = nil; confirmationPlan = nil; rows = []; csv = ""; previewImages = []; source = "csv"; path.removeAll()
                        } else { message = vm.ledgerError ?? "保存结果未确认；保留同一计划，可重试" }
                    } cancel: { self.plan = nil; confirmationPlan = nil; path.removeLast() }
                    if !message.isEmpty { Text(message).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            guard case .success(let url) = result else { message = "已取消，未写入"; return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1048576,
                  let data = try? Data(contentsOf: url), data.count <= 1048576,
                  let text = String(data: data, encoding: .utf8) else { message = "文件无法读取；仅支持1MB内UTF-8模板CSV"; return }
            source = "csv"; csv = text; rows = []; plan = nil; previewImages = []
            message = "已读入本地文件，尚未写账；请解析并核对"
        }
        .onChange(of: csv) { _ in plan = nil }
        .onChange(of: photoItems) { items in if !items.isEmpty { Task { await recognize(items) } } }
        }
    }
    @MainActor private func recognize(_ items: [PhotosPickerItem]) async {
        recognizing = true; source = "image"; rows = []; previewImages = []; plan = nil; message = ""
        defer { recognizing = false; photoItems = [] }
        var lines: [String] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self), data.count <= 8 * 1024 * 1024,
                  let image = UIImage(data: data) else { message = "部分图片无法读取或超过8MB；请核对资料完整性"; continue }
            previewImages.append(image); lines += await WatchlistOCR.recognize(image)
        }
        let candidates = HoldingImport.parse(lines: lines, existingIds: Set(vm.accounts.first { $0.id == accountID }?.positions.map(\.id) ?? []))
        rows = candidates.map { candidate in
            HoldingAdjustmentRow(position: Position(code: candidate.code, name: candidate.name, shares: Int(candidate.sharesText) ?? 0, cost: Double(candidate.costText) ?? 0, market: candidate.market))
        }
        if rows.isEmpty { message = "没有可核对的持仓项。可换清晰截图或改用CSV；未写入账户。" }
        else if message.isEmpty { message = "识别仅是候选。下一步逐项核对市场、代码、股数和成本；尚未写入。" }
    }
    private func parse() {
        plan = nil
        guard let market = vm.accountSafety[accountID]?.market else { message = "先核对账户市场币种"; return }
        do { rows = try HoldingImportParser.parse(csv, market: market); message = "逐项核对；取消和预览不写账" }
        catch { rows = []; message = "存在重复代码或无效行；请检查市场、正整数股数及有效成本。整份未写入。" }
    }
}

private struct ImportConfirmationSnapshot: Hashable {
    let plan: LedgerRestorePlan
    let rows: [HoldingAdjustmentRow]
    let cashChoice: String
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.plan.requestID == rhs.plan.requestID }
    func hash(into hasher: inout Hasher) { hasher.combine(plan.requestID) }
}
private enum AccountAdjustmentStep: Hashable { case review, confirm(ImportConfirmationSnapshot) }

struct AccountAdjustmentReviewPage: View {
    @EnvironmentObject var vm: AppViewModel
    let accountID: UUID
    @Binding var rows: [HoldingAdjustmentRow]
    @Binding var cashChoice: String
    @Binding var cash: String
    let preview: () -> Void
    let message: () -> String
    var body: some View {
        AppPage(title: "持仓导入 · 逐只核对") {
            ImportStepHeading(step: 2, title: "逐项修改并确认")
            SpaceCard {
                CardTitle(title: "逐项核对", sub: "目标账户市场币种明确后才能生成计划")
                Text(vm.accounts.first { $0.id == accountID }?.name ?? "账户不存在")
                Text("\(vm.accountSafety[accountID]?.market?.displayName ?? "市场待核对") · \(vm.accountSafety[accountID]?.currency ?? "币种待核对")").foregroundStyle(.secondary)
            }
            ForEach($rows) { $row in
                SpaceCard {
                    let rowID = row.id
                    HoldingAdjustmentRowEditor(row: $row)
                    Button("不导入此项", role: .destructive) { rows.removeAll { $0.id == rowID } }.frame(minHeight: 44)
                }
            }
            SpaceCard {
                Text("现金必须明确选择").font(.headline)
                Picker("现金处理", selection: $cashChoice) {
                    Text("未选择").tag(""); Text("保留现有现金").tag("keep"); Text("填写新余额").tag("set")
                }
                .accessibilityIdentifier("adjustment-cash-choice")
                if cashChoice == "set" { TextField("新现金余额", text: $cash).keyboardType(.decimalPad).textFieldStyle(.roundedBorder) }
                Text("本金保持不变。买入日未知，不自动赋予T+1卖出资格；暂停边界保留。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("已确认 \(rows.filter(\.reviewed).count)/\(rows.count) 项").font(.subheadline)
                Button("下一步：确认预览", action: preview).buttonStyle(PrimaryPageButtonStyle())
                    .frame(minHeight: 44)
                    .disabled(!HoldingImportParser.canPreview(rows, market: vm.accountSafety[accountID]?.market, cashChoice: cashChoice, cash: cash))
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
        AppPage(title: "持仓导入 · 确认写入") {
            ImportStepHeading(step: 3, title: "核对后写入目标账户")
            if let next = try? JSONDecoder().decode(AccountStatePackage.self, from: plan.bytes),
               let account = next.accounts.first(where: { $0.id == accountID }) {
                SpaceCard {
                    CardTitle(title: "确认变更", sub: account.name)
                    Text("币种 \(next.safety[accountID]?.currency ?? "待核对") · 持仓 \(account.positions.count) 只")
                    let existing = Set(vm.accounts.first { $0.id == accountID }?.positions.map(\.id) ?? [])
                    Text("新增 \(rows.filter { $0.action != "skip" && !existing.contains($0.position.id) }.count)只 · 合并 \(rows.filter { $0.action == "merge" && existing.contains($0.position.id) }.count)只 · 替换 \(rows.filter { $0.action == "replace" && existing.contains($0.position.id) }.count)只 · 跳过 \(rows.filter { $0.action == "skip" }.count)只")
                    Text("现金：\(vm.accountMoney(vm.accounts.first { $0.id == accountID }?.cash ?? 0, account: account)) → \(vm.accountMoney(account.cash, account: account))")
                    Text(cashChoice == "keep" ? "已选择：保留现有现金" : "已选择：填写新现金余额（独立现金校准审计）")
                }
                SpaceCard {
                    Text("逐项变更预览").font(.headline)
                    ForEach(rows) { row in
                        let old = vm.accounts.first { $0.id == accountID }?.positions.first { $0.id == row.position.id }
                        let changed = account.positions.first { $0.id == row.position.id }
                        Text("\(row.position.code) · \(row.action == "skip" ? "跳过" : row.action == "merge" ? "合并" : "替换")")
                            .font(.headline)
                        LabeledContent("股数", value: "\(old?.shares ?? 0) → \(changed?.shares ?? 0)")
                        LabeledContent("每股成本", value: "\(String(format: "%.3f", old?.cost ?? 0)) → \(String(format: "%.3f", changed?.cost ?? 0))")
                            .font(.subheadline).monospacedDigit()
                        Divider()
                    }
                }
                SpaceCard {
                    Text("安全边界保留").font(.headline)
                    Text("本金保持\(vm.accountMoney(account.principal, account: account))；持仓\(account.positions.count)只。买入日未知，A股卖出暂停；绩效待建立基线，此前区间不可比。暂停边界保留。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 16) {
                    if vm.ledger?.state.revision != plan.baseRevision {
                        Text("原账已有变化，预览失效。请返回重新核对。").foregroundStyle(Color.warningGPT)
                    }
                    Button("确认导入到模拟账户", action: confirm).buttonStyle(PrimaryPageButtonStyle())
                        .frame(minHeight: 44).disabled(vm.ledger?.state.revision != plan.baseRevision)
                    Button(action: cancel) {
                        Text("返回修改/取消").frame(maxWidth: .infinity, minHeight: 48)
                    }.buttonStyle(.bordered).padding(.bottom, 24)
                }
            } else { Text("计划数据无效，未写入。请返回重新核对。") }
        }.navigationTitle("导入确认")
    }
}

struct ImportStepHeading: View {
    let step: Int
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("步骤 \(step)/3").font(.subheadline.weight(.semibold)).foregroundStyle(.blue)
            Text(title).font(.title3.weight(.semibold))
            Text("确认前不写入；返回修改后重新生成计划。取消不改原账户。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct HoldingAdjustmentRowEditor: View {
    @Binding var row: HoldingAdjustmentRow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("市场币种", selection: $row.position.market) { Text("A股 · CNY").tag(StockMarket.a); Text("港股 · HKD").tag(StockMarket.hk) }.pickerStyle(.segmented)
            TextField("证券名称", text: $row.position.name)
            LabeledContent("代码") { TextField("证券代码", text: $row.position.code).keyboardType(.numberPad) }
            LabeledContent("股数（股）") { TextField("股数", value: $row.position.shares, format: .number).keyboardType(.numberPad) }
            LabeledContent("每股成本") { TextField("每股成本", value: $row.position.cost, format: .number).keyboardType(.decimalPad) }
            Picker("重复项处理", selection: $row.action) {
                Text("合并").tag("merge"); Text("替换").tag("replace"); Text("跳过").tag("skip")
            }.pickerStyle(.segmented)
            Toggle("已核对市场、代码、股数、成本和处理方式", isOn: $row.reviewed)
        }.textFieldStyle(.roundedBorder).padding(.vertical, 8)
        .onChange(of: row.position.code) { _ in row.reviewed = false; row.position.name = row.position.code }
        .onChange(of: row.position.name) { _ in row.reviewed = false }
        .onChange(of: row.position.market) { _ in row.reviewed = false }
        .onChange(of: row.position.shares) { _ in row.reviewed = false }
        .onChange(of: row.position.cost) { _ in row.reviewed = false }
        .onChange(of: row.action) { _ in row.reviewed = false }
    }
}

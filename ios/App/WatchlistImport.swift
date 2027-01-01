import SwiftUI
import PhotosUI
import Vision
import UIKit

// MARK: - 自选截图导入：选截图 -> 本机 OCR 识别代码/名称 -> 勾选确认 -> 导入自选
// OCR 在手机本地跑（Vision），图片和识别文字不上传；只有名称时必须手工核对代码。

struct ImportCandidate: Identifiable {
var code: String
var name: String
var market: StockMarket = .a
var selected: Bool = true
var already: Bool = false // 已在自选里
var reviewed: Bool = false // 识别成功不等于用户核对
var id: String { "\(market.rawValue):\(code)" }
var displayCode: String { market == .hk ? "\(code).HK" : code }
}

enum WatchlistOCR {
/// 识别一张图里的全部文字行（按从上到下、从左到右排）
static func recognize(_ image: UIImage) async -> [String] {
guard let cg = image.cgImage else { return []}
let orientation: CGImagePropertyOrientation
switch image.imageOrientation {
case .up: orientation = .up
case .down: orientation = .down
case .left: orientation = .left
case .right: orientation = .right
case .upMirrored: orientation = .upMirrored
case .downMirrored: orientation = .downMirrored
case .leftMirrored: orientation = .leftMirrored
case .rightMirrored: orientation = .rightMirrored
@unknown default: orientation = .up
}
return await Task.detached(priority: .userInitiated) {
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["zh-Hans", "en-US"]
request.usesLanguageCorrection = false // 纠错会改代码和股名，关掉
let handler = VNImageRequestHandler(cgImage: cg, orientation: orientation, options: [:])
do { try handler.perform([request])} catch { return []}
let obs = (request.results ?? []).sorted {
if abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.012 {
return $0.boundingBox.midY > $1.boundingBox.midY
}
return $0.boundingBox.minX < $1.boundingBox.minX
}
return obs.compactMap { $0.topCandidates(1).first?.string}
}.value
}

// A股/ETF/北交所常见代码前缀，挡掉日期、金额等误认的6位数字
private static let validPrefixes: Set<String> = [
"60", "68", // 沪市主板/科创板
"00", "30", // 深市主板/创业板
"51", "52", "53", "56", "58", // 沪市ETF/LOF
"15", "16", "18", // 深市ETF/LOF
"43", "83", "87", "92" // 北交所
]

static func isValidCode(_ code: String) -> Bool {
code.count == 6 && code.allSatisfy(\.isNumber)
&& validPrefixes.contains(String(code.prefix(2)))
}

private static let stopwords: Set<String> = [
"自选", "自选股", "全部自选", "我的自选", "全部", "名称", "代码", "现价", "最新价",
"涨跌幅", "涨跌", "今开", "最高", "最低", "昨收", "开盘", "收盘", "成交量", "成交额",
"市值", "总市值", "流通市值", "市盈率", "换手率", "持仓", "持仓股", "成本", "成本价",
"盈亏", "浮动盈亏", "股票", "基金", "指数", "行情", "搜索", "添加", "编辑", "删除",
"排序", "分组", "默认", "沪深", "港股", "美股", "北证", "上证指数", "深证成指",
"创业板指", "科创板", "涨幅榜", "跌幅榜", "涨停", "跌停", "买入", "卖出", "委托",
"成交", "资产", "总资产", "可用", "冻结", "参考市值", "市价", "限价", "今日", "昨日",
"涨幅", "跌幅", "量比", "振幅", "主力", "净流入", "板块", "概念", "行业", "龙虎榜",
"公告", "资讯", "研报", "财务", "简况", "分时", "日线", "周线", "月线", "分钟"
]

/// 全角数字转半角、去掉数字中间的空格（600 519 -> 600519）
private static func normalize(_ s: String) -> String {
var out = ""
for ch in s {
if let v = ch.unicodeScalars.first, v.value >= 0xFF10, v.value <= 0xFF19 {
out.append(Character(UnicodeScalar(v.value - 0xFF10 + 0x30)!))
} else {
out.append(ch)
}
}
// 去掉两个数字之间的空格
var result = ""
let chars = Array(out)
for i in chars.indices {
if chars[i] == " ", i > 0, i + 1 < chars.count,
chars[i - 1].isNumber, chars[i + 1].isNumber { continue}
result.append(chars[i])
}
return result
}

/// 从一行文字里挑出像股名的片段（中文为主，可带 ETF/A/B 等后缀）
private static func nameIn(_ line: String) -> String? {
var s = normalize(line)
// 去掉代码、价格、百分比等数字串
s = s.replacingOccurrences(of: #"[0-9][0-9,\.]*%?"#, with: " ", options: .regularExpression)
s = s.replacingOccurrences(of: #"[+\-—_·•:：/\\|()（）\[\]<>《》]"#, with: " ", options: .regularExpression)
let parts = s.split(separator: " ").map(String.init)
for p in parts {
let cleaned = p.trimmingCharacters(in: .whitespaces)
guard cleaned.count >= 2, cleaned.count <= 12 else { continue}
guard !stopwords.contains(cleaned) else { continue}
// 至少两个汉字，或 ETF 这类纯字母基金名不单独认（容易误认）
let han = cleaned.filter { $0.unicodeScalars.first.map { $0.value >= 0x4E00 && $0.value <= 0x9FFF} ?? false}.count
if han >= 2 { return cleaned}
}
return nil
}

/// 解析 OCR 文字行：先认代码（同行或邻行配名称），剩下的纯名称行交给搜索接口反查
static func parse(lines: [String], existing: Set<String>)
-> (found: [ImportCandidate], nameOnly: [String]) {
let norm = lines.map(normalize)
var found: [ImportCandidate] = []
var seen = Set<String>()
var usedNameLines = Set<Int>()
// 港股代码：带 HK 标记（700.HK / HK00700）或5位0开头（00700）才认，
// 纯短数字不猜，避免把价格/日期误认成港股
let hkRegex = try! NSRegularExpression(
pattern: #"(?i)(?:HK\s*(\d{1,5})|(\d{1,5})\s*\.\s*HK|(?<!\d)(0\d{4})(?!\d))"#)
for (i, line) in norm.enumerated() {
let ns = line as NSString
for m in hkRegex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
var rawCode = ""
for g in 1...3 where m.range(at: g).location != NSNotFound {
rawCode = ns.substring(with: m.range(at: g)); break
}
guard let n = Int(rawCode), n > 0 else { continue }
let code = String(format: "%05d", n)
let key = "HK:\(code)"
guard !seen.contains(key) else { continue }
seen.insert(key)
var name = nameIn(line)
if name == nil {
for j in [i - 1, i + 1] where norm.indices.contains(j) {
if let nm = nameIn(norm[j]) { name = nm; usedNameLines.insert(j); break }
}
}
let already = existing.contains(key)
found.append(ImportCandidate(code: code,
name: name ?? StockRef.inferHK(code: code).name,
market: .hk, selected: !already, already: already))
}
}
let regex = try! NSRegularExpression(pattern: #"(?<!\d)(\d{6})(?!\d)"#)

for (i, line) in norm.enumerated() {
let ns = line as NSString
for m in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
let code = ns.substring(with: m.range(at: 1))
guard isValidCode(code), !seen.contains("A:\(code)") else { continue}
seen.insert("A:\(code)")
var name = nameIn(line)
if name == nil {
// 名称常在代码的上一行或下一行
for j in [i - 1, i + 1] where norm.indices.contains(j) {
if let n = nameIn(norm[j]), !norm[j].contains(where: \.isNumber) || norm[j].count <= 12 {
name = n; usedNameLines.insert(j); break
}
}
}
let already = existing.contains("A:\(code)")
found.append(ImportCandidate(code: code,
name: name ?? StockRef.infer(code: code).name,
selected: !already, already: already))
}
}

// 没有代码、只有名称的行（同花顺等自选截图常这样）
var nameOnly: [String] = []
let pairedNames = Set(found.map(\.name))
for (i, line) in norm.enumerated() where !usedNameLines.contains(i) {
guard !line.contains("%") else { continue}
// 整行基本就是一个名称（可带少量数字后缀如 ETF 代码位已处理）
let trimmed = line.trimmingCharacters(in: .whitespaces)
guard trimmed.count >= 2, trimmed.count <= 12 else { continue}
guard let n = nameIn(trimmed), n == trimmed.replacingOccurrences(of: " ", with: "") else { continue}
guard !pairedNames.contains(n), !nameOnly.contains(n) else { continue}
nameOnly.append(n)
if nameOnly.count >= 30 { break}
}
return (found, nameOnly)
}
}

// MARK: - 导入界面

struct WatchlistImportView: View {
@EnvironmentObject var vm: AppViewModel
@Environment(\.dismiss) private var dismiss
@AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAppearanceGPT") private var appearancePreference = ""
    @AppStorage("appAccentGPT") private var accentPreference = ""
@State private var pickerItems: [PhotosPickerItem] = []
@State private var images: [UIImage] = []
@State private var candidates: [ImportCandidate] = []
@State private var busy = false
@State private var message = ""

init(candidates: [ImportCandidate] = []) {
    _candidates = State(initialValue: candidates)
}

private var selectedCount: Int { candidates.filter { $0.selected && !$0.already }.count }
private var reviewedCount: Int { candidates.filter { $0.selected && !$0.already && $0.reviewed }.count }
private var canConfirm: Bool { selectedCount > 0 && reviewedCount == selectedCount }

var body: some View {
let t = AppTheme.current(raw)
NavigationStack {
PageScroll {
SpaceCard {
HStack { Label("本地识别", systemImage: "iphone").font(.headline); Spacer(); Text("步骤 \(candidates.isEmpty ? 1 : 2)/3").font(.subheadline).foregroundStyle(t.accent) }
Text("选取截图 → 识别并核对 → 加入自选").font(.caption).foregroundStyle(t.dim)
PhotosPicker(selection: $pickerItems, maxSelectionCount: 5, matching:.images) {
HStack(spacing: 8) {
Image(systemName: "photo.on.rectangle")
Text(images.isEmpty ? "选截图（最多5张）" : "重新选截图").font(.body.bold())
Spacer()
Image(systemName: "chevron.right").foregroundStyle(t.dim)
}
.padding(14).background(t.surface2)
.clipShape(RoundedRectangle(cornerRadius: 12))
.overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(t.border))
}
.foregroundStyle(.primary)
Text("识别在手机本地完成，图片与文字不上传。逐项核对市场、代码和名称后加入；港股短数字不猜。")
.font(.footnote).foregroundStyle(t.dim)
if busy {
HStack(spacing: 10) {
ProgressView()
Text("识别中…").foregroundStyle(t.dim)
}
}
if !images.isEmpty {
ScrollView(.horizontal, showsIndicators: false) {
HStack(spacing: 8) {
ForEach(Array(images.enumerated()), id: \.offset) { _, img in
Image(uiImage: img).resizable().scaledToFill()
.frame(width: 72, height: 96)
.clipShape(RoundedRectangle(cornerRadius: 10))
}
}
}
}
if !message.isEmpty {
Text(message).font(.subheadline).foregroundStyle(t.dim)
}
}

if !candidates.isEmpty {
SpaceCard {
CardTitle(title: "识别结果 \(candidates.count) 项", sub: "可取消选择排除该项；选中项必须逐项核对")
ForEach(candidates.indices, id: \.self) { index in
VStack(alignment: .leading, spacing: 8) {
Toggle(candidates[index].name.isEmpty ? "待核对名称" : candidates[index].name, isOn: $candidates[index].selected)
.disabled(vm.watchlist.contains { $0.id == candidates[index].id } || !StockCodeParser.isValid(code: candidates[index].code, market: candidates[index].market))
Picker("市场", selection: $candidates[index].market) {
Text("A股").tag(StockMarket.a); Text("港股").tag(StockMarket.hk)
}
HStack {
TextField("核对代码", text: $candidates[index].code).autocorrectionDisabled().textFieldStyle(.roundedBorder)
TextField("核对名称", text: $candidates[index].name).textFieldStyle(.roundedBorder)
}.frame(minHeight: 44)
Toggle("已核对市场、代码和名称", isOn: $candidates[index].reviewed).font(.subheadline)
.disabled(!StockCodeParser.isValid(code: candidates[index].code, market: candidates[index].market) || candidates[index].name.trimmingCharacters(in: .whitespaces).isEmpty)
if !candidates[index].reviewed { Label("资料待核对", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(t.warningText) }
}
.onChange(of: candidates[index].code) { _ in candidates[index].selected = false; candidates[index].reviewed = false }
.onChange(of: candidates[index].name) { _ in candidates[index].selected = false; candidates[index].reviewed = false }
.onChange(of: candidates[index].market) { _ in candidates[index].selected = false; candidates[index].reviewed = false }
.padding(12).background(t.surface2).clipShape(RoundedRectangle(cornerRadius: 12))
}
Button {
importSelected()
} label: {
Text("确认后加入 \(selectedCount) 只")
.font(.body.bold()).foregroundStyle(t.onAccent)
.frame(maxWidth:.infinity).padding(.vertical, 13)
.background(canConfirm ? t.accent : t.dim.opacity(0.4))
.clipShape(RoundedRectangle(cornerRadius: 12))
}
.disabled(!canConfirm)
Text("已确认 \(reviewedCount)/\(selectedCount) 项 · 取消不改自选").font(.caption).foregroundStyle(t.dim)
}
}
}
.navigationTitle("截图导入")
.navigationBarTitleDisplayMode(.inline)
.toolbar {
ToolbarItem(placement:.cancellationAction) {
Button("取消") { dismiss()}
}
}
.onChange(of: pickerItems) { items in
guard !items.isEmpty else { return}
Task { await load(items)}
}
}
}

private func load(_ items: [PhotosPickerItem]) async {
busy = true; message = ""; candidates = []; images = []
var lines: [String] = []
var loadFailed = 0
for item in items {
if let data = try? await item.loadTransferable(type: Data.self),
let img = UIImage(data: data) {
images.append(img)
lines += await WatchlistOCR.recognize(img)
} else {
loadFailed += 1
}
}
pickerItems = [] // 清空选择，同一张图也能重新选一次
let existing = Set(vm.watchlist.map(\.id))
let parsed = WatchlistOCR.parse(lines: lines, existing: existing)
var out = parsed.found
// Names without a code stay unconfirmed; neither image nor extracted text is sent to a service.
let unresolved = parsed.nameOnly.count
for name in parsed.nameOnly {
out.append(ImportCandidate(code: "", name: name, selected: false))
}
candidates = out
busy = false
if loadFailed > 0 && out.isEmpty {
message = "有 \(loadFailed) 张图读不出来，换一张截图再试。"
} else if out.isEmpty {
message = "没识别到股票。换一张包含股票代码或名称的自选列表截图再试，图别太糊。"
} else if unresolved > 0 {
message = "有 \(unresolved) 项只有名称，请手工核对市场和代码后勾选；图片和识别文字均未上传。"
} else {
message = "核对一下，没认错就点导入。"
}
}

private func importSelected() {
let existing = Set(vm.watchlist.map(\.id))
let toAdd: [StockRef]
do { toAdd = try WatchlistConfirmation.additions(candidates, existing: existing) }
catch { message = "存在未核对代码、名称或重复项，整批未加入"; return }
guard !toAdd.isEmpty else { return }
guard vm.commitLedger(change: { state in state.watchlist += toAdd }) else { message = vm.ledgerError ?? "未导入"; return }
let added = Set(toAdd.map(\.id))
candidates = candidates.map { c in
var c = c
if added.contains(c.id) { c.already = true; c.selected = false}
return c
}
message = "已导入 \(toAdd.count) 只到自选，正在刷新行情。"
Task { await vm.refresh()}
}
}

#if DEBUG
import SwiftUI
import CryptoKit

// Visible only in the explicitly enabled, offline UI-test host, never in Release.
// Buttons exercise failure/retry transport seams; business confirmation stays in production views.
struct LedgerUITestControls: View {
    @EnvironmentObject var vm: AppViewModel
    var prefix = "test"
    @State private var result = ""
    var body: some View {
        VStack(spacing: 0) {
            Text("positions=" + vm.accounts.flatMap { $0.positions }.map { "\($0.code):\($0.shares):\($0.cost)" }.joined(separator: ";"))
                .accessibilityIdentifier("\(prefix)-position-state")
            Text("requests=\(vm.ledger?.state.processedRequestIDs.count ?? -1)")
                .accessibilityIdentifier("\(prefix)-request-count")
            Text(vm.accounts.map { "cash=\($0.cash)|principal=\($0.principal)|trades=\($0.trades.count)|paused=\(vm.accountSafety[$0.id]?.pauseReason == nil ? 0 : 1)" }.joined(separator: ";"))
                .accessibilityIdentifier("\(prefix)-account-state")
            Text(vm.ledger?.testDiskBytes.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } ?? "unreadable")
                .accessibilityIdentifier("\(prefix)-disk-hash")
            HStack {
                Button("注入写失败") { vm.ledger?.testRejectNextWrite = true; result = "下一次原子写入将失败" }
                    .accessibilityIdentifier("\(prefix)-fail-next-write")
                Button("外部提交") {
                    do { try vm.ledger?.testCommitFromAnotherSession(); result = "独立会话已提交" }
                    catch { result = "注入失败：\(error)" }
                }.accessibilityIdentifier("\(prefix)-external-commit")
                Button("重放同请求") {
                    guard let plan = vm.testLastRestorePlan else { result = "没有请求"; return }
                    result = vm.confirmRestore(plan) ? "同请求已处理" : "同请求被拒绝"
                }.accessibilityIdentifier("\(prefix)-replay-request")
            }.frame(minHeight: 32)
            Text(result).accessibilityIdentifier("\(prefix)-control-result")
        }.font(.system(size: 8)).lineLimit(1)
    }
}
#endif

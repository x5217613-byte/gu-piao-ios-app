import SwiftUI

enum DataViewState: Equatable { case empty, loading, failed, expired, conflict }
struct DataStateView: View {
    let state: DataViewState
    let title: String
    let detail: String
    var retry: (() -> Void)? = nil
    private var icon: String {
        switch state {
        case .empty: return "tray"
        case .loading: return "clock"
        case .failed: return "exclamationmark.circle"
        case .expired: return "clock.badge.exclamationmark"
        case .conflict: return "arrow.left.arrow.right"
        }
    }
    private var warning: Bool { state == .failed || state == .expired || state == .conflict }
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if state == .loading { ProgressView().frame(width: 32) }
            else { Image(systemName: icon).font(.title2).foregroundStyle(warning ? Color.warningGPT : Color.blue).frame(width: 32) }
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let retry { Button("重试", action: retry).buttonStyle(.borderedProminent) }
            }
            Spacer(minLength: 0)
        }.padding(warning ? 12 : 0).padding(.vertical, warning ? 0 : 16)
            .background(warning ? Color.warningGPT.opacity(0.10) : Color.clear).clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .contain)
    }
}

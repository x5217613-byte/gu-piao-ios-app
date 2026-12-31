import SwiftUI

struct LoadingCards: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("正在更新，请稍候", systemImage: "clock")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(0..<3) { _ in
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.secondary.opacity(0.12)).frame(height: 66)
                    .accessibilityHidden(true)
            }
        }.accessibilityLabel("正在加载，尚无新数据")
    }
}

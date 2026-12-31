import SwiftUI

struct DigestSummaryRow: View {
    let title: String
    let subtitle: String
    let warning: Bool
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: warning ? "exclamationmark.circle" : "doc.text")
                .font(.title3).foregroundStyle(warning ? Color.warningGPT : Color.blue).frame(width: 26)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.body.weight(.semibold)).lineLimit(size.isAccessibilitySize ? nil : 2)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(size.isAccessibilitySize ? nil : 1)
            }
            Spacer(minLength: 2)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }.frame(minHeight: 60).padding(.horizontal, warning ? 10 : 0).padding(.vertical, 6)
            .background(warning ? Color.warningGPT.opacity(0.10) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .ignore).accessibilityLabel(title + " · " + subtitle)
    }
}

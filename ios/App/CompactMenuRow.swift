import SwiftUI

struct CompactMenuRow: View {
    let icon: String
    let title: String
    let subtitle: String
    @ScaledMetric(relativeTo: .body) private var rowHeight = 60.0
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 23)).foregroundStyle(.blue).frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }.frame(minHeight: rowHeight).padding(.vertical, 3).contentShape(Rectangle())
    }
}

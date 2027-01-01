import SwiftUI

/// Same-account, fully valued allocation only. Unknown assets must never be drawn as zero.
struct AllocationRing: View {
    let fraction: Double
    let label: String
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAccentGPT") private var accentPreference = ""
    var body: some View {
        HStack(spacing: 24) {
            ZStack {
                Circle().stroke(AppTheme.current(raw).accent.opacity(0.12), lineWidth: 18)
                Circle().trim(from: 0, to: min(1, max(0, fraction))).stroke(AppTheme.current(raw).accent, style: StrokeStyle(lineWidth: 18, lineCap: .butt)).rotationEffect(.degrees(-90))
                VStack(spacing: 4) { Text("总资产占比").font(.caption).foregroundStyle(.secondary); Text(String(format: "%.1f%%", fraction * 100)).font(.title3.weight(.bold)) }
            }.frame(width: 132, height: 132).padding(9)
            Text(label).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

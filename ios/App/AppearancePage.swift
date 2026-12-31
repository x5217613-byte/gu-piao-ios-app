import SwiftUI
import UIKit

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { self == .system ? "跟随系统" : self == .light ? "浅色" : "深色" }
    var scheme: ColorScheme? { self == .system ? nil : self == .light ? .light : .dark }
}
enum AppAccent: String, CaseIterable, Identifiable {
    case blue, purple, teal, orange, gray, indigo
    var id: String { rawValue }
    var title: String { ["blue":"蓝", "purple":"紫", "teal":"青", "orange":"橙", "gray":"灰", "indigo":"靛"][rawValue] ?? "蓝" }
    var color: Color {
        switch self {
        case .blue: return Color(red: 0.145, green: 0.388, blue: 0.922)
        case .purple: return Color(red: 0.486, green: 0.227, blue: 0.929)
        case .teal: return Color(red: 0.059, green: 0.463, blue: 0.431)
        case .orange: return Color(red: 0.761, green: 0.255, blue: 0.047)
        case .gray: return Color(red: 0.278, green: 0.333, blue: 0.412)
        case .indigo: return Color(red: 0.310, green: 0.275, blue: 0.898)
        }
    }
}
struct ThemePickerView: View {
    @EnvironmentObject var vm: AppViewModel
    @AppStorage("appAppearanceGPT") private var appearance = ""
    @AppStorage("appAccentGPT") private var accent = ""
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    var body: some View {
        AppPage(title: "主题与换色") {
            SpaceCard {
                Text("外观").font(.headline)
                HStack(spacing: 8) {
                    ForEach(AppAppearance.allCases) { choice in
                        Button { select(appearance: choice.rawValue, accent: accent.isEmpty ? "blue" : accent) } label: {
                            VStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(choice == .dark ? Color.black : choice == .light ? Color.white : Color.gray)
                                    .frame(height: 36).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.4)))
                                Text(choice.title).font(.subheadline)
                                if selectedAppearance == choice { Image(systemName: "checkmark.circle.fill") }
                            }.frame(maxWidth: .infinity, minHeight: 96).padding(8)
                            .background(Color.secondary.opacity(0.06)).clipShape(RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).accessibilityAddTraits(selectedAppearance == choice ? .isSelected : [])
                    }
                }
            }
            SpaceCard {
                Text("强调色").font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                    ForEach(AppAccent.allCases) { choice in
                        Button { select(appearance: selectedAppearance.rawValue, accent: choice.rawValue) } label: {
                            VStack(spacing: 8) {
                                Circle().fill(choice.color).frame(width: 36, height: 36)
                                    .overlay { if selectedAccent == choice { Image(systemName: "checkmark").foregroundStyle(.white) } }
                                Text(choice.title).font(.subheadline)
                            }.frame(minHeight: 64)
                        }.buttonStyle(.plain).accessibilityLabel("\(choice.title)色")
                            .accessibilityAddTraits(selectedAccent == choice ? .isSelected : [])
                    }
                }
            }
            Text("换色只改变按钮与选中态；涨跌含义与正负号保持不变。字号跟随系统，跟随系统外观会响应设备深浅变化。")
                .font(.subheadline).foregroundStyle(.secondary)
            if let error = vm.ledgerError { Text(error).font(.caption).foregroundStyle(.secondary) }
        }
    }
    private var selectedAppearance: AppAppearance { AppAppearance(rawValue: appearance) ?? (AppTheme.current(raw).scheme == .light ? .light : .dark) }
    private var selectedAccent: AppAccent { AppAccent(rawValue: accent) ?? .blue }
    private func select(appearance: String, accent: String) {
        _ = vm.commitLedger { state in state.appearance = appearance; state.accent = accent }
    }
}

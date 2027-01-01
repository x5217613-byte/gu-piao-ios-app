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
    @State private var draftAppearance = AppAppearance.light
    @State private var draftAccent = AppAccent.blue
    @State private var message = ""
    var body: some View {
        AppPage(title: "主题与换色") {
            SpaceCard {
                Text("外观").font(.headline)
                HStack(spacing: 8) {
                    ForEach(AppAppearance.allCases) { choice in
                        Button { select(appearance: choice.rawValue, accent: draftAccent.rawValue) } label: {
                            VStack(spacing: 8) {
                                AppearancePhonePreview(appearance: choice, accent: draftAccent.color)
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 8) {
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
            Text("预览草稿：\(draftAppearance.title) · \(draftAccent.title)色，保存前不改变已保存设置。").accessibilityIdentifier("theme-draft")
            HStack { Text("上涨 +1.00%").foregroundStyle(.red); Text("下跌 −1.00%").foregroundStyle(.green) }
            Button("保存设置") {
                let saved = vm.commitLedger { state in state.appearance = draftAppearance.rawValue; state.accent = draftAccent.rawValue }
                if saved { message = "主题设置已保存" }
            }.buttonStyle(PrimaryPageButtonStyle())
            Button("取消预览，保留已保存主题") { resetDraft(); message = "预览已取消，已保存主题未改变" }.frame(minHeight: 48)
            Text("已保存：\(AppAppearance(rawValue: appearance)?.title ?? "浅色") · \(AppAccent(rawValue: accent)?.title ?? "蓝")色").accessibilityIdentifier("theme-saved")
            if !message.isEmpty { Text(message) }
            if let error = vm.ledgerError { Text(error).font(.caption).foregroundStyle(.secondary) }
        }.onAppear { resetDraft() }
    }
    private var selectedAppearance: AppAppearance { draftAppearance }
    private var selectedAccent: AppAccent { draftAccent }
    private func select(appearance: String, accent: String) {
        draftAppearance = AppAppearance(rawValue: appearance) ?? .light
        draftAccent = AppAccent(rawValue: accent) ?? .blue
        message = ""
    }
    private func resetDraft() {
        draftAppearance = AppAppearance(rawValue: appearance) ?? (AppTheme.current(raw).scheme == .light ? .light : .dark)
        draftAccent = AppAccent(rawValue: accent) ?? .blue
    }
}

struct AppearancePhonePreview: View {
    let appearance: AppAppearance
    let accent: Color
    var body: some View {
        VStack(spacing: 8) {
            Capsule().fill(.gray.opacity(0.5)).frame(width: 28, height: 5)
            RoundedRectangle(cornerRadius: 6).fill(.gray.opacity(0.18)).frame(height: 28)
            ForEach(0..<3) { _ in HStack(spacing: 5) { Circle().fill(.gray.opacity(0.25)).frame(width: 10, height: 10); Capsule().fill(.gray.opacity(0.2)).frame(height: 5) } }
            RoundedRectangle(cornerRadius: 6).fill(accent).frame(height: 18)
        }.padding(10).frame(maxWidth: .infinity).frame(height: 140)
            .background(appearance == .dark ? Color.black.opacity(0.85) : appearance == .system ? Color.gray.opacity(0.18) : Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(accent.opacity(0.5)))
            .accessibilityHidden(true)
    }
}

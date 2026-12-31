import SwiftUI

struct PrimaryPageButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @AppStorage("appThemeGPT") private var raw = AppTheme.light.rawValue
    @AppStorage("appAccentGPT") private var accent = ""
    @AppStorage("appAppearanceGPT") private var appearance = ""
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .padding(.horizontal, 12)
            .background(AppTheme.current(raw).accent)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

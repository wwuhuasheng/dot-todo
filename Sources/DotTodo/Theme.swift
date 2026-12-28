import SwiftUI

enum Theme {
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let ink = Color.primary
    static let muted = Color.secondary
    static let paper = Color(nsColor: .textBackgroundColor)
    static let line = Color(nsColor: .separatorColor)
    static let accent = Color(nsColor: .controlAccentColor)
    static let wash = accent.opacity(0.09)
    static let warning = Color.orange
}

struct ActionStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).frame(height: 32)
            .foregroundStyle(primary ? Color.white : .primary)
            .background(primary ? Theme.accent : Color.secondary.opacity(0.10), in: Capsule())
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
            .contentShape(Capsule())
    }
}

struct PanelCloseButton: View {
    static let reservedWidth: CGFloat = 40
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 21))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(hovered ? Color.red : .primary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel("关闭浮窗")
        .accessibilityHint("清空未保存的草稿")
        .help("关闭浮窗并清空草稿 ⌘W")
    }
}

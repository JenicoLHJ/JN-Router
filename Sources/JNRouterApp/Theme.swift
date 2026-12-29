import SwiftUI
import AppKit

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

enum JNTheme {
    static func dynamic(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    // Surfaces
    static let paper = dynamic(light: 0xFAF9F6, dark: 0x191715)
    static let paperSecondary = dynamic(light: 0xF3F1EB, dark: 0x211F1C)
    static let sidebar = dynamic(light: 0xF5F3ED, dark: 0x1E1C19)
    static let card = dynamic(light: 0xFFFEFB, dark: 0x24211E)
    static let cardMuted = dynamic(light: 0xF8F6F1, dark: 0x201E1B)
    static let input = dynamic(light: 0xFCFBF8, dark: 0x1C1A18)
    static let code = dynamic(light: 0xF2EFE8, dark: 0x131211)
    static let overlay = Color.black.opacity(0.28)

    // Text
    static let ink = dynamic(light: 0x181715, dark: 0xF3EFE7)
    static let inkSecondary = dynamic(light: 0x5F5B53, dark: 0xB8B1A5)
    static let inkTertiary = dynamic(light: 0x969085, dark: 0x878075)
    static let inkInverse = Color(hex: 0xFAF6EE)

    // Lines
    static let hairline = dynamic(light: 0xE8E4DB, dark: 0x332F2B)
    static let hairlineStrong = dynamic(light: 0xD8D2C6, dark: 0x47423C)

    // Brand
    static let terracotta = dynamic(light: 0xD27352, dark: 0xE08A6B)
    static let terracottaDeep = dynamic(light: 0xB65B3D, dark: 0xF0A486)
    static let terracottaSoft = dynamic(light: 0xF6E7DF, dark: 0x3A2921)
    static let brass = dynamic(light: 0xB38A4C, dark: 0xD6B071)
    static let brassSoft = dynamic(light: 0xF1E8D7, dark: 0x342B1E)

    // Semantic
    static let success = dynamic(light: 0x3E7C5A, dark: 0x7BC49B)
    static let successSoft = dynamic(light: 0xE7F1EA, dark: 0x1D3126)
    static let warning = dynamic(light: 0xAD7725, dark: 0xE0B05E)
    static let warningSoft = dynamic(light: 0xF8EEDB, dark: 0x362B1A)
    static let danger = dynamic(light: 0xB5503B, dark: 0xE98A73)
    static let dangerSoft = dynamic(light: 0xFAE9E4, dark: 0x38221D)
    static let info = dynamic(light: 0x4C6E9C, dark: 0x8BB0E2)
    static let infoSoft = dynamic(light: 0xE9EEF6, dark: 0x1D2736)

    // Login art panel (always dark warm ink)
    static let artPanel = Color(hex: 0x1D1A16)
    static let artPanelRaised = Color(hex: 0x26221D)
    static let artInk = Color(hex: 0xF7F1E6)
    static let artMuted = Color(hex: 0xB7AD9C)
    static let artLine = Color(hex: 0x3A342C)
    static let artAccent = Color(hex: 0xE08A6B)
    static let artBrass = Color(hex: 0xD2AD70)
}

enum JNFont {
    static func display(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    static func sans(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// MARK: - Card & input modifiers

struct PaperCardModifier: ViewModifier {
    var padding: CGFloat = 20
    var radius: CGFloat = 16
    var fill: Color = JNTheme.card
    var elevated: Bool = false

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill)
                    .shadow(color: elevated ? Color.black.opacity(0.10) : Color.black.opacity(0.035), radius: elevated ? 22 : 10, x: 0, y: elevated ? 12 : 4)
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(JNTheme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func paperCard(padding: CGFloat = 20, radius: CGFloat = 16, fill: Color = JNTheme.card, elevated: Bool = false) -> some View {
        modifier(PaperCardModifier(padding: padding, radius: radius, fill: fill, elevated: elevated))
    }

    func jnInput(paddingH: CGFloat = 12, paddingV: CGFloat = 9) -> some View {
        self
            .textFieldStyle(.plain)
            .font(JNFont.sans(13.5))
            .foregroundStyle(JNTheme.ink)
            .padding(.horizontal, paddingH)
            .padding(.vertical, paddingV)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
    }
}

// MARK: - Button styles

struct PrimaryButtonStyle: ButtonStyle {
    var fullWidth: Bool = false
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JNFont.sans(compact ? 12.5 : 13.5, weight: .semibold))
            .foregroundStyle(Color(hex: 0xFFFBF4))
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 7 : 10)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
                    .fill(JNTheme.terracotta.opacity(configuration.isPressed ? 0.82 : 1))
            )
            .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
            .shadow(color: JNTheme.terracotta.opacity(configuration.isPressed ? 0.05 : 0.22), radius: 9, x: 0, y: 4)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var fullWidth: Bool = false
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JNFont.sans(compact ? 12.5 : 13.5, weight: .medium))
            .foregroundStyle(JNTheme.ink)
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 7 : 9.5)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
                    .fill(JNTheme.card.opacity(configuration.isPressed ? 0.65 : 1))
            )
            .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct GhostButtonStyle: ButtonStyle {
    var compact: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JNFont.sans(compact ? 12.5 : 13.5, weight: .medium))
            .foregroundStyle(JNTheme.inkSecondary)
            .padding(.horizontal, compact ? 9 : 12)
            .padding(.vertical, compact ? 6 : 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(configuration.isPressed ? JNTheme.paperSecondary : Color.clear)
            )
            .contentShape(Rectangle())
    }
}

struct DangerButtonStyle: ButtonStyle {
    var fullWidth: Bool = false
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(JNFont.sans(compact ? 12.5 : 13.5, weight: .medium))
            .foregroundStyle(JNTheme.danger)
            .padding(.horizontal, compact ? 11 : 15)
            .padding(.vertical, compact ? 7 : 9.5)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous)
                    .fill(JNTheme.dangerSoft.opacity(configuration.isPressed ? 0.7 : 1))
            )
            .overlay(RoundedRectangle(cornerRadius: compact ? 8 : 10, style: .continuous).strokeBorder(JNTheme.danger.opacity(0.22), lineWidth: 1))
    }
}

struct IconButtonStyle: ButtonStyle {
    var active: Bool = false
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(destructive ? JNTheme.danger : (active ? JNTheme.ink : JNTheme.inkSecondary))
            .frame(width: 30, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(configuration.isPressed ? JNTheme.paperSecondary : Color.clear)
            )
            .contentShape(Rectangle())
    }
}

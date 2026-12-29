import SwiftUI
import AppKit
import JNCore

// MARK: - Brand assets

enum BrandAssets {
    static func loadImage(named name: String, ext: String = "png") -> NSImage? {
        if let dir = ProcessInfo.processInfo.environment["JN_ROUTER_BRAND_DIR"] {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).\(ext)")
            if let image = NSImage(contentsOf: url) { return image }
        }
        if let url = Bundle.main.url(forResource: name, withExtension: ext), let image = NSImage(contentsOf: url) {
            return image
        }
        return nil
    }

    static let logo: NSImage? = loadImage(named: "logo-1024")
    static let appIcon: NSImage? = loadImage(named: "appicon-1024")
}

struct BrandLogo: View {
    var size: CGFloat = 32
    var body: some View {
        Group {
            if let image = BrandAssets.logo {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(JNTheme.brassSoft)
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(JNTheme.terracotta)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

struct AppIconView: View {
    var size: CGFloat = 64
    var body: some View {
        Group {
            if let image = BrandAssets.appIcon {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                BrandLogo(size: size)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Typography & layout primitives

struct Eyebrow: View {
    let text: String
    var color: Color = JNTheme.inkTertiary

    var body: some View {
        Text(text.uppercased())
            .font(JNFont.sans(10.5, weight: .semibold))
            .tracking(1.5)
            .foregroundStyle(color)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing

    init(title: String, subtitle: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(JNFont.display(31, weight: .regular))
                    .tracking(-0.5)
                    .foregroundStyle(JNTheme.ink)
                Text(subtitle)
                    .font(JNFont.sans(13.5))
                    .foregroundStyle(JNTheme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            trailing()
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct CardTitle<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(title: String, subtitle: String? = nil, symbol: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(JNTheme.terracottaDeep)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(JNFont.sans(14.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                if let subtitle {
                    Text(subtitle).font(JNFont.sans(12)).foregroundStyle(JNTheme.inkSecondary)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension CardTitle where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, symbol: String? = nil) {
        self.init(title: title, subtitle: subtitle, symbol: symbol) { EmptyView() }
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle().fill(JNTheme.hairline).frame(height: 1)
    }
}

struct Pill: View {
    let text: String
    var color: Color = JNTheme.inkSecondary
    var background: Color = JNTheme.paperSecondary
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9.5, weight: .semibold))
            }
            Text(text).font(JNFont.sans(10.5, weight: .semibold)).tracking(0.2)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(Capsule(style: .continuous).fill(background))
        .fixedSize(horizontal: true, vertical: true)
    }
}

struct StatusDot: View {
    var color: Color = JNTheme.success
    var size: CGFloat = 8
    var glow: Bool = false

    var body: some View {
        ZStack {
            if glow { Circle().fill(color.opacity(0.18)).frame(width: size * 2.4, height: size * 2.4) }
            Circle().fill(color).frame(width: size, height: size)
        }
        .frame(width: size * 2.4, height: size * 2.4)
    }
}

struct IconTile: View {
    let symbol: String
    var color: Color = JNTheme.terracottaDeep
    var background: Color = JNTheme.terracottaSoft
    var size: CGFloat = 36

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(background)
            Image(systemName: symbol).font(.system(size: size * 0.42, weight: .medium)).foregroundStyle(color)
        }
        .frame(width: size, height: size)
    }
}

struct InitialAvatar: View {
    let name: String
    var size: CGFloat = 32

    private var initial: String {
        let trimmed = name.trimmed
        if let first = trimmed.first { return String(first).uppercased() }
        return "J"
    }

    var body: some View {
        ZStack {
            Circle().fill(
                LinearGradient(colors: [JNTheme.terracotta, JNTheme.brass], startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            Text(initial)
                .font(JNFont.display(size * 0.48, weight: .semibold))
                .foregroundStyle(Color(hex: 0xFFF9F1))
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Inputs

struct FieldLabel: View {
    let text: String
    var hint: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(text).font(JNFont.sans(12, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
            if let hint {
                Text(hint).font(JNFont.sans(11)).foregroundStyle(JNTheme.inkTertiary)
            }
        }
    }
}

struct JNTextAreaModifier: ViewModifier {
    var minHeight: CGFloat = 90
    func body(content: Content) -> some View {
        content
            .font(JNFont.sans(13))
            .foregroundStyle(JNTheme.ink)
            .scrollContentBackground(.hidden)
            .padding(10)
            .frame(minHeight: minHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
    }
}

extension View {
    func jnTextArea(minHeight: CGFloat = 90) -> some View {
        modifier(JNTextAreaModifier(minHeight: minHeight))
    }
}

struct JNTabItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var symbol: String? = nil
    var id: Value { value }
}

struct JNPillTabs<Value: Hashable>: View {
    let items: [JNTabItem<Value>]
    @Binding var selection: Value
    var fill: Color = JNTheme.paperSecondary

    var body: some View {
        HStack(spacing: 3) {
            ForEach(items) { item in
                let selected = item.value == selection
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { selection = item.value }
                } label: {
                    HStack(spacing: 5) {
                        if let symbol = item.symbol {
                            Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                        }
                        Text(item.title).font(JNFont.sans(12.5, weight: selected ? .semibold : .medium))
                    }
                    .foregroundStyle(selected ? JNTheme.ink : JNTheme.inkSecondary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? JNTheme.card : Color.clear)
                            .shadow(color: selected ? Color.black.opacity(0.06) : .clear, radius: 4, x: 0, y: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(fill))
    }
}

struct SearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(JNFont.sans(13))
                .foregroundStyle(JNTheme.ink)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(JNTheme.inkTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
    }
}

struct CopyButton: View {
    let text: String
    var label: String? = nil
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 11, weight: .medium))
                if let label { Text(copied ? "已复制" : label).font(JNFont.sans(12, weight: .medium)) }
            }
            .foregroundStyle(copied ? JNTheme.success : JNTheme.inkSecondary)
            .padding(.horizontal, label == nil ? 7 : 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(JNTheme.paperSecondary))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Empty state & toast

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let description: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            IconTile(symbol: symbol, color: JNTheme.inkSecondary, background: JNTheme.paperSecondary, size: 46)
            Text(title).font(JNFont.display(20)).foregroundStyle(JNTheme.ink)
            Text(description)
                .font(JNFont.sans(13))
                .foregroundStyle(JNTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 380)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
        .padding(.horizontal, 20)
    }
}

struct ToastView: View {
    let message: ToastMessage

    private var color: Color {
        switch message.style {
        case .success: return JNTheme.success
        case .info: return JNTheme.info
        case .error: return JNTheme.danger
        }
    }

    private var symbol: String {
        switch message.style {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
            Text(message.text).font(JNFont.sans(13, weight: .medium)).foregroundStyle(JNTheme.ink).lineLimit(3)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(JNTheme.card)
                .shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 8)
        )
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
    }
}

struct ErrorBanner: View {
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11.5)).foregroundStyle(JNTheme.danger).padding(.top, 1)
            Text(message).font(JNFont.sans(12.5)).foregroundStyle(JNTheme.danger).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.dangerSoft))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.danger.opacity(0.18), lineWidth: 1))
    }
}

struct InlineNotice: View {
    let text: String
    var symbol: String = "info.circle"
    var color: Color = JNTheme.inkSecondary
    var background: Color = JNTheme.paperSecondary

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(color).padding(.top, 1)
            Text(text).font(JNFont.sans(12.5)).foregroundStyle(JNTheme.inkSecondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(background))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
    }
}

// MARK: - Settings row helpers

struct SettingsToggleRow: View {
    let title: String
    let description: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(JNFont.sans(13.5, weight: .medium)).foregroundStyle(JNTheme.ink)
                Text(description).font(JNFont.sans(12)).foregroundStyle(JNTheme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(JNToggleStyle())
        }
    }
}

// MARK: - Toggle style

struct JNToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) { configuration.isOn.toggle() }
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? JNTheme.terracotta : JNTheme.hairlineStrong)
                Circle()
                    .fill(Color.white)
                    .frame(width: 20, height: 20)
                    .shadow(color: Color.black.opacity(0.18), radius: 1.5, x: 0, y: 1)
                    .padding(2)
            }
            .frame(width: 42, height: 24)
            .animation(.easeOut(duration: 0.16), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换开关")
        .accessibilityValue(configuration.isOn ? "开启" : "关闭")
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Shared page footer

struct AppPageFooter: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(JNTheme.hairline).frame(height: 1)
            HStack(alignment: .top, spacing: 16) {
                HStack(spacing: 7) {
                    BrandLogo(size: 16).opacity(0.75)
                    Text("JN-Router v\(JNVersion.current) · 本地优先的 AI 隐私网关")
                }
                .font(JNFont.sans(11))
                .foregroundStyle(JNTheme.inkTertiary)
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("©️ 金牛论坛®️ 版权所有。 | ©️ JNQJ.net All Right.")
                    HStack(spacing: 8) {
                        Text("联系邮箱：Jenico@vip.qq.com")
                        Text("·")
                        Link("备案号：粤ICP备20023262号", destination: URL(string: "https://beian.miit.gov.cn")!)
                            .foregroundStyle(JNTheme.inkTertiary)
                    }
                }
                .font(JNFont.sans(11))
                .foregroundStyle(JNTheme.inkTertiary)
            }
        }
        .padding(.top, 6)
    }
}


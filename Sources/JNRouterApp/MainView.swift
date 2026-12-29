import SwiftUI
import AppKit
import JNCore

struct RootView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            JNTheme.paper.ignoresSafeArea()
            if model.isRestoringSession {
                SplashView()
            } else if model.session == nil {
                LoginView()
            } else {
                MainView()
            }
            if let toast = model.toast {
                VStack {
                    Spacer()
                    ToastView(message: toast)
                        .padding(.bottom, 26)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.session != nil)
        .animation(.easeOut(duration: 0.22), value: model.toast)
        .preferredColorScheme(model.preferredColorScheme)
        .toggleStyle(JNToggleStyle())
        .frame(minWidth: 1080, minHeight: 690)
        .task { await model.bootstrap() }
        .onAppear { ScreenshotCapture.scheduleIfRequested() }
    }
}

struct SplashView: View {
    var body: some View {
        VStack(spacing: 16) {
            BrandLogo(size: 86)
            Text("JN-Router")
                .font(JNFont.display(30, weight: .regular))
                .foregroundStyle(JNTheme.ink)
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在验证登录会话…")
                    .font(JNFont.sans(12.5))
                    .foregroundStyle(JNTheme.inkSecondary)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(JNTheme.paper)
    }
}

struct MainView: View {
    @EnvironmentObject var model: AppModel
    @State private var showSignOutConfirm = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 248)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(JNTheme.paper)
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                BrandLogo(size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("JN-Router")
                        .font(JNFont.display(20, weight: .medium))
                        .tracking(-0.2)
                        .foregroundStyle(JNTheme.ink)
                    Text("LOCAL GATEWAY")
                        .font(JNFont.sans(8.5, weight: .semibold))
                        .tracking(1.5)
                        .foregroundStyle(JNTheme.inkTertiary)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.top, 44)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(["工作台", "网关配置", "系统"], id: \.self) { group in
                        let items = NavSection.allCases.filter { $0.group == group }
                        Eyebrow(text: group)
                            .padding(.horizontal, 12)
                            .padding(.top, group == "工作台" ? 24 : 20)
                            .padding(.bottom, 7)
                        ForEach(items) { item in
                            SidebarRow(item: item, selected: model.navigation == item, badge: badge(for: item)) {
                                model.navigation = item
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }

            Spacer(minLength: 6)

            gatewayCard
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            accountCard
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
        }
        .background(JNTheme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(JNTheme.hairline).frame(width: 1)
        }
        .confirmationDialog("退出登录？", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { model.signOut() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后将停止本地网关，并清除本机保存的登录会话。已保存的提供商与请求记录会保留。")
        }
    }

    private func badge(for item: NavSection) -> String? {
        switch item {
        case .providers:
            return model.config.providers.isEmpty ? nil : "\(model.config.providers.count)"
        case .tokens:
            let count = model.config.tokens.filter { $0.isActive }.count
            return count == 0 ? nil : "\(count)"
        default:
            return nil
        }
    }

    private var gatewayCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                StatusDot(color: model.gatewayRunning ? JNTheme.success : JNTheme.inkTertiary, size: 7, glow: model.gatewayRunning)
                Text(model.gatewayRunning ? "网关运行中" : "网关已停止")
                    .font(JNFont.sans(12, weight: .semibold))
                    .foregroundStyle(JNTheme.ink)
                Spacer()
                Button {
                    if model.gatewayRunning { model.stopGateway() } else { model.startGateway() }
                } label: {
                    Image(systemName: model.gatewayRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(JNTheme.paperSecondary))
                }
                .buttonStyle(.plain)
                .help(model.gatewayRunning ? "停止网关" : "启动网关")
            }
            HStack(spacing: 6) {
                Text("127.0.0.1:\(model.gatewayRunning ? model.gatewayPort : model.config.gateway.port)")
                    .font(JNFont.mono(11.5, weight: .medium))
                    .foregroundStyle(JNTheme.inkSecondary)
                Spacer()
                CopyButton(text: "http://127.0.0.1:\(model.gatewayRunning ? model.gatewayPort : model.config.gateway.port)/v1")
                    .scaleEffect(0.92)
            }
            HStack(spacing: 5) {
                Text("v\(JNVersion.current)")
                    .font(JNFont.mono(10))
                    .foregroundStyle(JNTheme.inkTertiary)
                Spacer()
                Button {
                    model.navigation = .settings
                } label: {
                    HStack(spacing: 3) {
                        Text("网关设置").font(JNFont.sans(11, weight: .medium))
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(JNTheme.inkSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .paperCard(padding: 13, radius: 13, fill: JNTheme.card)
    }

    private var accountCard: some View {
        HStack(spacing: 10) {
            InitialAvatar(name: model.session?.user.displayName ?? "J", size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.session?.user.displayName ?? "未登录")
                    .font(JNFont.sans(12.5, weight: .semibold))
                    .foregroundStyle(JNTheme.ink)
                    .lineLimit(1)
                Text(model.session?.user.email ?? (model.session?.user.provider == "jnqj" ? "金牛 ID" : ""))
                    .font(JNFont.sans(11))
                    .foregroundStyle(JNTheme.inkTertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                showSignOutConfirm = true
            } label: {
                Image(systemName: "rectangle.portrait.and.arrow.right")
            }
            .buttonStyle(IconButtonStyle())
            .help("退出登录")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(JNTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch model.navigation {
        case .overview: OverviewView()
        case .requests: RequestsView()
        case .providers: ProvidersView()
        case .routing: RoutingView()
        case .privacy: PrivacyView()
        case .tokens: TokensView()
        case .updates: UpdatesView()
        case .settings: SettingsView()
        }
    }
}

private struct SidebarRow: View {
    let item: NavSection
    let selected: Bool
    let badge: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .frame(width: 18)
                    .foregroundStyle(selected ? JNTheme.paper : JNTheme.inkSecondary)
                Text(item.title)
                    .font(JNFont.sans(13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? JNTheme.paper : JNTheme.ink)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(JNFont.mono(10, weight: .medium))
                        .foregroundStyle(selected ? JNTheme.paper.opacity(0.82) : JNTheme.inkTertiary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(selected ? Color.white.opacity(0.16) : JNTheme.paperSecondary))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? JNTheme.ink : (hovering ? JNTheme.paperSecondary.opacity(0.8) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

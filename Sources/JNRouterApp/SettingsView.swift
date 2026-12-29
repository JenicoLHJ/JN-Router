import SwiftUI
import AppKit
import JNCore

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var portInput = ""
    @State private var portLoaded = false
    @State private var showClearConfirm = false
    @State private var showSignOutConfirm = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "设置", subtitle: "控制本地网关端口、外观、启动行为、数据保留与账户会话。")

                if let error = model.gatewayError, !model.gatewayRunning {
                    ErrorBanner(message: error)
                }

                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 16) {
                        gatewayCard
                        dataCard
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(spacing: 16) {
                        appearanceCard
                        startupCard
                        accountCard
                        aboutCard
                    }
                    .frame(width: 356, alignment: .leading)
                }

                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
        .onAppear {
            if !portLoaded {
                portInput = "\(model.config.gateway.port)"
                portLoaded = true
            }
        }
        .confirmationDialog("清空全部请求记录？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部记录", role: .destructive) { model.clearLogs() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除本机 SQLite 数据库中的全部请求日志与用量统计，且无法恢复。")
        }
        .confirmationDialog("退出登录？", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) { model.signOut() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("退出后将停止本地网关，并清除本机保存的登录会话。已保存的提供商与请求记录会保留。")
        }
    }

    // MARK: Gateway

    private var gatewayCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title: "本地网关", subtitle: "默认只监听 127.0.0.1，不对局域网或公网开放", symbol: "network") {
                AnyView(
                    HStack(spacing: 6) {
                        StatusDot(color: model.gatewayRunning ? JNTheme.success : JNTheme.inkTertiary, size: 7, glow: model.gatewayRunning)
                        Text(model.gatewayRunning ? "运行中 · 端口 \(model.gatewayPort)" : "已停止")
                            .font(JNFont.sans(12, weight: .medium))
                            .foregroundStyle(model.gatewayRunning ? JNTheme.success : JNTheme.inkSecondary)
                    }
                )
            }

            VStack(alignment: .leading, spacing: 7) {
                FieldLabel(text: "监听端口", hint: "1024 - 65535，修改后立即重启网关")
                HStack(spacing: 9) {
                    HStack(spacing: 8) {
                        Image(systemName: "number").font(.system(size: 11.5, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                        TextField("8317", text: $portInput)
                            .textFieldStyle(.plain)
                            .font(JNFont.mono(13, weight: .medium))
                            .foregroundStyle(JNTheme.ink)
                            .onSubmit { applyPort() }
                            .onChange(of: portInput) { newValue in
                                let digits = newValue.filter { $0.isNumber }
                                if digits != newValue || digits.count > 5 { portInput = String(digits.prefix(5)) }
                            }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
                    .frame(width: 150)

                    Button {
                        applyPort()
                    } label: {
                        Label("应用端口", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(Int(portInput) == nil || Int(portInput) == model.config.gateway.port)
                    .opacity(Int(portInput) == nil || Int(portInput) == model.config.gateway.port ? 0.45 : 1)

                    Spacer()

                    Button {
                        if model.gatewayRunning { model.stopGateway() } else { model.startGateway() }
                    } label: {
                        Label(model.gatewayRunning ? "停止网关" : "启动网关", systemImage: model.gatewayRunning ? "pause.fill" : "play.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))

                    Button {
                        model.restartGateway()
                    } label: {
                        Label("重启", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                Text("API Base URL：\(model.apiBaseURL)")
                    .font(JNFont.mono(11))
                    .foregroundStyle(JNTheme.inkTertiary)
                    .textSelection(.enabled)
            }

            Rectangle().fill(JNTheme.hairline).frame(height: 1)

            SettingsToggleRow(
                title: "启动时自动开启网关",
                description: "登录成功后自动启动本地网关；关闭后需要手动点击启动。",
                isOn: gatewayBinding(\.autoStartGateway)
            )
            Rectangle().fill(JNTheme.hairline).frame(height: 1)
            SettingsToggleRow(
                title: "关闭窗口时驻留菜单栏",
                description: "关闭主窗口后仍可在菜单栏控制网关、查看今日用量与检查更新。",
                isOn: gatewayBinding(\.closeToMenuBar)
            )
            Rectangle().fill(JNTheme.hairline).frame(height: 1)
            HStack(spacing: 9) {
                Image(systemName: "info.circle").font(.system(size: 11.5, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                Text("当首选端口被占用时，网关会自动尝试后续端口，并在界面上提示实际监听端口。")
                    .font(JNFont.sans(11.5))
                    .foregroundStyle(JNTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Data

    private var dataCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title: "数据与记录", subtitle: "请求日志存储在本机 SQLite 数据库", symbol: "internaldrive")
            SettingsToggleRow(
                title: "记录请求与响应预览",
                description: "默认关闭。开启后会在日志中保存脱敏后的请求/响应片段，便于排查问题；仍不会保存原始敏感内容。",
                isOn: gatewayBinding(\.captureBodies)
            )
            Rectangle().fill(JNTheme.hairline).frame(height: 1)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("日志保留时长").font(JNFont.sans(13.5, weight: .medium)).foregroundStyle(JNTheme.ink)
                    Text("超过期限的日志可通过下方按钮或启动时自动清理").font(JNFont.sans(12)).foregroundStyle(JNTheme.inkSecondary)
                }
                Spacer()
                Picker("", selection: gatewayBinding(\.logRetentionDays)) {
                    ForEach([7, 14, 30, 60, 90, 180], id: \.self) { days in
                        Text("\(days) 天").tag(days)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 96)
            }
            HStack(spacing: 9) {
                Button("清理过期日志") { model.pruneOldLogs() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                Button("清空全部日志") { showClearConfirm = true }
                    .buttonStyle(DangerButtonStyle(compact: true))
                    .disabled(model.logs.isEmpty)
                    .opacity(model.logs.isEmpty ? 0.45 : 1)
                Spacer()
                Text("当前 \(model.logs.count) 条记录")
                    .font(JNFont.mono(10.5))
                    .foregroundStyle(JNTheme.inkTertiary)
            }
            Rectangle().fill(JNTheme.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(text: "数据目录", hint: "配置文件与本地数据库")
                HStack(spacing: 8) {
                    Image(systemName: "folder").font(.system(size: 11.5, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                    Text(model.paths.baseDirectory.path)
                        .font(JNFont.mono(11))
                        .foregroundStyle(JNTheme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    CopyButton(text: model.paths.baseDirectory.path)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([model.paths.baseDirectory])
                    } label: {
                        Label("在 Finder 中显示", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(JNTheme.cardMuted))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Appearance

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "外观", subtitle: "暖白纸感与墨黑文字的编辑风格", symbol: "paintpalette")
            HStack(spacing: 8) {
                AppearanceOptionCard(value: "light", title: "浅色", selected: model.config.gateway.appearance == "light") { model.setAppearance("light") }
                AppearanceOptionCard(value: "dark", title: "深色", selected: model.config.gateway.appearance == "dark") { model.setAppearance("dark") }
                AppearanceOptionCard(value: "system", title: "跟随系统", selected: model.config.gateway.appearance == "system") { model.setAppearance("system") }
            }
        }
        .paperCard(padding: 16, radius: 16)
    }

    // MARK: Startup

    private var startupCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardTitle(title: "启动", subtitle: nil, symbol: "power")
            SettingsToggleRow(
                title: "登录时启动 JN-Router",
                description: "随 macOS 用户登录自动启动。请将应用安装到 /Applications 后使用。",
                isOn: Binding(get: { model.config.gateway.launchAtLogin }, set: { model.setLaunchAtLogin($0) })
            )
        }
        .paperCard(padding: 16, radius: 16)
    }

    // MARK: Account

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "账户", subtitle: "本机登录会话与身份", symbol: "person.crop.circle")
            if let session = model.session {
                HStack(spacing: 11) {
                    InitialAvatar(name: session.user.displayName, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.user.displayName).font(JNFont.sans(13.5, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                        if let email = session.user.email, !email.isEmpty {
                            Text(email).font(JNFont.sans(11.5)).foregroundStyle(JNTheme.inkSecondary).lineLimit(1)
                        } else {
                            Text(session.user.provider == "jnqj" ? "金牛 ID 账号" : "本地账号").font(JNFont.sans(11.5)).foregroundStyle(JNTheme.inkSecondary)
                        }
                    }
                    Spacer(minLength: 4)
                    Pill(text: session.user.provider == "jnqj" ? "金牛 ID" : "邮箱", color: JNTheme.terracottaDeep, background: JNTheme.terracottaSoft)
                }
                VStack(spacing: 7) {
                    AccountInfoRow(label: "用户 ID", value: session.user.id)
                    AccountInfoRow(label: "验证状态", value: session.user.verified ? "已验证" : "未验证")
                    AccountInfoRow(label: "会话到期", value: JNFormat.full(session.expiresAt))
                    AccountInfoRow(label: "最近校验", value: JNFormat.relative(session.lastValidatedAt))
                }
                Button {
                    showSignOutConfirm = true
                } label: {
                    Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(DangerButtonStyle(fullWidth: true, compact: true))
            } else {
                Text("当前未登录").font(JNFont.sans(12.5)).foregroundStyle(JNTheme.inkSecondary)
            }
        }
        .paperCard(padding: 16, radius: 16)
    }

    // MARK: About

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "关于", subtitle: nil, symbol: "info.circle")
            HStack(spacing: 11) {
                BrandLogo(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(JNVersion.appName).font(JNFont.display(18, weight: .medium)).foregroundStyle(JNTheme.ink)
                    Text("版本 \(JNVersion.current) · Build \(JNVersion.build)")
                        .font(JNFont.mono(10.5))
                        .foregroundStyle(JNTheme.inkSecondary)
                }
                Spacer()
            }
            VStack(spacing: 6) {
                AccountInfoRow(label: "Bundle ID", value: JNVersion.bundleIdentifier)
                AccountInfoRow(label: "OTA 仓库", value: JNVersion.githubRepository)
            }
            HStack(spacing: 8) {
                Button("官网") { model.openExternal(JNVersion.website) }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                Button("GitHub") { model.openExternal("https://github.com/\(JNVersion.githubRepository)") }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                Spacer()
                Button("检查更新") { model.navigation = .updates }
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .paperCard(padding: 16, radius: 16)
    }

    // MARK: Helpers

    private func applyPort() {
        guard let port = Int(portInput.trimmed) else {
            model.showToast("请输入有效端口号", style: .error)
            return
        }
        if model.setGatewayPort(port) {
            portInput = "\(model.config.gateway.port)"
        }
    }

    private func gatewayBinding<T>(_ keyPath: WritableKeyPath<GatewaySettings, T>) -> Binding<T> {
        Binding(
            get: { model.config.gateway[keyPath: keyPath] },
            set: { newValue in
                var updated = model.config
                updated.gateway[keyPath: keyPath] = newValue
                model.config = updated
                model.persistConfig()
            }
        )
    }
}

private struct AppearanceOptionCard: View {
    let value: String
    let title: String
    let selected: Bool
    let action: () -> Void

    private var previewBackground: Color {
        switch value {
        case "light": return Color(hex: 0xFAF9F6)
        case "dark": return Color(hex: 0x1E1C19)
        default: return Color(hex: 0xE9E5DC)
        }
    }

    private var previewLine: Color {
        switch value {
        case "light": return Color(hex: 0xD8D2C6)
        case "dark": return Color(hex: 0x4A443D)
        default: return Color(hex: 0xA8A196)
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(previewBackground)
                    if value == "system" {
                        HStack(spacing: 0) {
                            Color(hex: 0xFAF9F6)
                            Color(hex: 0x1E1C19)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(previewLine).frame(width: 24, height: 4)
                        RoundedRectangle(cornerRadius: 2).fill(value == "dark" ? Color(hex: 0xE08A6B) : Color(hex: 0xD27352)).frame(width: 14, height: 4)
                        RoundedRectangle(cornerRadius: 2).fill(previewLine).frame(width: 30, height: 4)
                    }
                    .padding(.leading, 9)
                }
                .frame(height: 42)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))

                HStack(spacing: 4) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 10))
                        .foregroundStyle(selected ? JNTheme.terracotta : JNTheme.inkTertiary)
                    Text(title).font(JNFont.sans(11.5, weight: selected ? .semibold : .medium)).foregroundStyle(JNTheme.ink)
                }
            }
            .padding(7)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? JNTheme.terracottaSoft.opacity(0.55) : JNTheme.cardMuted))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(selected ? JNTheme.terracotta.opacity(0.45) : JNTheme.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AccountInfoRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label).font(JNFont.sans(11)).foregroundStyle(JNTheme.inkTertiary).frame(width: 68, alignment: .leading)
            Text(value).font(JNFont.mono(10.5)).foregroundStyle(JNTheme.inkSecondary).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}

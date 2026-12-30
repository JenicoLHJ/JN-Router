import SwiftUI
import JNCore

struct UpdatesView: View {
    @EnvironmentObject var model: AppModel

    private var isBusy: Bool {
        switch model.otaState {
        case .checking, .downloading, .verifying, .installing: return true
        default: return false
        }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "更新与发布", subtitle: "JN-Router 通过 GitHub Releases 提供 OTA 全自动升级；每次发布同时备份源码归档并推送升级清单。") {
                    Button {
                        Task { await model.checkForUpdates(userInitiated: true) }
                    } label: {
                        HStack(spacing: 6) {
                            if isBusy { ProgressView().controlSize(.small) }
                            Text(isBusy ? "正在处理…" : "检查更新")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(isBusy)
                }

                heroCard
                updateStatusCard
                hStackSettingsAndChannel
                howItWorksCard
                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
    }

    // MARK: Hero

    private var heroCard: some View {
        ZStack(alignment: .topLeading) {
            JNTheme.artPanel
            LinearGradient(colors: [Color(hex: 0x2B2119).opacity(0.85), Color.clear, Color(hex: 0x15120F).opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 16) {
                    BrandLogo(size: 52)
                        .padding(7)
                        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color(hex: 0xFAF6EE).opacity(0.08)))
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: "GitHub Releases · OTA", color: JNTheme.artAccent)
                        Text("始终保持最新版本")
                            .font(JNFont.display(29, weight: .regular))
                            .tracking(-0.4)
                            .foregroundStyle(JNTheme.artInk)
                        Text("自动检查、下载、校验并安装更新。升级包通过 SHA-256、文件大小、版本号与 Bundle ID 多重校验，随后由 helper 脚本原子替换并重启。")
                            .font(JNFont.sans(13))
                            .lineSpacing(4)
                            .foregroundStyle(JNTheme.artMuted)
                            .frame(maxWidth: 520, alignment: .leading)
                            .padding(.top, 4)
                    }
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 9) {
                        Pill(text: "v\(JNVersion.current) · Build \(JNVersion.build)", color: JNTheme.artBrass, background: Color.white.opacity(0.08))
                        HStack(spacing: 5) {
                            StatusDot(color: model.config.gateway.autoUpdate ? Color(hex: 0x7BC49B) : JNTheme.artMuted, size: 6)
                            Text(model.config.gateway.autoUpdate ? "自动更新已开启" : "自动更新已关闭")
                                .font(JNFont.sans(11.5, weight: .medium))
                                .foregroundStyle(JNTheme.artMuted)
                        }
                        Button {
                            Task { await model.checkForUpdates(userInitiated: true) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                Text(isBusy ? "正在处理…" : "立即检查")
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                        .disabled(isBusy)
                    }
                }
                HStack(spacing: 18) {
                    HeroMeta(label: "当前版本", value: "v\(JNVersion.current)")
                    HeroMeta(label: "构建号", value: JNVersion.build)
                    HeroMeta(label: "更新通道", value: JNVersion.githubRepository)
                    HeroMeta(label: "上次检查", value: model.config.lastUpdateCheck.map { JNFormat.relative($0) } ?? "尚未检查")
                }
                .padding(.top, 20)
            }
            .padding(22)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.16), radius: 22, x: 0, y: 12)
    }

    // MARK: Update status

    private var updateStatusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title: "更新状态", subtitle: "OTA 清单由 GitHub Release 的 ota.json 资产提供", symbol: "arrow.down.circle")
            Group {
                switch model.otaState {
                case .idle:
                    StatusPanel(
                        symbol: "arrow.down.circle",
                        tint: JNTheme.inkSecondary,
                        background: JNTheme.cardMuted,
                        title: "尚未检查更新",
                        message: "点击「检查更新」查询 GitHub 上的最新发布。默认以 \(model.config.gateway.updateHeartbeatSeconds) 秒心跳自动检查一次。"
                    ) {
                        Button("检查更新") { Task { await model.checkForUpdates(userInitiated: true) } }
                            .buttonStyle(PrimaryButtonStyle(compact: true))
                    }
                case .checking:
                    StatusPanel(
                        symbol: "arrow.triangle.2.circlepath",
                        tint: JNTheme.info,
                        background: JNTheme.infoSoft,
                        title: "正在检查更新",
                        message: "正在读取 GitHub Releases 最新版本与 ota.json 清单…",
                        showsSpinner: true
                    ) { EmptyView() }
                case .upToDate(let checkedAt):
                    StatusPanel(
                        symbol: "checkmark.seal.fill",
                        tint: JNTheme.success,
                        background: JNTheme.successSoft,
                        title: "当前已是最新版本",
                        message: "v\(JNVersion.current)（Build \(JNVersion.build)）已是 GitHub 上的最新正式版本。上次检查：\(JNFormat.full(checkedAt))"
                    ) {
                        Button("再次检查") { Task { await model.checkForUpdates(userInitiated: true) } }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                case .available(let manifest):
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            IconTile(symbol: "shippingbox.fill", color: JNTheme.terracottaDeep, background: JNTheme.terracottaSoft, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("发现新版本 v\(manifest.version)")
                                    .font(JNFont.display(20, weight: .medium))
                                    .foregroundStyle(JNTheme.ink)
                                Text("Build \(manifest.build) · \(manifest.publishedAt) · \(formatSize(manifest.zip.size))")
                                    .font(JNFont.sans(11.5))
                                    .foregroundStyle(JNTheme.inkSecondary)
                            }
                            Spacer()
                            Pill(text: "可更新", color: JNTheme.terracottaDeep, background: JNTheme.terracottaSoft)
                        }
                        releaseNotes(manifest.notes)
                        HStack(spacing: 10) {
                            Button {
                                Task { await model.downloadAndPrepareUpdate(manifest) }
                            } label: {
                                Label("下载并安装 v\(manifest.version)", systemImage: "arrow.down.to.line")
                            }
                            .buttonStyle(PrimaryButtonStyle(compact: true))
                            Button("查看发布页") { model.openExternal(manifest.releaseURL) }
                                .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                    }
                case .downloading(let progress, let version):
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(spacing: 9) {
                            ProgressView().controlSize(.small)
                            Text("正在下载 v\(version)")
                                .font(JNFont.sans(13.5, weight: .semibold))
                                .foregroundStyle(JNTheme.ink)
                            Spacer()
                            Text("\(Int(min(max(progress, 0), 1) * 100))%")
                                .font(JNFont.mono(12, weight: .semibold))
                                .foregroundStyle(JNTheme.terracottaDeep)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(JNTheme.paperSecondary)
                                Capsule().fill(LinearGradient(colors: [JNTheme.terracotta, JNTheme.brass], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(6, geo.size.width * CGFloat(min(max(progress, 0), 1))))
                            }
                        }
                        .frame(height: 7)
                        Text("下载完成后会自动校验 SHA-256、大小、版本与 Bundle ID。")
                            .font(JNFont.sans(11.5))
                            .foregroundStyle(JNTheme.inkSecondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(JNTheme.terracottaSoft.opacity(0.45)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(JNTheme.terracotta.opacity(0.22), lineWidth: 1))
                case .verifying(let version):
                    StatusPanel(
                        symbol: "checkmark.shield",
                        tint: JNTheme.info,
                        background: JNTheme.infoSoft,
                        title: "正在校验 v\(version)",
                        message: "正在验证安装包的 SHA-256 摘要、文件大小、版本号、Bundle ID 与应用结构…",
                        showsSpinner: true
                    ) { EmptyView() }
                case .readyToInstall(let manifest, _):
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            IconTile(symbol: "checkmark.seal.fill", color: JNTheme.success, background: JNTheme.successSoft, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("更新 v\(manifest.version) 已准备就绪")
                                    .font(JNFont.display(20, weight: .medium))
                                    .foregroundStyle(JNTheme.ink)
                                Text("已通过全部校验，安装时将等待在途请求结束，然后替换应用并自动重启。")
                                    .font(JNFont.sans(12))
                                    .foregroundStyle(JNTheme.inkSecondary)
                            }
                            Spacer()
                            Pill(text: "待安装", color: JNTheme.success, background: JNTheme.successSoft)
                        }
                        releaseNotes(manifest.notes)
                        HStack(spacing: 10) {
                            Button {
                                model.installPreparedUpdate()
                            } label: {
                                Label("立即安装并重启", systemImage: "arrow.clockwise.circle")
                            }
                            .buttonStyle(PrimaryButtonStyle(compact: true))
                            Button("查看发布页") { model.openExternal(manifest.releaseURL) }
                                .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                    }
                case .installing(let version):
                    StatusPanel(
                        symbol: "gearshape.2.fill",
                        tint: JNTheme.terracottaDeep,
                        background: JNTheme.terracottaSoft,
                        title: "正在安装 v\(version)",
                        message: "正在等待在途请求结束（最长 90 秒），随后由 helper 脚本替换应用并重新启动。请勿手动退出应用。",
                        showsSpinner: true
                    ) { EmptyView() }
                case .failed(let message):
                    VStack(alignment: .leading, spacing: 11) {
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(JNTheme.danger)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("检查或安装更新失败").font(JNFont.sans(13.5, weight: .semibold)).foregroundStyle(JNTheme.danger)
                                Text(message).font(JNFont.sans(12)).foregroundStyle(JNTheme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                        }
                        Button("重试") { Task { await model.checkForUpdates(userInitiated: true) } }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(JNTheme.dangerSoft))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(JNTheme.danger.opacity(0.2), lineWidth: 1))
                }
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    private func releaseNotes(_ notes: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("更新说明").font(JNFont.sans(11, weight: .semibold)).foregroundStyle(JNTheme.inkTertiary)
            Text(notes.trimmed.isEmpty ? "本次发布未附带更新说明。" : notes)
                .font(JNFont.sans(12.5))
                .foregroundStyle(JNTheme.inkSecondary)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.cardMuted))
    }

    // MARK: Settings + channel

    private var hStackSettingsAndChannel: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 14) {
                CardTitle(title: "自动更新设置", subtitle: "默认开启全自动 OTA，发布后无需手动下载", symbol: "gearshape")
                SettingsToggleRow(
                    title: "自动检查更新",
                    description: "启动后以 \(model.config.gateway.updateHeartbeatSeconds) 秒心跳持续查询 GitHub Releases 最新版本。",
                    isOn: gatewayBinding(\.autoUpdate)
                )
                Rectangle().fill(JNTheme.hairline).frame(height: 1)
                SettingsToggleRow(
                    title: "发现新版本后自动安装",
                    description: "自动下载、校验并在安全的时机替换应用后重启；关闭后仅提示并等待你确认安装。",
                    isOn: gatewayBinding(\.autoInstallUpdate)
                )
                Rectangle().fill(JNTheme.hairline).frame(height: 1)
                SettingsToggleRow(
                    title: "启动时检查更新",
                    description: "应用启动 8 秒后执行一次检查。",
                    isOn: gatewayBinding(\.checkUpdatesOnLaunch)
                )
                Rectangle().fill(JNTheme.hairline).frame(height: 1)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("检查频率").font(JNFont.sans(13.5, weight: .medium)).foregroundStyle(JNTheme.ink)
                        Text("定时检查 GitHub Releases 的间隔").font(JNFont.sans(12)).foregroundStyle(JNTheme.inkSecondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { model.config.gateway.updateIntervalSeconds ?? 60 },
                        set: { seconds in
                            var updated = model.config
                            updated.gateway.updateIntervalSeconds = seconds
                            model.config = updated
                            model.persistConfig()
                            model.scheduleUpdateTimer()
                        }
                    )) {
                        ForEach([60, 300, 900, 3600, 21600], id: \.self) { seconds in
                            Text(UpdatesView.heartbeatLabel(seconds)).tag(seconds)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 126)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .paperCard(padding: 18, radius: 16)

            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "发布通道", subtitle: "GitHub Releases + 源码归档", symbol: "shippingbox")
                ChannelLinkRow(symbol: "chevron.left.forwardslash.chevron.right", title: "GitHub 仓库", detail: JNVersion.githubRepository) {
                    model.openExternal("https://github.com/\(JNVersion.githubRepository)")
                }
                ChannelLinkRow(symbol: "tag", title: "最新 Release", detail: "releases/latest", detailIsMono: true) {
                    model.openExternal("https://github.com/\(JNVersion.githubRepository)/releases/latest")
                }
                ChannelLinkRow(symbol: "doc.text", title: "OTA 清单", detail: "latest/download/ota.json", detailIsMono: true) {
                    model.openExternal("https://github.com/\(JNVersion.githubRepository)/releases/latest/download/ota.json")
                }
                ChannelLinkRow(symbol: "globe", title: "官方网站", detail: "router.jnqj.net", detailIsMono: true) {
                    model.openExternal(JNVersion.website)
                }
                InlineNotice(
                    text: "每次发布都会在同一次 GitHub Release 中附带安装包、ota.json 清单与源码归档备份，推送 tag 后由 GitHub Actions 自动完成构建与发布。",
                    symbol: "archivebox",
                    color: JNTheme.inkSecondary,
                    background: JNTheme.cardMuted
                )
            }
            .frame(width: 370, alignment: .leading)
            .paperCard(padding: 18, radius: 16)
        }
    }

    // MARK: How it works

    private var howItWorksCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "OTA 工作原理", subtitle: "从发布到重启，全程自动完成", symbol: "arrow.triangle.2.circlepath")
            HStack(alignment: .top, spacing: 12) {
                OTAStep(number: "01", symbol: "magnifyingglass", title: "读取最新版本", detail: "登录后与定时任务查询 GitHub Releases 最新的 ota.json 清单，比较 SemVer 版本与构建号。")
                OTAStep(number: "02", symbol: "lock.shield", title: "下载并校验", detail: "下载 ZIP 升级包，校验大小、SHA-256 摘要、版本号、Bundle ID 与应用结构完整性。")
                OTAStep(number: "03", symbol: "arrow.clockwise", title: "安全替换并重启", detail: "等待在途请求结束，由独立 helper 脚本替换应用、移除隔离属性并自动重新打开。")
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Helpers

    static func heartbeatLabel(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds == 60 { return "60 秒" }
        if seconds < 3600 { return "每 \(seconds / 60) 分钟" }
        return "每 \(seconds / 3600) 小时"
    }

    private func gatewayBinding<T>(_ keyPath: WritableKeyPath<GatewaySettings, T>) -> Binding<T> {
        Binding(
            get: { model.config.gateway[keyPath: keyPath] },
            set: { newValue in
                var updated = model.config
                updated.gateway[keyPath: keyPath] = newValue
                model.config = updated
                model.persistConfig()
                model.scheduleUpdateTimer()
            }
        )
    }

    private func formatSize(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

private struct HeroMeta: View {
    let label: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(JNFont.sans(10, weight: .medium)).tracking(0.6).foregroundStyle(Color(hex: 0x8E8474))
            Text(value).font(JNFont.mono(12, weight: .medium)).foregroundStyle(JNTheme.artInk).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }
}

private struct StatusPanel<Actions: View>: View {
    let symbol: String
    let tint: Color
    let background: Color
    let title: String
    let message: String
    var showsSpinner: Bool = false
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if showsSpinner {
                ProgressView().controlSize(.small).frame(width: 38, height: 38)
            } else {
                IconTile(symbol: symbol, color: tint, background: background, size: 38)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(JNFont.sans(14, weight: .semibold)).foregroundStyle(JNTheme.ink)
                Text(message).font(JNFont.sans(12.5)).foregroundStyle(JNTheme.inkSecondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                actions().padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(background.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.16), lineWidth: 1))
    }
}

private struct ChannelLinkRow: View {
    let symbol: String
    let title: String
    let detail: String
    var detailIsMono: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(JNTheme.paperSecondary)
                    Image(systemName: symbol).font(.system(size: 11.5, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(JNFont.sans(12.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                    Text(detail)
                        .font(detailIsMono ? JNFont.mono(10.5) : JNFont.sans(11))
                        .foregroundStyle(JNTheme.inkTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(JNTheme.inkTertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.cardMuted))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct OTAStep: View {
    let number: String
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(number).font(JNFont.mono(10.5, weight: .semibold)).foregroundStyle(JNTheme.terracottaDeep)
                Spacer()
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
            }
            Text(title).font(JNFont.sans(13, weight: .semibold)).foregroundStyle(JNTheme.ink)
            Text(detail)
                .font(JNFont.sans(11.5))
                .foregroundStyle(JNTheme.inkSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(JNTheme.cardMuted))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
    }
}

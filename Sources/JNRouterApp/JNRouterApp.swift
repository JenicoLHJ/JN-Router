import SwiftUI
import AppKit
import JNCore

@main
struct JNRouterApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("JN-Router", id: "main") {
            RootView()
                .environmentObject(model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1260, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("网关") {
                Button(model.gatewayRunning ? "停止网关" : "启动网关") {
                    if model.gatewayRunning { model.stopGateway() } else { model.startGateway() }
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(model.session == nil)
                Button("复制 API 地址") { model.copyToClipboard(model.apiBaseURL, label: "已复制 API 地址") }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                Divider()
                Button("检查更新…") { Task { await model.checkForUpdates(userInitiated: true) } }
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environmentObject(model)
        } label: {
            Image(systemName: "arrow.triangle.branch")
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuBarView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                BrandLogo(size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("JN-Router").font(JNFont.display(16, weight: .medium)).foregroundStyle(JNTheme.ink)
                    Text("v\(JNVersion.current)").font(JNFont.mono(9.5)).foregroundStyle(JNTheme.inkTertiary)
                }
                Spacer()
                HStack(spacing: 5) {
                    StatusDot(color: model.gatewayRunning ? JNTheme.success : JNTheme.inkTertiary, size: 6, glow: model.gatewayRunning)
                    Text(model.gatewayRunning ? "运行中" : "已停止").font(JNFont.sans(11, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(JNTheme.paperSecondary))
            }

            if let user = model.session?.user {
                HStack(spacing: 8) {
                    InitialAvatar(name: user.displayName, size: 24)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(user.displayName).font(JNFont.sans(12, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                        if let email = user.email { Text(email).font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary).lineLimit(1) }
                    }
                    Spacer()
                }
            } else {
                Text("请先登录后使用本地网关").font(JNFont.sans(12)).foregroundStyle(JNTheme.inkSecondary)
            }

            HStack(spacing: 8) {
                MiniStat(label: "今日请求", value: "\(model.stats.todayRequests)")
                MiniStat(label: "今日 Token", value: JNFormat.compactNumber(model.stats.todayTokens))
            }

            HStack(spacing: 6) {
                Image(systemName: "link").font(.system(size: 10.5, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                Text(model.apiBaseURL).font(JNFont.mono(10.5)).foregroundStyle(JNTheme.inkSecondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                CopyButton(text: model.apiBaseURL)
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(JNTheme.paperSecondary))

            Divider().overlay(JNTheme.hairline)

            HStack(spacing: 8) {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    Label("打开控制台", systemImage: "macwindow")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(model.session == nil)

                Button {
                    if model.gatewayRunning { model.stopGateway() } else { model.startGateway() }
                } label: {
                    Label(model.gatewayRunning ? "停止" : "启动", systemImage: model.gatewayRunning ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(model.session == nil)
            }

            HStack {
                Button("检查更新") { Task { await model.checkForUpdates(userInitiated: true) } }
                    .buttonStyle(GhostButtonStyle())
                    .disabled(model.session == nil)
                Spacer()
                Button("退出 JN-Router") { NSApp.terminate(nil) }
                    .buttonStyle(GhostButtonStyle())
            }
        }
        .padding(16)
        .frame(width: 310)
        .background(JNTheme.paper)
        .preferredColorScheme(model.preferredColorScheme)
    }
}

private struct MiniStat: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(JNFont.sans(10, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
            Text(value).font(JNFont.display(20, weight: .medium)).foregroundStyle(JNTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
    }
}

import SwiftUI
import JNCore

private enum TokenExpiryOption: String, CaseIterable, Identifiable {
    case never, oneDay, sevenDays, thirtyDays, ninetyDays
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return "永不过期"
        case .oneDay: return "1 天"
        case .sevenDays: return "7 天"
        case .thirtyDays: return "30 天"
        case .ninetyDays: return "90 天"
        }
    }
    var interval: TimeInterval? {
        switch self {
        case .never: return nil
        case .oneDay: return 86400
        case .sevenDays: return 7 * 86400
        case .thirtyDays: return 30 * 86400
        case .ninetyDays: return 90 * 86400
        }
    }
}

private enum TokenPendingAction: Identifiable {
    case revoke(AccessTokenRecord)
    case delete(AccessTokenRecord)

    var id: String {
        switch self {
        case .revoke(let token): return "revoke-\(token.id.uuidString)"
        case .delete(let token): return "delete-\(token.id.uuidString)"
        }
    }

    var token: AccessTokenRecord {
        switch self {
        case .revoke(let token), .delete(let token): return token
        }
    }
}

struct TokensView: View {
    @EnvironmentObject var model: AppModel
    @State private var showCreate = false
    @State private var pendingAction: TokenPendingAction?

    private var activeTokens: [AccessTokenRecord] {
        model.config.tokens.filter { $0.isActive }
    }

    private var sortedTokens: [AccessTokenRecord] {
        model.config.tokens.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private var totalTokenRequests: Int {
        model.tokenStats.values.reduce(0) { $0 + $1.count }
    }

    private var usedTokenCount: Int {
        model.config.tokens.filter { (model.tokenStats[$0.prefix]?.count ?? 0) > 0 }.count
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "访问令牌", subtitle: "AI Agent 使用这里的本地令牌访问网关。上游 API 密钥只保存在钥匙串，并在转发前自动替换。") {
                    Button {
                        showCreate = true
                    } label: {
                        Label("创建令牌", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                }

                connectCard
                summaryStrip
                tokensCard
                securityNotice
                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
        .sheet(isPresented: $showCreate) {
            TokenCreateSheet()
                .environmentObject(model)
        }
        .confirmationDialog(
            dialogTitle,
            isPresented: Binding(get: { pendingAction != nil }, set: { if !$0 { pendingAction = nil } }),
            titleVisibility: .visible,
            presenting: pendingAction
        ) { action in
            switch action {
            case .revoke(let token):
                Button("撤销「\(token.name)」", role: .destructive) {
                    model.revokeToken(token)
                    pendingAction = nil
                }
            case .delete(let token):
                Button("删除「\(token.name)」记录", role: .destructive) {
                    model.deleteToken(token)
                    pendingAction = nil
                }
            }
            Button("取消", role: .cancel) { pendingAction = nil }
        } message: { action in
            switch action {
            case .revoke:
                Text("撤销后使用该令牌的客户端会立即收到 401 未授权错误，且无法恢复。你可以随时创建新令牌。")
            case .delete:
                Text("删除后仅移除本机保存的令牌记录（前缀与哈希），历史请求记录中的令牌名称仍会保留。")
            }
        }
    }

    private var dialogTitle: String {
        switch pendingAction {
        case .revoke: return "撤销访问令牌？"
        case .delete: return "删除令牌记录？"
        case .none: return ""
        }
    }

    // MARK: Connect card

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Text("连接到本地网关")
                            .font(JNFont.sans(12.5, weight: .semibold))
                            .foregroundStyle(JNTheme.ink)
                        Pill(text: "仅本机", color: JNTheme.inkSecondary, background: JNTheme.paperSecondary, symbol: "lock.fill")
                    }
                    HStack(spacing: 8) {
                        Text(model.apiBaseURL)
                            .font(JNFont.mono(18, weight: .medium))
                            .foregroundStyle(JNTheme.ink)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        CopyButton(text: model.apiBaseURL)
                    }
                    Text("支持 OpenAI Responses / Chat Completions、Anthropic Messages 与 Gemini 兼容端点。")
                        .font(JNFont.sans(12))
                        .foregroundStyle(JNTheme.inkSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    HStack(spacing: 6) {
                        StatusDot(color: model.gatewayRunning ? JNTheme.success : JNTheme.inkTertiary, size: 7, glow: model.gatewayRunning)
                        Text(model.gatewayRunning ? "网关运行中" : "网关未启动")
                            .font(JNFont.sans(12, weight: .medium))
                            .foregroundStyle(model.gatewayRunning ? JNTheme.success : JNTheme.inkSecondary)
                    }
                    if !model.gatewayRunning {
                        Button("启动网关") { model.startGateway() }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
            Rectangle().fill(JNTheme.hairline).frame(height: 1)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("cURL 示例")
                        .font(JNFont.sans(11, weight: .semibold))
                        .foregroundStyle(JNTheme.inkTertiary)
                    Spacer()
                    CopyButton(text: curlSnippet, label: "复制示例")
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(curlSnippet)
                        .font(JNFont.mono(11))
                        .foregroundStyle(JNTheme.inkSecondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(JNTheme.code))
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    private var curlSnippet: String {
        "curl \"\(model.apiBaseURL)/chat/completions\" -H \"Authorization: Bearer $JN_ROUTER_TOKEN\" -H \"Content-Type: application/json\" -d '{\"model\":\"gpt-4.1\",\"messages\":[{\"role\":\"user\",\"content\":\"Hello\"}]}'"
    }

    // MARK: Summary

    private var summaryStrip: some View {
        HStack(spacing: 12) {
            TokenStatCard(title: "可用令牌", value: "\(activeTokens.count)", caption: "共 \(model.config.tokens.count) 个", symbol: "key.horizontal.fill", accent: JNTheme.terracotta)
            TokenStatCard(title: "令牌调用", value: "\(totalTokenRequests)", caption: "累计请求次数", symbol: "arrow.up.right.circle", accent: JNTheme.success)
            TokenStatCard(title: "已使用", value: "\(usedTokenCount)", caption: "产生过调用的令牌", symbol: "chart.line.uptrend.xyaxis", accent: JNTheme.brass)
        }
    }

    // MARK: Tokens list

    private var tokensCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "令牌列表", subtitle: "调用记录会按令牌前缀归集用量统计", symbol: "key") {
                AnyView(
                    Text("仅展示前缀，完整令牌只在创建时显示一次")
                        .font(JNFont.sans(11))
                        .foregroundStyle(JNTheme.inkTertiary)
                )
            }
            if model.config.tokens.isEmpty {
                EmptyStateView(symbol: "key", title: "还没有访问令牌", description: "创建一个本地访问令牌，然后把它填入你的 AI Agent 或命令行工具。", actionTitle: "创建第一个令牌") {
                    showCreate = true
                }
            } else {
                VStack(spacing: 0) {
                    tokenHeaderRow
                    ForEach(sortedTokens) { token in
                        TokenRow(
                            token: token,
                            usage: model.tokenStats[token.prefix],
                            onRevoke: { pendingAction = .revoke(token) },
                            onDelete: { pendingAction = .delete(token) }
                        )
                        if token.id != sortedTokens.last?.id {
                            Rectangle().fill(JNTheme.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    private var tokenHeaderRow: some View {
        HStack(spacing: 12) {
            Text("名称").frame(maxWidth: .infinity, alignment: .leading)
            Text("令牌前缀").frame(width: 120, alignment: .leading)
            Text("状态").frame(width: 68, alignment: .leading)
            Text("创建时间").frame(width: 82, alignment: .leading)
            Text("最近使用").frame(width: 82, alignment: .leading)
            Text("调用").frame(width: 52, alignment: .trailing)
            Text("操作").frame(width: 64, alignment: .trailing)
        }
        .font(JNFont.sans(11, weight: .medium))
        .foregroundStyle(JNTheme.inkTertiary)
        .padding(.leading, 42)
        .padding(.bottom, 8)
    }

    private var securityNotice: some View {
        InlineNotice(
            text: "访问令牌仅以 SHA-256 哈希形式保存在本机配置中，JN-Router 无法找回已创建的明文令牌。请妥善保管；如果泄露，请立即撤销并重新创建。",
            symbol: "lock.shield",
            color: JNTheme.inkSecondary,
            background: JNTheme.cardMuted
        )
    }
}

private struct TokenStatCard: View {
    let title: String
    let value: String
    let caption: String
    let symbol: String
    let accent: Color

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, color: accent, background: accent.opacity(0.12), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(JNFont.sans(11, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                Text(value).font(JNFont.display(23, weight: .medium)).foregroundStyle(JNTheme.ink)
            }
            Spacer(minLength: 4)
            Text(caption).font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary).multilineTextAlignment(.trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 14, radius: 14)
    }
}

private struct TokenRow: View {
    let token: AccessTokenRecord
    let usage: TokenUsageStat?
    let onRevoke: () -> Void
    let onDelete: () -> Void

    private var statusText: String {
        if token.revokedAt != nil { return "已撤销" }
        if let expiresAt = token.expiresAt, expiresAt < Date() { return "已过期" }
        return "活跃"
    }

    private var statusColor: Color {
        if token.revokedAt != nil { return JNTheme.danger }
        if let expiresAt = token.expiresAt, expiresAt < Date() { return JNTheme.warning }
        return JNTheme.success
    }

    private var statusBackground: Color {
        if token.revokedAt != nil { return JNTheme.dangerSoft }
        if let expiresAt = token.expiresAt, expiresAt < Date() { return JNTheme.warningSoft }
        return JNTheme.successSoft
    }

    private var lastUsed: Date? {
        usage?.lastUsedAt ?? token.lastUsedAt
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(token.isActive ? JNTheme.terracottaSoft : JNTheme.paperSecondary)
                Image(systemName: token.isActive ? "key.fill" : "key.slash")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(token.isActive ? JNTheme.terracottaDeep : JNTheme.inkTertiary)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(token.name).font(JNFont.sans(13, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                if let expiresAt = token.expiresAt {
                    Text((token.isActive ? "到期：" : "已于 ") + JNFormat.absolute(expiresAt) + (token.isActive ? "" : " 到期"))
                        .font(JNFont.sans(10.5))
                        .foregroundStyle(JNTheme.inkTertiary)
                        .lineLimit(1)
                } else {
                    Text("无到期时间").font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(token.displayPrefix)
                .font(JNFont.mono(11))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 120, alignment: .leading)
                .lineLimit(1)

            Pill(text: statusText, color: statusColor, background: statusBackground)
                .frame(width: 68, alignment: .leading)

            Text(JNFormat.absolute(token.createdAt))
                .font(JNFont.mono(10.5))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 82, alignment: .leading)
                .lineLimit(1)

            Text(lastUsed.map { JNFormat.relative($0) } ?? "从未")
                .font(JNFont.sans(11))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 82, alignment: .leading)
                .lineLimit(1)

            Text("\(usage?.count ?? 0)")
                .font(JNFont.mono(11, weight: .medium))
                .foregroundStyle(JNTheme.ink)
                .frame(width: 52, alignment: .trailing)

            HStack(spacing: 2) {
                if token.isActive {
                    Button(action: onRevoke) {
                        Image(systemName: "nosign")
                    }
                    .buttonStyle(IconButtonStyle(destructive: true))
                    .help("撤销令牌")
                }
                Button(action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(IconButtonStyle(destructive: true))
                .help("删除记录")
            }
            .frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 10)
    }
}

// MARK: - Create sheet

private struct TokenCreateSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var expiry: TokenExpiryOption = .never
    @State private var generated: GeneratedAccessToken?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                IconTile(symbol: generated == nil ? "key.horizontal" : "checkmark.seal", color: JNTheme.terracottaDeep, background: JNTheme.terracottaSoft, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(generated == nil ? "创建访问令牌" : "令牌已创建")
                        .font(JNFont.display(22, weight: .medium))
                        .foregroundStyle(JNTheme.ink)
                    Text(generated == nil ? "令牌用于本机 AI Agent 访问 JN-Router 网关" : "请立即复制并妥善保存，关闭后将无法再次查看")
                        .font(JNFont.sans(12))
                        .foregroundStyle(JNTheme.inkSecondary)
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 16)

            Rectangle().fill(JNTheme.hairline).frame(height: 1)

            if let generated {
                successContent(generated)
            } else {
                formContent
            }
        }
        .frame(width: 540, height: generated == nil ? 410 : 470)
        .background(JNTheme.paper)
    }

    private var formContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(text: "令牌名称", hint: "用于区分不同 Agent 或设备")
                TextField("例如：Claude Code · MacBook Pro", text: $name)
                    .jnInput()
                    .onSubmit { create() }
            }
            VStack(alignment: .leading, spacing: 7) {
                FieldLabel(text: "有效期")
                JNPillTabs(items: TokenExpiryOption.allCases.map { JNTabItem(value: $0, title: $0.title) }, selection: $expiry)
            }
            InlineNotice(
                text: "网关会校验令牌哈希；请求转发到上游时会替换为对应提供商的 API Key，且不会注入 JN-Router 身份信息。",
                symbol: "lock.shield",
                color: JNTheme.inkSecondary,
                background: JNTheme.cardMuted
            )
            if let errorMessage {
                ErrorBanner(message: errorMessage)
            }
            Spacer(minLength: 0)
            HStack {
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                Spacer()
                Button {
                    create()
                } label: {
                    Label("创建令牌", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(name.trimmed.isEmpty)
                .opacity(name.trimmed.isEmpty ? 0.45 : 1)
            }
        }
        .padding(24)
    }

    private func successContent(_ generated: GeneratedAccessToken) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 15) {
                InlineNotice(
                    text: "这是唯一一次完整显示令牌。JN-Router 只保存哈希，关闭此窗口后无法找回明文。",
                    symbol: "exclamationmark.triangle",
                    color: JNTheme.warning,
                    background: JNTheme.warningSoft
                )
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        FieldLabel(text: "访问令牌", hint: generated.record.name)
                        Spacer()
                        CopyButton(text: generated.secret, label: "复制令牌")
                    }
                    Text(generated.secret)
                        .font(JNFont.mono(12.5, weight: .medium))
                        .foregroundStyle(JNTheme.ink)
                        .textSelection(.enabled)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.code))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 8) {
                    FieldLabel(text: "接入信息")
                    VStack(alignment: .leading, spacing: 7) {
                        InfoLine(label: "Base URL", value: model.apiBaseURL)
                        InfoLine(label: "令牌前缀", value: generated.record.prefix)
                        InfoLine(label: "有效期", value: generated.record.expiresAt.map { "至 " + JNFormat.full($0) } ?? "永不过期")
                        InfoLine(label: "鉴权方式", value: "Authorization: Bearer / x-api-key / x-goog-api-key")
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.cardMuted))
                }
                Spacer(minLength: 4)
                Button {
                    dismiss()
                } label: {
                    Label("我已保存令牌，完成", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            }
            .padding(24)
        }
    }

    private func create() {
        errorMessage = nil
        let trimmed = name.trimmed
        guard !trimmed.isEmpty else {
            errorMessage = "请输入令牌名称。"
            return
        }
        let expiresAt = expiry.interval.map { Date().addingTimeInterval($0) }
        if let token = model.createToken(name: trimmed, expiresAt: expiresAt) {
            generated = token
        } else {
            errorMessage = "创建令牌失败，请稍后重试。"
        }
    }
}

private struct InfoLine: View {
    let label: String
    let value: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).font(JNFont.sans(11)).foregroundStyle(JNTheme.inkTertiary).frame(width: 76, alignment: .leading)
            Text(value).font(JNFont.mono(11)).foregroundStyle(JNTheme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

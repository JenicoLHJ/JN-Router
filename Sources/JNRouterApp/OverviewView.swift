import SwiftUI
import JNCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel

    private var displayName: String {
        let raw = model.session?.user.displayName ?? "朋友"
        if let at = raw.firstIndex(of: "@") { return String(raw[..<at]) }
        return raw
    }

    private var activeTokens: Int {
        model.config.tokens.filter { $0.isActive }.count
    }

    private var needsSetup: Bool {
        model.config.providers.isEmpty || activeTokens == 0 || !model.gatewayRunning
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let error = model.gatewayError, !model.gatewayRunning {
                    ErrorBanner(message: error)
                }
                gatewayHero
                if needsSetup { setupCard }
                statsGrid
                HStack(alignment: .top, spacing: 16) {
                    chartCard
                    providerCard.frame(width: 318)
                }
                recentCard
                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow(text: JNFormat.dateHeader())
                Text("\(JNFormat.greeting())，\(displayName)")
                    .font(JNFont.display(31, weight: .regular))
                    .tracking(-0.5)
                    .foregroundStyle(JNTheme.ink)
                Text("今天，JN-Router 已在本机为你处理 \(model.stats.todayRequests) 次推理请求。")
                    .font(JNFont.sans(13.5))
                    .foregroundStyle(JNTheme.inkSecondary)
            }
            Spacer(minLength: 12)
            HStack(spacing: 9) {
                HStack(spacing: 6) {
                    StatusDot(color: model.gatewayRunning ? JNTheme.success : JNTheme.inkTertiary, size: 7, glow: model.gatewayRunning)
                    Text(model.gatewayRunning ? "网关在线" : "网关离线")
                        .font(JNFont.sans(12, weight: .medium))
                        .foregroundStyle(model.gatewayRunning ? JNTheme.success : JNTheme.inkSecondary)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Capsule().fill(model.gatewayRunning ? JNTheme.successSoft : JNTheme.paperSecondary))
                Button {
                    model.copyToClipboard(model.apiBaseURL, label: "已复制 API 地址")
                } label: {
                    Label("复制 API 地址", systemImage: "doc.on.doc")
                }
                .buttonStyle(SecondaryButtonStyle())
                if !model.gatewayRunning {
                    Button {
                        model.startGateway()
                    } label: {
                        Label("启动网关", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
            }
        }
    }

    private var gatewayHero: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(model.gatewayRunning ? "本地网关正在运行" : "本地网关已停止")
                            .font(JNFont.sans(12.5, weight: .semibold))
                            .foregroundStyle(JNTheme.ink)
                        Pill(text: "仅本机", color: JNTheme.inkSecondary, background: JNTheme.paperSecondary, symbol: "lock.fill")
                    }
                    HStack(spacing: 8) {
                        Text(model.apiBaseURL)
                            .font(JNFont.mono(21, weight: .medium))
                            .foregroundStyle(JNTheme.ink)
                            .textSelection(.enabled)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        CopyButton(text: model.apiBaseURL)
                    }
                    Text("将 Agent 的 Base URL 指向此地址，并填入你在「访问令牌」中创建的令牌。")
                        .font(JNFont.sans(12.5))
                        .foregroundStyle(JNTheme.inkSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "key.horizontal").font(.system(size: 11, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                        Text("\(activeTokens) 个可用令牌").font(JNFont.sans(12, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "server.rack").font(.system(size: 11, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                        Text("\(model.config.providers.filter { $0.enabled }.count) 个已启用提供商").font(JNFont.sans(12, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)

            Rectangle().fill(JNTheme.hairline).frame(height: 1)

            HStack(spacing: 12) {
                FlowNode(symbol: "laptopcomputer", title: "AI Agent", detail: "Codex · Claude Code · Cursor", highlighted: false)
                FlowConnector(label: "请求")
                FlowNode(symbol: "lock.shield", title: "JN-Router", detail: "隐私检测 · 模型路由", highlighted: true)
                FlowConnector(label: "转发")
                FlowNode(symbol: "cloud", title: "上游模型", detail: "OpenAI · Anthropic · Gemini", highlighted: false)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text("端口 \(model.gatewayRunning ? model.gatewayPort : model.config.gateway.port)")
                        .font(JNFont.mono(11, weight: .medium))
                        .foregroundStyle(JNTheme.inkSecondary)
                    Text(model.gatewayRunning ? "监听 127.0.0.1" : "等待启动")
                        .font(JNFont.sans(11))
                        .foregroundStyle(JNTheme.inkTertiary)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 15)
        }
        .paperCard(padding: 0, radius: 18, fill: JNTheme.card)
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "三步完成接入", subtitle: "配置一个上游提供商和访问令牌，然后把 Agent 指向本地网关。", symbol: "sparkles")
            HStack(spacing: 12) {
                SetupStep(number: "01", title: "添加 API 提供商", detail: model.config.providers.isEmpty ? "尚未配置" : "已配置 \(model.config.providers.count) 个", done: !model.config.providers.isEmpty, actionTitle: model.config.providers.isEmpty ? "配置" : "管理") {
                    model.navigation = .providers
                }
                SetupStep(number: "02", title: "创建访问令牌", detail: activeTokens == 0 ? "尚未创建" : "\(activeTokens) 个可用", done: activeTokens > 0, actionTitle: activeTokens == 0 ? "创建" : "管理") {
                    model.navigation = .tokens
                }
                SetupStep(number: "03", title: "连接 AI Agent", detail: model.gatewayRunning ? "网关已就绪" : "启动网关后可用", done: model.gatewayRunning && activeTokens > 0 && !model.config.providers.isEmpty, actionTitle: "复制地址") {
                    model.copyToClipboard(model.apiBaseURL, label: "已复制 API 地址")
                }
            }
        }
        .paperCard(padding: 18, radius: 16, fill: JNTheme.cardMuted)
    }

    private var statsGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
            StatCard(title: "今日请求", symbol: "arrow.up.right", value: "\(model.stats.todayRequests)", caption: "累计 \(model.stats.totalRequests) 次调用", accent: JNTheme.terracotta)
            StatCard(
                title: "请求成功率", symbol: "checkmark.circle", value: model.stats.totalRequests == 0 ? "—" : String(format: "%.1f%%", model.stats.successRate * 100),
                caption: "平均延迟 \(JNFormat.latency(model.stats.avgLatencyMs))", accent: JNTheme.success,
                progress: model.stats.totalRequests == 0 ? 0 : model.stats.successRate
            )
            StatCard(title: "今日 Token", symbol: "text.word.spacing", value: JNFormat.compactNumber(model.stats.todayTokens), caption: "累计 \(JNFormat.compactNumber(model.stats.totalTokens))", accent: JNTheme.brass)
            StatCard(title: "估算费用", symbol: "dollarsign.circle", value: JNFormat.currency(model.stats.todayCost), caption: "累计 \(JNFormat.currency(model.stats.totalCost)) · 按配置单价估算", accent: JNTheme.info)
        }
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardTitle(title: "过去 7 天请求量", subtitle: "按本地自然日统计", symbol: "chart.bar") {
                AnyView(
                    Text("共 \(model.stats.daily.reduce(0) { $0 + $1.requests }) 次")
                        .font(JNFont.mono(11, weight: .medium))
                        .foregroundStyle(JNTheme.inkSecondary)
                )
            }
            WeeklyBarChart(daily: model.stats.daily)
                .frame(height: 174)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 20, radius: 16)
    }

    private var providerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title: "提供商表现", subtitle: "最近 30 天", symbol: "server.rack") {
                AnyView(
                    Button("管理") { model.navigation = .providers }
                        .buttonStyle(GhostButtonStyle())
                )
            }
            if model.providerUsage.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("尚无调用数据").font(JNFont.sans(13, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                    Text("发起第一次请求后，这里会显示各提供商的成功率与延迟。")
                        .font(JNFont.sans(12)).foregroundStyle(JNTheme.inkTertiary).lineSpacing(3)
                }
                .padding(.vertical, 12)
                Spacer(minLength: 0)
            } else {
                VStack(spacing: 13) {
                    ForEach(Array(model.providerUsage.prefix(4))) { usage in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(JNTheme.terracottaSoft)
                                    Text(String(usage.providerName.prefix(1)).uppercased())
                                        .font(JNFont.display(12, weight: .semibold))
                                        .foregroundStyle(JNTheme.terracottaDeep)
                                }
                                .frame(width: 25, height: 25)
                                Text(usage.providerName).font(JNFont.sans(12.5, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(usage.requests) 次").font(JNFont.mono(10.5)).foregroundStyle(JNTheme.inkTertiary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(JNTheme.paperSecondary)
                                    Capsule().fill(usage.successRate >= 0.95 ? JNTheme.success : JNTheme.warning)
                                        .frame(width: max(6, geo.size.width * CGFloat(usage.successRate)))
                                }
                            }
                            .frame(height: 4)
                            HStack {
                                Text(String(format: "成功率 %.0f%%", usage.successRate * 100)).font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary)
                                Spacer()
                                Text(JNFormat.latency(usage.avgLatencyMs)).font(JNFont.mono(10.5)).foregroundStyle(JNTheme.inkTertiary)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 268, alignment: .topLeading)
        .paperCard(padding: 20, radius: 16)
    }

    private var recentCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "最近请求", subtitle: "实时记录每一次本机网关调用", symbol: "clock.arrow.circlepath") {
                AnyView(
                    Button("全部记录") { model.navigation = .requests }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                )
            }
            if model.logs.isEmpty {
                EmptyStateView(symbol: "waveform.path.ecg", title: "还没有请求", description: "启动网关、创建访问令牌并连接 Agent 后，调用会实时出现在这里。")
            } else {
                VStack(spacing: 0) {
                    recentHeaderRow
                    ForEach(Array(model.logs.prefix(6))) { log in
                        Button {
                            model.navigation = .requests
                        } label: {
                            RecentRequestRow(log: log)
                        }
                        .buttonStyle(.plain)
                        if log.id != model.logs.prefix(6).last?.id {
                            Rectangle().fill(JNTheme.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
        .paperCard(padding: 20, radius: 16)
    }

    private var recentHeaderRow: some View {
        HStack(spacing: 12) {
            Text("状态").frame(width: 22, alignment: .leading)
            Text("时间").frame(width: 74, alignment: .leading)
            Text("模型").frame(maxWidth: .infinity, alignment: .leading)
            Text("提供商").frame(width: 116, alignment: .leading)
            Text("延迟").frame(width: 66, alignment: .trailing)
            Text("Token").frame(width: 64, alignment: .trailing)
            Text("隐私").frame(width: 66, alignment: .trailing)
        }
        .font(JNFont.sans(11, weight: .medium))
        .foregroundStyle(JNTheme.inkTertiary)
        .padding(.bottom, 8)
    }

}

private struct FlowNode: View {
    let symbol: String
    let title: String
    let detail: String
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(highlighted ? JNTheme.terracottaSoft : JNTheme.paperSecondary)
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(highlighted ? JNTheme.terracottaDeep : JNTheme.inkSecondary)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(JNFont.sans(12.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                Text(detail).font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary).lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(highlighted ? JNTheme.terracottaSoft.opacity(0.55) : JNTheme.paperSecondary.opacity(0.7))
        )
    }
}

private struct FlowConnector: View {
    let label: String
    var body: some View {
        HStack(spacing: 4) {
            Rectangle().fill(JNTheme.hairlineStrong).frame(width: 16, height: 1)
            Text(label).font(JNFont.sans(10, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
            Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(JNTheme.inkTertiary)
        }
    }
}

private struct SetupStep: View {
    let number: String
    let title: String
    let detail: String
    let done: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(number).font(JNFont.mono(10.5, weight: .semibold)).foregroundStyle(JNTheme.terracottaDeep)
                Spacer()
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(done ? JNTheme.success : JNTheme.hairlineStrong)
            }
            Text(title).font(JNFont.sans(13, weight: .semibold)).foregroundStyle(JNTheme.ink)
            Text(detail).font(JNFont.sans(11.5)).foregroundStyle(JNTheme.inkSecondary)
            Button(actionTitle, action: action)
                .buttonStyle(GhostButtonStyle())
                .padding(.leading, -9)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(JNTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(done ? JNTheme.success.opacity(0.22) : JNTheme.hairline, lineWidth: 1))
    }
}

private struct StatCard: View {
    let title: String
    let symbol: String
    let value: String
    let caption: String
    let accent: Color
    var progress: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(JNFont.sans(12, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                Spacer()
                Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
            }
            Text(value)
                .font(JNFont.display(31, weight: .medium))
                .tracking(-0.5)
                .foregroundStyle(JNTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            if let progress {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(JNTheme.paperSecondary)
                        Capsule().fill(accent).frame(width: max(4, geo.size.width * CGFloat(min(max(progress, 0), 1))))
                    }
                }
                .frame(height: 4)
            }
            Text(caption)
                .font(JNFont.sans(11))
                .foregroundStyle(JNTheme.inkTertiary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 16, radius: 15)
    }
}

private struct WeeklyBarChart: View {
    let daily: [DailyStat]

    private var maxValue: Int { max(daily.map(\.requests).max() ?? 0, 1) }

    private func label(for day: String) -> String {
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: day) else { return String(day.suffix(5)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d"
        return formatter.string(from: date)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 14) {
            ForEach(Array(daily.enumerated()), id: \.element.id) { index, stat in
                VStack(spacing: 7) {
                    Text(stat.requests == 0 ? "—" : "\(stat.requests)")
                        .font(JNFont.mono(10.5, weight: .medium))
                        .foregroundStyle(index == daily.count - 1 ? JNTheme.ink : JNTheme.inkTertiary)
                    GeometryReader { geo in
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(JNTheme.paperSecondary)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(
                                    index == daily.count - 1
                                    ? LinearGradient(colors: [JNTheme.terracotta, JNTheme.terracotta.opacity(0.72)], startPoint: .top, endPoint: .bottom)
                                    : LinearGradient(colors: [JNTheme.brass.opacity(0.62), JNTheme.brass.opacity(0.34)], startPoint: .top, endPoint: .bottom)
                                )
                                .frame(height: stat.requests == 0 ? 3 : max(6, geo.size.height * CGFloat(stat.requests) / CGFloat(maxValue)))
                        }
                    }
                    .frame(height: 118)
                    Text(label(for: stat.day))
                        .font(JNFont.sans(10.5, weight: index == daily.count - 1 ? .semibold : .regular))
                        .foregroundStyle(index == daily.count - 1 ? JNTheme.ink : JNTheme.inkTertiary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 4)
    }
}

private struct RecentRequestRow: View {
    let log: RequestLogRecord

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(color: log.success ? JNTheme.success : JNTheme.danger, size: 7)
                .frame(width: 22, alignment: .leading)
            Text(JNFormat.relative(log.timestamp))
                .font(JNFont.sans(11.5))
                .foregroundStyle(JNTheme.inkTertiary)
                .frame(width: 74, alignment: .leading)
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 1) {
                Text(log.requestedModel.isEmpty ? "未知模型" : log.requestedModel)
                    .font(JNFont.sans(12.5, weight: .medium))
                    .foregroundStyle(JNTheme.ink)
                    .lineLimit(1)
                if log.routedModel != log.requestedModel && !log.routedModel.isEmpty {
                    Text("→ \(log.routedModel)").font(JNFont.mono(10)).foregroundStyle(JNTheme.inkTertiary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(log.providerName ?? "—")
                .font(JNFont.sans(12))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 116, alignment: .leading)
                .lineLimit(1)
            Text(JNFormat.latency(log.latencyMs))
                .font(JNFont.mono(11))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 66, alignment: .trailing)
            Text(log.totalTokens == 0 ? "—" : JNFormat.compactNumber(log.totalTokens))
                .font(JNFont.mono(11))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 64, alignment: .trailing)
            HStack(spacing: 4) {
                Image(systemName: privacySymbol(log.privacyAction))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(privacyColor(log.privacyAction))
                Text(log.privacyAction == .none ? "—" : privacyActionLabel(log.privacyAction))
                    .font(JNFont.sans(10.5, weight: .medium))
                    .foregroundStyle(privacyColor(log.privacyAction))
            }
            .frame(width: 66, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func privacySymbol(_ action: PrivacyLogAction) -> String {
        switch action {
        case .none: return "minus"
        case .alert: return "bell.badge"
        case .blocked: return "hand.raised.fill"
        case .redacted: return "eye.slash.fill"
        }
    }

    private func privacyActionLabel(_ action: PrivacyLogAction) -> String {
        switch action {
        case .none: return "—"
        case .alert: return "提醒"
        case .blocked: return "拦截"
        case .redacted: return "脱敏"
        }
    }

    private func privacyColor(_ action: PrivacyLogAction) -> Color {
        switch action {
        case .none: return JNTheme.inkTertiary
        case .alert: return JNTheme.warning
        case .blocked: return JNTheme.danger
        case .redacted: return JNTheme.success
        }
    }
}

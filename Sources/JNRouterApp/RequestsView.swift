import SwiftUI
import AppKit
import JNCore

private enum LogFilter: String, CaseIterable, Identifiable {
    case all, success, failed, privacy
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "全部"
        case .success: return "成功"
        case .failed: return "失败"
        case .privacy: return "隐私命中"
        }
    }
    var symbol: String {
        switch self {
        case .all: return "tray.full"
        case .success: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .privacy: return "lock.shield"
        }
    }
}

struct RequestsView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var filter: LogFilter = .all
    @State private var selectedLog: RequestLogRecord?
    @State private var showClearConfirm = false

    private var filteredLogs: [RequestLogRecord] {
        let query = search.trimmed.lowercased()
        return model.logs.filter { log in
            switch filter {
            case .all: break
            case .success: if !log.success { return false }
            case .failed: if log.success { return false }
            case .privacy: if log.privacyAction == .none { return false }
            }
            guard !query.isEmpty else { return true }
            let haystack = [
                log.requestedModel, log.routedModel, log.providerName ?? "", log.tokenName ?? "",
                log.requestID, log.endpoint, log.errorMessage ?? "", log.sessionKey ?? ""
            ].joined(separator: " ").lowercased()
            return haystack.contains(query)
        }
    }

    private var filteredSuccessRate: Double {
        guard !filteredLogs.isEmpty else { return 0 }
        return Double(filteredLogs.filter { $0.success }.count) / Double(filteredLogs.count)
    }

    private var filteredAvgLatency: Int {
        guard !filteredLogs.isEmpty else { return 0 }
        return filteredLogs.reduce(0) { $0 + $1.latencyMs } / filteredLogs.count
    }

    private var filteredTokens: Int {
        filteredLogs.reduce(0) { $0 + $1.totalTokens }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "请求记录", subtitle: "每一次本机网关调用都会记录在此，包含路由结果、尝试过程与隐私处理情况。") {
                    HStack(spacing: 8) {
                        Button {
                            model.refreshData()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        Button {
                            showClearConfirm = true
                        } label: {
                            Label("清空", systemImage: "trash")
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        .disabled(model.logs.isEmpty)
                        .opacity(model.logs.isEmpty ? 0.45 : 1)
                    }
                }

                summaryStrip
                filterBar

                VStack(alignment: .leading, spacing: 0) {
                    if filteredLogs.isEmpty {
                        if model.logs.isEmpty {
                            EmptyStateView(symbol: "waveform.path.ecg", title: "还没有请求记录", description: "启动本地网关、创建访问令牌并连接 Agent 后，每一次调用都会实时出现在这里。")
                        } else {
                            EmptyStateView(symbol: "line.3.horizontal.decrease.circle", title: "没有符合条件的记录", description: "尝试调整搜索关键词或筛选条件。")
                        }
                    } else {
                        tableHeader
                        ForEach(filteredLogs) { log in
                            Button {
                                selectedLog = log
                            } label: {
                                RequestFullRow(log: log)
                            }
                            .buttonStyle(.plain)
                            Rectangle().fill(JNTheme.hairline).frame(height: 1)
                        }
                    }
                }
                .paperCard(padding: 18, radius: 16)

                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
        .sheet(item: $selectedLog) { log in
            RequestDetailSheet(log: log)
        }
        .confirmationDialog("清空全部请求记录？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部记录", role: .destructive) { model.clearLogs() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将删除本机 SQLite 数据库中的全部请求日志与用量统计，且无法恢复。提供商与访问令牌配置不受影响。")
        }
    }

    private var summaryStrip: some View {
        HStack(spacing: 12) {
            RequestSummaryCard(title: "当前显示", value: "\(filteredLogs.count)", caption: "共 \(model.logs.count) 条记录", symbol: "list.number", accent: JNTheme.terracotta)
            RequestSummaryCard(title: "成功率", value: filteredLogs.isEmpty ? "—" : String(format: "%.1f%%", filteredSuccessRate * 100), caption: "成功 \(filteredLogs.filter { $0.success }.count) 次", symbol: "checkmark.circle", accent: JNTheme.success)
            RequestSummaryCard(title: "平均延迟", value: filteredLogs.isEmpty ? "—" : JNFormat.latency(filteredAvgLatency), caption: "端到端耗时", symbol: "timer", accent: JNTheme.info)
            RequestSummaryCard(title: "Token 总量", value: filteredLogs.isEmpty ? "—" : JNFormat.compactNumber(filteredTokens), caption: "输入 + 输出", symbol: "text.word.spacing", accent: JNTheme.brass)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 12) {
            SearchField(placeholder: "搜索模型、提供商、令牌或请求 ID", text: $search)
                .frame(maxWidth: 360)
            JNPillTabs(items: LogFilter.allCases.map { JNTabItem(value: $0, title: $0.title, symbol: $0.symbol) }, selection: $filter)
            Spacer(minLength: 0)
            if !search.isEmpty || filter != .all {
                Button("重置筛选") {
                    search = ""
                    filter = .all
                }
                .buttonStyle(GhostButtonStyle())
            }
        }
    }

    private var tableHeader: some View {
        HStack(spacing: 12) {
            Text("状态").frame(width: 46, alignment: .leading)
            Text("时间").frame(width: 82, alignment: .leading)
            Text("模型").frame(maxWidth: .infinity, alignment: .leading)
            Text("提供商").frame(width: 118, alignment: .leading)
            Text("协议").frame(width: 80, alignment: .leading)
            Text("延迟").frame(width: 62, alignment: .trailing)
            Text("Token").frame(width: 60, alignment: .trailing)
            Text("隐私").frame(width: 60, alignment: .trailing)
            Color.clear.frame(width: 12)
        }
        .font(JNFont.sans(11, weight: .medium))
        .foregroundStyle(JNTheme.inkTertiary)
        .padding(.bottom, 9)
    }
}

private struct RequestSummaryCard: View {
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
                Text(value).font(JNFont.display(22, weight: .medium)).foregroundStyle(JNTheme.ink).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(caption).font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary).multilineTextAlignment(.trailing).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 14, radius: 14)
    }
}

private struct RequestFullRow: View {
    let log: RequestLogRecord

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                StatusDot(color: log.success ? JNTheme.success : JNTheme.danger, size: 7)
                Text("\(log.statusCode)")
                    .font(JNFont.mono(10.5, weight: .medium))
                    .foregroundStyle(log.success ? JNTheme.success : JNTheme.danger)
            }
            .frame(width: 46, alignment: .leading)

            VStack(alignment: .leading, spacing: 1) {
                Text(JNFormat.relative(log.timestamp))
                    .font(JNFont.sans(11.5))
                    .foregroundStyle(JNTheme.inkSecondary)
                Text(JNFormat.absolute(log.timestamp))
                    .font(JNFont.mono(9.5))
                    .foregroundStyle(JNTheme.inkTertiary)
            }
            .frame(width: 82, alignment: .leading)
            .lineLimit(1)

            VStack(alignment: .leading, spacing: 2) {
                Text(log.requestedModel.isEmpty ? "未知模型" : log.requestedModel)
                    .font(JNFont.sans(12.5, weight: .medium))
                    .foregroundStyle(JNTheme.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    if log.routedModel != log.requestedModel && !log.routedModel.isEmpty {
                        Text("→ \(log.routedModel)")
                            .font(JNFont.mono(10))
                            .foregroundStyle(JNTheme.inkTertiary)
                    }
                    if let tokenName = log.tokenName, !tokenName.isEmpty {
                        Text("· \(tokenName)")
                            .font(JNFont.sans(10.5))
                            .foregroundStyle(JNTheme.inkTertiary)
                    }
                    if log.streamed {
                        Text("· 流式")
                            .font(JNFont.sans(10.5))
                            .foregroundStyle(JNTheme.inkTertiary)
                    }
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(log.providerName ?? "—")
                .font(JNFont.sans(12))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 118, alignment: .leading)
                .lineLimit(1)

            Text(log.clientProtocol.shortName)
                .font(JNFont.mono(10))
                .foregroundStyle(JNTheme.inkSecondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(JNTheme.paperSecondary))
                .fixedSize(horizontal: true, vertical: false)
                .frame(width: 80, alignment: .leading)

            Text(JNFormat.latency(log.latencyMs))
                .font(JNFont.mono(11))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 62, alignment: .trailing)

            Text(log.totalTokens == 0 ? "—" : JNFormat.compactNumber(log.totalTokens))
                .font(JNFont.mono(11))
                .foregroundStyle(JNTheme.inkSecondary)
                .frame(width: 60, alignment: .trailing)

            HStack(spacing: 4) {
                Image(systemName: privacySymbol(log.privacyAction)).font(.system(size: 10.5, weight: .medium))
                Text(privacyLabel(log.privacyAction)).font(JNFont.sans(10.5, weight: .medium))
            }
            .foregroundStyle(privacyColor(log.privacyAction))
            .frame(width: 60, alignment: .trailing)

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(JNTheme.inkTertiary)
                .frame(width: 12)
        }
        .padding(.vertical, 10)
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

    private func privacyLabel(_ action: PrivacyLogAction) -> String {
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

// MARK: - Detail sheet

private struct RequestDetailSheet: View {
    let log: RequestLogRecord
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(symbol: log.success ? "checkmark.circle" : "exclamationmark.triangle", color: log.success ? JNTheme.success : JNTheme.danger, background: log.success ? JNTheme.successSoft : JNTheme.dangerSoft, size: 38)
                VStack(alignment: .leading, spacing: 4) {
                    Text(log.requestedModel.isEmpty ? "未知模型" : log.requestedModel)
                        .font(JNFont.display(22, weight: .medium))
                        .foregroundStyle(JNTheme.ink)
                        .lineLimit(1)
                    HStack(spacing: 7) {
                        Pill(text: "HTTP \(log.statusCode)", color: log.success ? JNTheme.success : JNTheme.danger, background: log.success ? JNTheme.successSoft : JNTheme.dangerSoft)
                        if log.routedModel != log.requestedModel && !log.routedModel.isEmpty {
                            Pill(text: "路由至 \(log.routedModel)", color: JNTheme.terracottaDeep, background: JNTheme.terracottaSoft)
                        }
                        if log.streamed { Pill(text: "流式", color: JNTheme.info, background: JNTheme.infoSoft) }
                    }
                }
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle())
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 16)

            Rectangle().fill(JNTheme.hairline).frame(height: 1)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    DetailSection(title: "基本信息") {
                        DetailGrid(rows: [
                            ("请求时间", JNFormat.full(log.timestamp)),
                            ("端点", log.endpoint),
                            ("请求 ID", log.requestID),
                            ("客户端协议", log.clientProtocol.displayName),
                            ("上游协议", log.upstreamProtocol?.displayName ?? "—"),
                            ("端到端延迟", JNFormat.latency(log.latencyMs))
                        ])
                    }

                    DetailSection(title: "路由与令牌") {
                        DetailGrid(rows: [
                            ("请求模型", log.requestedModel.isEmpty ? "—" : log.requestedModel),
                            ("路由模型", log.routedModel.isEmpty ? "—" : log.routedModel),
                            ("提供商", log.providerName ?? "—"),
                            ("访问令牌", log.tokenName.map { "\($0) (\(log.tokenPrefix ?? ""))" } ?? (log.tokenPrefix ?? "—")),
                            ("会话键", log.sessionKey ?? "—")
                        ])
                    }

                    DetailSection(title: "用量与费用") {
                        HStack(spacing: 10) {
                            UsageBox(title: "输入 Token", value: JNFormat.compactNumber(log.inputTokens))
                            UsageBox(title: "输出 Token", value: JNFormat.compactNumber(log.outputTokens))
                            UsageBox(title: "总计 Token", value: JNFormat.compactNumber(log.totalTokens))
                            UsageBox(title: "估算费用", value: JNFormat.currency(log.costUSD))
                        }
                    }

                    if let errorMessage = log.errorMessage, !errorMessage.isEmpty {
                        DetailSection(title: "错误信息") {
                            Text(errorMessage)
                                .font(JNFont.mono(11.5))
                                .foregroundStyle(JNTheme.danger)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.dangerSoft))
                        }
                    }

                    DetailSection(title: "尝试记录") {
                        if log.attempts.isEmpty {
                            Text("未记录尝试详情")
                                .font(JNFont.sans(12))
                                .foregroundStyle(JNTheme.inkTertiary)
                        } else {
                            VStack(spacing: 8) {
                                ForEach(Array(log.attempts.enumerated()), id: \.offset) { index, attempt in
                                    HStack(alignment: .top, spacing: 10) {
                                        Text(String(format: "%02d", index + 1))
                                            .font(JNFont.mono(10, weight: .semibold))
                                            .foregroundStyle(JNTheme.terracottaDeep)
                                            .frame(width: 24, height: 22)
                                            .background(Capsule().fill(JNTheme.terracottaSoft))
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(attempt.providerName).font(JNFont.sans(12.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                                                Text(attempt.protocolType.shortName).font(JNFont.mono(9.5)).foregroundStyle(JNTheme.inkSecondary)
                                                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                                                    .background(Capsule().fill(JNTheme.paperSecondary))
                                                Spacer()
                                                if let status = attempt.statusCode {
                                                    Text("HTTP \(status)")
                                                        .font(JNFont.mono(10.5, weight: .medium))
                                                        .foregroundStyle((200...299).contains(status) ? JNTheme.success : JNTheme.danger)
                                                }
                                                Text(JNFormat.latency(attempt.latencyMs))
                                                    .font(JNFont.mono(10.5))
                                                    .foregroundStyle(JNTheme.inkTertiary)
                                            }
                                            Text("模型：\(attempt.model)")
                                                .font(JNFont.mono(10.5))
                                                .foregroundStyle(JNTheme.inkSecondary)
                                                .textSelection(.enabled)
                                            if let error = attempt.error, !error.isEmpty {
                                                Text(error)
                                                    .font(JNFont.sans(11))
                                                    .foregroundStyle(JNTheme.danger)
                                                    .fixedSize(horizontal: false, vertical: true)
                                            }
                                        }
                                    }
                                    .padding(10)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.cardMuted))
                                }
                            }
                        }
                    }

                    DetailSection(title: "隐私处理") {
                        if log.privacyHits.isEmpty {
                            HStack(spacing: 7) {
                                Image(systemName: "checkmark.shield").foregroundStyle(JNTheme.success)
                                Text("本次请求未命中敏感内容规则").font(JNFont.sans(12.5)).foregroundStyle(JNTheme.inkSecondary)
                            }
                        } else {
                            VStack(spacing: 6) {
                                ForEach(Array(log.privacyHits.enumerated()), id: \.offset) { _, hit in
                                    HStack(spacing: 9) {
                                        Image(systemName: hit.category.symbolName)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(JNTheme.terracottaDeep)
                                            .frame(width: 22)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(hit.category.displayName).font(JNFont.sans(12, weight: .semibold)).foregroundStyle(JNTheme.ink)
                                            Text(hit.ruleName).font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary)
                                        }
                                        Spacer()
                                        Text(hit.placeholder)
                                            .font(JNFont.mono(10))
                                            .foregroundStyle(JNTheme.inkSecondary)
                                            .textSelection(.enabled)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(JNTheme.cardMuted))
                                }
                                Text("日志仅记录命中类别、规则名与占位符，不保存原始敏感内容。")
                                    .font(JNFont.sans(10.5))
                                    .foregroundStyle(JNTheme.inkTertiary)
                                    .padding(.top, 2)
                            }
                        }
                    }

                    if let preview = log.requestPreview, !preview.isEmpty {
                        PreviewBlock(title: "请求预览（已脱敏）", text: preview)
                    }
                    if let preview = log.responsePreview, !preview.isEmpty {
                        PreviewBlock(title: "响应预览", text: preview)
                    }
                }
                .padding(24)
            }

            Rectangle().fill(JNTheme.hairline).frame(height: 1)
            HStack {
                Text("请求 ID · \(log.requestID)")
                    .font(JNFont.mono(10))
                    .foregroundStyle(JNTheme.inkTertiary)
                    .textSelection(.enabled)
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 680, height: 760)
        .background(JNTheme.paper)
    }
}

private struct DetailSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(JNFont.sans(12, weight: .semibold)).foregroundStyle(JNTheme.inkSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 14, radius: 13, fill: JNTheme.card)
    }
}

private struct DetailGrid: View {
    let rows: [(String, String)]
    var body: some View {
        VStack(spacing: 7) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 12) {
                    Text(row.0).font(JNFont.sans(11.5)).foregroundStyle(JNTheme.inkTertiary).frame(width: 84, alignment: .leading)
                    Text(row.1).font(JNFont.mono(11.5)).foregroundStyle(JNTheme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}

private struct UsageBox: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary)
            Text(value).font(JNFont.mono(14, weight: .medium)).foregroundStyle(JNTheme.ink).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.cardMuted))
    }
}

private struct PreviewBlock: View {
    let title: String
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(JNFont.sans(12, weight: .semibold)).foregroundStyle(JNTheme.inkSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(JNFont.mono(11))
                    .foregroundStyle(JNTheme.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.code))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 14, radius: 13, fill: JNTheme.card)
    }
}

import SwiftUI
import JNCore

private struct ProviderEditorContext: Identifiable {
    let id = UUID()
    var provider: Provider
    var isNew: Bool
    var apiKey: String
}

struct ProvidersView: View {
    @EnvironmentObject var model: AppModel
    @State private var editorContext: ProviderEditorContext?
    @State private var providerToDelete: Provider?
    @State private var showDeleteConfirm = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "API 提供商", subtitle: "按优先级管理上游模型服务。同一模型可由多个提供商承接，失败时自动重试与切换。") {
                    Button {
                        openEditor(Provider.make(from: .custom), isNew: true)
                    } label: {
                        Label("添加提供商", systemImage: "plus")
                    }
                    .buttonStyle(PrimaryButtonStyle(compact: true))
                }

                if model.config.providers.isEmpty {
                    templateStartCard
                } else {
                    priorityNotice
                    VStack(spacing: 12) {
                        ForEach(Array(model.config.providers.enumerated()), id: \.element.id) { index, provider in
                            ProviderRowCard(
                                provider: provider,
                                index: index,
                                total: model.config.providers.count,
                                usage: model.providerUsage(for: provider),
                                hasKey: !model.apiKey(for: provider).isEmpty,
                                onToggle: { model.toggleProvider(provider, enabled: $0) },
                                onMoveUp: { model.moveProvider(provider, offset: -1) },
                                onMoveDown: { model.moveProvider(provider, offset: 1) },
                                onEdit: { openEditor(provider, isNew: false) },
                                onDelete: {
                                    providerToDelete = provider
                                    showDeleteConfirm = true
                                }
                            )
                        }
                    }
                }

                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
        .sheet(item: $editorContext) { context in
            ProviderEditorSheet(provider: context.provider, isNew: context.isNew, initialKey: context.apiKey)
                .environmentObject(model)
        }
        .confirmationDialog("删除提供商？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            if let provider = providerToDelete {
                Button("删除 \(provider.name)", role: .destructive) { model.deleteProvider(provider) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后将从配置与钥匙串中移除该提供商的 API Key，历史请求记录仍会保留。")
        }
    }

    private func openEditor(_ provider: Provider, isNew: Bool) {
        editorContext = ProviderEditorContext(provider: provider, isNew: isNew, apiKey: isNew ? "" : model.apiKey(for: provider))
    }

    private var priorityNotice: some View {
        InlineNotice(
            text: "列表顺序即优先级。请求模型命中多个提供商时，同协议提供商优先，其次按此顺序尝试；开启故障切换后，失败会自动尝试下一个候选。",
            symbol: "arrow.up.arrow.down",
            color: JNTheme.terracottaDeep,
            background: JNTheme.terracottaSoft.opacity(0.65)
        )
    }

    private var templateStartCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            CardTitle(title: "连接第一个上游提供商", subtitle: "选择一个常见模板快速填充协议与 Base URL，或从自定义开始。", symbol: "sparkles")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(ProviderTemplate.allCases) { template in
                    Button {
                        openEditor(Provider.make(from: template), isNew: true)
                    } label: {
                        HStack(spacing: 9) {
                            IconTile(symbol: template.symbol, color: template.tint, background: template.tint.opacity(0.12), size: 32)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(template.displayName).font(JNFont.sans(12.5, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                                Text(template.defaultProtocol.shortName).font(JNFont.mono(9.5)).foregroundStyle(JNTheme.inkTertiary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(JNTheme.card))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("所有密钥仅保存在本机 macOS 钥匙串，绝不会写入配置文件或请求日志。")
                .font(JNFont.sans(11.5))
                .foregroundStyle(JNTheme.inkTertiary)
        }
        .paperCard(padding: 20, radius: 16)
    }
}

// MARK: - Provider row

private struct ProviderRowCard: View {
    let provider: Provider
    let index: Int
    let total: Int
    let usage: ProviderUsage?
    let hasKey: Bool
    let onToggle: (Bool) -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Text(String(format: "%02d", index + 1))
                    .font(JNFont.mono(11, weight: .semibold))
                    .foregroundStyle(index == 0 ? JNTheme.terracottaDeep : JNTheme.inkTertiary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(index == 0 ? JNTheme.terracottaSoft : JNTheme.paperSecondary))

                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(provider.template.tint.opacity(0.13))
                    Image(systemName: provider.template.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(provider.template.tint)
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(provider.name).font(JNFont.sans(14.5, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                        Pill(text: provider.protocolType.shortName, color: JNTheme.info, background: JNTheme.infoSoft)
                        if let usage {
                            Pill(text: "\(usage.requests) 次调用", color: JNTheme.inkSecondary, background: JNTheme.paperSecondary)
                        }
                    }
                    Text(provider.normalizedBaseURL.isEmpty ? "未设置 Base URL" : provider.normalizedBaseURL)
                        .font(JNFont.mono(11))
                        .foregroundStyle(JNTheme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                Spacer(minLength: 8)

                if let usage {
                    HStack(spacing: 14) {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(String(format: "%.0f%%", usage.successRate * 100)).font(JNFont.mono(12, weight: .medium)).foregroundStyle(usage.successRate >= 0.95 ? JNTheme.success : JNTheme.warning)
                            Text("成功率").font(JNFont.sans(9.5)).foregroundStyle(JNTheme.inkTertiary)
                        }
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(JNFormat.latency(usage.avgLatencyMs)).font(JNFont.mono(12, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                            Text("平均延迟").font(JNFont.sans(9.5)).foregroundStyle(JNTheme.inkTertiary)
                        }
                    }
                }

                HStack(spacing: 2) {
                    Button(action: onMoveUp) { Image(systemName: "arrow.up") }
                        .buttonStyle(IconButtonStyle())
                        .disabled(index == 0)
                        .opacity(index == 0 ? 0.35 : 1)
                        .help("提高优先级")
                    Button(action: onMoveDown) { Image(systemName: "arrow.down") }
                        .buttonStyle(IconButtonStyle())
                        .disabled(index >= total - 1)
                        .opacity(index >= total - 1 ? 0.35 : 1)
                        .help("降低优先级")
                    Button(action: onEdit) { Image(systemName: "slider.horizontal.3") }
                        .buttonStyle(IconButtonStyle())
                        .help("编辑提供商")
                    Button(action: onDelete) { Image(systemName: "trash") }
                        .buttonStyle(IconButtonStyle(destructive: true))
                        .help("删除提供商")
                }

                Toggle("", isOn: Binding(get: { provider.enabled }, set: { onToggle($0) }))
                    .labelsHidden()
                    .toggleStyle(JNToggleStyle())
                    .tint(JNTheme.terracotta)
                    .controlSize(.small)
            }

            Rectangle().fill(JNTheme.hairline).frame(height: 1)

            HStack(alignment: .center, spacing: 10) {
                Text("模型")
                    .font(JNFont.sans(10.5, weight: .semibold))
                    .foregroundStyle(JNTheme.inkTertiary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(provider.models, id: \.self) { pattern in
                            Text(pattern)
                                .font(JNFont.mono(10.5))
                                .foregroundStyle(JNTheme.inkSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(JNTheme.paperSecondary))
                        }
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    if provider.inputCostPerMillion > 0 || provider.outputCostPerMillion > 0 {
                        Text("$\(String(format: "%.2f", provider.inputCostPerMillion)) / $\(String(format: "%.2f", provider.outputCostPerMillion)) 每百万 Token")
                            .font(JNFont.mono(10))
                            .foregroundStyle(JNTheme.inkTertiary)
                    }
                    HStack(spacing: 4) {
                        Image(systemName: hasKey ? "key.fill" : "key")
                            .font(.system(size: 9.5))
                            .foregroundStyle(hasKey ? JNTheme.success : JNTheme.warning)
                        Text(hasKey ? "密钥已保存" : (provider.template.requiresAPIKey ? "未配置密钥" : "无需密钥"))
                            .font(JNFont.sans(10.5, weight: .medium))
                            .foregroundStyle(hasKey ? JNTheme.success : JNTheme.warning)
                    }
                }
            }
        }
        .paperCard(padding: 16, radius: 15)
    }
}

// MARK: - Editor sheet

private enum ProviderTestState: Equatable {
    case idle
    case testing
    case done(ProviderTestResult)
}

private struct ProviderEditorSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let isNew: Bool
    @State private var draft: Provider
    @State private var apiKey: String
    @State private var modelsText: String
    @State private var headersText: String
    @State private var inputCostText: String
    @State private var outputCostText: String
    @State private var showKey = false
    @State private var showAdvanced = false
    @State private var testState: ProviderTestState = .idle
    @State private var errorMessage: String?

    init(provider: Provider, isNew: Bool, initialKey: String) {
        self.isNew = isNew
        _draft = State(initialValue: provider)
        _apiKey = State(initialValue: initialKey)
        _modelsText = State(initialValue: provider.models.joined(separator: "\n"))
        _headersText = State(initialValue: provider.extraHeaders.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n"))
        _inputCostText = State(initialValue: provider.inputCostPerMillion == 0 ? "" : String(format: "%g", provider.inputCostPerMillion))
        _outputCostText = State(initialValue: provider.outputCostPerMillion == 0 ? "" : String(format: "%g", provider.outputCostPerMillion))
    }

    private var parsedModels: [String] {
        var seen = Set<String>()
        var result: [String] = []
        let pieces = modelsText.components(separatedBy: CharacterSet(charactersIn: "\n,，;；"))
        for piece in pieces {
            let value = piece.trimmed
            if value.isEmpty || seen.contains(value) { continue }
            seen.insert(value)
            result.append(value)
        }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                IconTile(symbol: isNew ? "plus" : draft.template.symbol, color: draft.template.tint, background: draft.template.tint.opacity(0.13), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "添加 API 提供商" : "编辑 API 提供商")
                        .font(JNFont.display(22, weight: .medium))
                        .foregroundStyle(JNTheme.ink)
                    Text(isNew ? "密钥仅保存在本机钥匙串，不会进入配置备份或日志。" : draft.name)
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

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    if isNew { templatePicker }
                    connectionSection
                    modelsSection
                    testSection
                    advancedSection
                    if let errorMessage {
                        ErrorBanner(message: errorMessage)
                    }
                }
                .padding(24)
            }

            Rectangle().fill(JNTheme.hairline).frame(height: 1)

            HStack(spacing: 10) {
                Button("取消") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                Spacer()
                Button {
                    save()
                } label: {
                    Label(isNew ? "添加提供商" : "保存修改", systemImage: "checkmark")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
        }
        .frame(width: 720, height: 790)
        .background(JNTheme.paper)
    }

    // MARK: Sections

    private var templatePicker: some View {
        EditorSection(title: "从模板开始", subtitle: "选择模板会自动填入协议、Base URL、常用模型与参考单价，仍可自由修改。") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(ProviderTemplate.allCases) { template in
                    let selected = draft.template == template
                    Button {
                        applyTemplate(template)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: template.symbol)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(selected ? JNTheme.terracottaDeep : template.tint)
                            Text(template.displayName)
                                .font(JNFont.sans(11.5, weight: selected ? .semibold : .medium))
                                .foregroundStyle(JNTheme.ink)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? JNTheme.terracottaSoft.opacity(0.75) : JNTheme.cardMuted)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? JNTheme.terracotta.opacity(0.55) : JNTheme.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var connectionSection: some View {
        EditorSection(title: "连接信息", subtitle: nil) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(text: "名称")
                        TextField("例如：OpenAI 主账号", text: $draft.name)
                            .jnInput()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        FieldLabel(text: "上游协议")
                        Picker("", selection: $draft.protocolType) {
                            ForEach(UpstreamProtocol.allCases) { proto in
                                Text(proto.displayName).tag(proto)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
                    }
                    .frame(width: 246)
                }

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: "Base URL", hint: "不要包含 /chat/completions 等具体路径")
                    TextField(draft.template.defaultBaseURL.isEmpty ? "https://api.example.com/v1" : draft.template.defaultBaseURL, text: $draft.baseURL)
                        .jnInput()
                        .font(JNFont.mono(12.5))
                }

                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: "API Key", hint: draft.template.requiresAPIKey ? "保存在 macOS 钥匙串" : "本地服务可留空")
                    HStack(spacing: 8) {
                        Image(systemName: "key.horizontal")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(JNTheme.inkTertiary)
                        if showKey {
                            TextField(draft.template.keyPlaceholder, text: $apiKey)
                                .textFieldStyle(.plain)
                                .font(JNFont.mono(12.5))
                                .foregroundStyle(JNTheme.ink)
                        } else {
                            SecureField(draft.template.keyPlaceholder, text: $apiKey)
                                .textFieldStyle(.plain)
                                .font(JNFont.mono(12.5))
                                .foregroundStyle(JNTheme.ink)
                        }
                        Button {
                            showKey.toggle()
                        } label: {
                            Image(systemName: showKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(IconButtonStyle())
                        .help(showKey ? "隐藏密钥" : "显示密钥")
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
                }
            }
        }
    }

    private var modelsSection: some View {
        EditorSection(title: "模型列表", subtitle: "每行一个模型名或匹配模式；* 表示该提供商接受任意模型，gpt-* 表示前缀匹配。") {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $modelsText)
                    .jnTextArea(minHeight: 86)
                    .font(JNFont.mono(12))
                HStack {
                    Text("已识别 \(parsedModels.count) 个模型规则")
                        .font(JNFont.sans(11))
                        .foregroundStyle(JNTheme.inkTertiary)
                    Spacer()
                    Button("填入模板模型") {
                        modelsText = draft.template.defaultModels.joined(separator: "\n")
                    }
                    .buttonStyle(GhostButtonStyle())
                }
            }
        }
    }

    private var testSection: some View {
        EditorSection(title: "连接测试", subtitle: "请求上游的模型列表接口，验证 Base URL 与密钥是否可用。") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        Task { await runTest() }
                    } label: {
                        HStack(spacing: 6) {
                            if case .testing = testState { ProgressView().controlSize(.small) }
                            Text("测试连接")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(testState == .testing)
                    Text("使用当前表单内容发起测试，不会保存更改。")
                        .font(JNFont.sans(11.5))
                        .foregroundStyle(JNTheme.inkTertiary)
                }
                switch testState {
                case .idle:
                    EmptyView()
                case .testing:
                    Text("正在连接上游服务…").font(JNFont.sans(12)).foregroundStyle(JNTheme.inkSecondary)
                case .done(let result):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: result.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(result.success ? JNTheme.success : JNTheme.danger)
                            Text(result.message)
                                .font(JNFont.sans(12.5, weight: .medium))
                                .foregroundStyle(result.success ? JNTheme.success : JNTheme.danger)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !result.models.isEmpty {
                            HStack {
                                Text("发现 \(result.models.count) 个模型")
                                    .font(JNFont.sans(11))
                                    .foregroundStyle(JNTheme.inkTertiary)
                                Spacer()
                                Button("追加到模型列表") {
                                    appendModels(result.models)
                                }
                                .buttonStyle(GhostButtonStyle())
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(result.models.prefix(40), id: \.self) { name in
                                        Text(name)
                                            .font(JNFont.mono(10))
                                            .foregroundStyle(JNTheme.inkSecondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2.5)
                                            .background(Capsule().fill(JNTheme.paperSecondary))
                                    }
                                }
                            }
                        }
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(result.success ? JNTheme.successSoft : JNTheme.dangerSoft))
                }
            }
        }
    }

    private var advancedSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) { showAdvanced.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: showAdvanced ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(JNTheme.inkTertiary)
                    Text("高级设置")
                        .font(JNFont.sans(13, weight: .semibold))
                        .foregroundStyle(JNTheme.ink)
                    Text("超时、单价与额外请求头")
                        .font(JNFont.sans(11.5))
                        .foregroundStyle(JNTheme.inkTertiary)
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAdvanced {
                EditorSection(title: nil, subtitle: nil) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 16) {
                            Stepper(value: $draft.timeoutSeconds, in: 5...600, step: 5) {
                                Text("请求超时：\(draft.timeoutSeconds) 秒")
                                    .font(JNFont.sans(12.5, weight: .medium))
                                    .foregroundStyle(JNTheme.ink)
                            }
                            Spacer()
                            Toggle("启用该提供商", isOn: $draft.enabled)
                                .toggleStyle(JNToggleStyle())
                                .tint(JNTheme.terracotta)
                                .font(JNFont.sans(12.5, weight: .medium))
                        }
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                FieldLabel(text: "输入单价", hint: "USD / 百万 Token")
                                TextField("0", text: $inputCostText).jnInput().font(JNFont.mono(12.5))
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                FieldLabel(text: "输出单价", hint: "USD / 百万 Token")
                                TextField("0", text: $outputCostText).jnInput().font(JNFont.mono(12.5))
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            FieldLabel(text: "额外请求头", hint: "每行一条，格式 Key: Value")
                            TextEditor(text: $headersText)
                                .jnTextArea(minHeight: 66)
                                .font(JNFont.mono(11.5))
                        }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func applyTemplate(_ template: ProviderTemplate) {
        let fresh = Provider.make(from: template)
        draft.name = fresh.name
        draft.template = template
        draft.protocolType = fresh.protocolType
        draft.baseURL = fresh.baseURL
        draft.models = fresh.models
        draft.inputCostPerMillion = fresh.inputCostPerMillion
        draft.outputCostPerMillion = fresh.outputCostPerMillion
        modelsText = fresh.models.joined(separator: "\n")
        inputCostText = fresh.inputCostPerMillion == 0 ? "" : String(format: "%g", fresh.inputCostPerMillion)
        outputCostText = fresh.outputCostPerMillion == 0 ? "" : String(format: "%g", fresh.outputCostPerMillion)
        headersText = ""
        apiKey = ""
        testState = .idle
        errorMessage = nil
    }

    private func appendModels(_ names: [String]) {
        var existing = parsedModels
        for name in names where !existing.contains(name) {
            existing.append(name)
        }
        modelsText = existing.joined(separator: "\n")
    }

    private func runTest() async {
        let models = parsedModels
        guard !draft.baseURL.trimmed.isEmpty else {
            testState = .done(ProviderTestResult(success: false, message: "请先填写 Base URL。", models: []))
            return
        }
        testState = .testing
        var candidate = draft
        candidate.baseURL = draft.normalizedBaseURL
        candidate.models = models
        let result = await model.testProvider(candidate, apiKey: apiKey.trimmed)
        testState = .done(result)
    }

    private func parseHeaders() -> [String: String]? {
        var values: [String: String] = [:]
        for rawLine in headersText.components(separatedBy: .newlines) {
            let line = rawLine.trimmed
            if line.isEmpty { continue }
            guard let colon = line.firstIndex(of: ":") else { return nil }
            let key = String(line[..<colon]).trimmed
            let value = String(line[line.index(after: colon)...]).trimmed
            if key.isEmpty { return nil }
            values[key] = value
        }
        return values
    }

    private func save() {
        errorMessage = nil
        let name = draft.name.trimmed
        guard !name.isEmpty else {
            errorMessage = "请填写提供商名称。"
            return
        }
        let base = draft.normalizedBaseURL
        guard !base.isEmpty, base.lowercased().hasPrefix("http://") || base.lowercased().hasPrefix("https://"), URL(string: base) != nil else {
            errorMessage = "Base URL 需为有效的 http:// 或 https:// 地址。"
            return
        }
        let models = parsedModels
        guard !models.isEmpty else {
            errorMessage = "请至少填写一个模型名或匹配模式（可用 *）。"
            return
        }
        guard let costIn = inputCostText.trimmed.isEmpty ? 0 : Double(inputCostText.trimmed), costIn >= 0 else {
            errorMessage = "输入单价需为不小于 0 的数字。"
            return
        }
        guard let costOut = outputCostText.trimmed.isEmpty ? 0 : Double(outputCostText.trimmed), costOut >= 0 else {
            errorMessage = "输出单价需为不小于 0 的数字。"
            return
        }
        guard let headers = parseHeaders() else {
            errorMessage = "额外请求头格式应为每行 Key: Value。"
            return
        }

        var updated = draft
        updated.name = name
        updated.baseURL = base
        updated.models = models
        updated.inputCostPerMillion = costIn
        updated.outputCostPerMillion = costOut
        updated.extraHeaders = headers

        if isNew {
            model.addProvider(updated, apiKey: apiKey.trimmed)
        } else {
            model.updateProvider(updated, apiKey: apiKey.trimmed)
        }
        dismiss()
    }
}

// MARK: - Shared small pieces

private struct EditorSection<Content: View>: View {
    let title: String?
    let subtitle: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(JNFont.sans(13.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                    if let subtitle {
                        Text(subtitle).font(JNFont.sans(11.5)).foregroundStyle(JNTheme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 16, radius: 14, fill: JNTheme.cardMuted)
    }
}

extension ProviderTemplate {
    var symbol: String {
        switch self {
        case .openai: return "sparkles"
        case .anthropic: return "text.book.closed"
        case .gemini: return "diamond"
        case .deepseek: return "waveform.path"
        case .qwen: return "cloud"
        case .moonshot: return "moon.stars"
        case .zhipu: return "graduationcap"
        case .minimax: return "square.stack.3d.up"
        case .openrouter: return "arrow.triangle.branch"
        case .ollama: return "desktopcomputer"
        case .custom: return "slider.horizontal.3"
        }
    }

    var tint: Color {
        switch self {
        case .openai: return JNTheme.success
        case .anthropic: return JNTheme.terracottaDeep
        case .gemini: return JNTheme.info
        case .deepseek: return JNTheme.info
        case .qwen: return JNTheme.terracotta
        case .moonshot: return JNTheme.brass
        case .zhipu: return JNTheme.success
        case .minimax: return JNTheme.terracottaDeep
        case .openrouter: return JNTheme.brass
        case .ollama: return JNTheme.inkSecondary
        case .custom: return JNTheme.inkSecondary
        }
    }
}

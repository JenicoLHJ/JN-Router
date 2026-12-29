import SwiftUI
import JNCore

struct RoutingView: View {
    @EnvironmentObject var model: AppModel
    @State private var newSource = ""
    @State private var newTarget = ""
    @State private var previewModel = "claude-sonnet-4-5"

    private var resolvedPreviewModel: String {
        model.resolvedModel(for: previewModel)
    }

    private var previewCandidates: [Provider] {
        model.supportingProviders(for: resolvedPreviewModel)
    }

    private var effectiveCandidates: [Provider] {
        model.config.gateway.fallbackEnabled ? previewCandidates : Array(previewCandidates.prefix(1))
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "模型路由", subtitle: "把客户端请求的模型名重定向到其他模型，并控制优先级、重试与故障切换策略。") {
                    Button {
                        model.navigation = .providers
                    } label: {
                        Label("管理提供商", systemImage: "server.rack")
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }

                strategyCard

                HStack(alignment: .top, spacing: 16) {
                    rulesCard
                    previewCard.frame(width: 336)
                }

                compatibilityCard
                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
    }

    // MARK: Strategy

    private var strategyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title: "路由策略", subtitle: "请求会先经过模型重定向，再按同协议优先与提供商列表顺序求解候选。", symbol: "arrow.triangle.branch")
            HStack(alignment: .top, spacing: 14) {
                StrategyToggle(
                    symbol: "arrow.triangle.swap",
                    title: "失败自动切换",
                    detail: "当前提供商重试耗尽后，自动尝试下一个支持该模型的提供商。",
                    isOn: gatewayBinding(\.fallbackEnabled)
                )
                StrategyToggle(
                    symbol: "pin",
                    title: "会话粘性",
                    detail: "相同会话键在有效期内优先复用上一次成功的提供商，保持上下文一致。",
                    isOn: gatewayBinding(\.stickySessions)
                )
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        IconTile(symbol: "repeat", color: JNTheme.info, background: JNTheme.infoSoft, size: 30)
                        Spacer()
                        Stepper("", value: gatewayBinding(\.maxRetries), in: 0...5)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    Text("单提供商重试次数").font(JNFont.sans(13, weight: .semibold)).foregroundStyle(JNTheme.ink)
                    Text("对超时、限流与 5xx 响应进行额外重试，当前设置为 \(model.config.gateway.maxRetries) 次。")
                        .font(JNFont.sans(11.5))
                        .foregroundStyle(JNTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(JNTheme.card))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Rules

    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            CardTitle(title: "模型重定向规则", subtitle: "按从上到下的顺序匹配；支持精确模型名与 * 通配符。", symbol: "arrow.left.arrow.right") {
                AnyView(
                    Pill(text: "\(model.config.routingRules.count) 条规则", color: JNTheme.inkSecondary, background: JNTheme.paperSecondary)
                )
            }

            HStack(spacing: 8) {
                TextField("请求模型，例如 claude-*", text: $newSource)
                    .jnInput()
                    .font(JNFont.mono(12))
                    .onSubmit { addRule() }
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(JNTheme.terracottaDeep)
                TextField("目标模型，例如 deepseek-chat", text: $newTarget)
                    .jnInput()
                    .font(JNFont.mono(12))
                    .onSubmit { addRule() }
                Button {
                    addRule()
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(newSource.trimmed.isEmpty || newTarget.trimmed.isEmpty)
                .opacity(newSource.trimmed.isEmpty || newTarget.trimmed.isEmpty ? 0.45 : 1)
            }

            if model.config.routingRules.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("尚未配置重定向规则")
                        .font(JNFont.sans(13, weight: .medium))
                        .foregroundStyle(JNTheme.inkSecondary)
                    Text("不添加规则时，请求模型名会原样转发给支持它的提供商。添加规则后，可把任意模型别名映射到实际的上游模型。")
                        .font(JNFont.sans(12))
                        .foregroundStyle(JNTheme.inkTertiary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(JNTheme.cardMuted))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(model.config.routingRules.enumerated()), id: \.element.id) { index, rule in
                        HStack(spacing: 11) {
                            Text(String(format: "%02d", index + 1))
                                .font(JNFont.mono(10.5, weight: .semibold))
                                .foregroundStyle(JNTheme.inkTertiary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.sourceModel)
                                    .font(JNFont.mono(12, weight: .medium))
                                    .foregroundStyle(JNTheme.ink)
                                    .lineLimit(1)
                                    .textSelection(.enabled)
                                HStack(spacing: 5) {
                                    Image(systemName: "arrow.turn.down.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(JNTheme.terracottaDeep)
                                    Text(rule.targetModel)
                                        .font(JNFont.mono(12, weight: .medium))
                                        .foregroundStyle(JNTheme.terracottaDeep)
                                        .lineLimit(1)
                                        .textSelection(.enabled)
                                }
                            }
                            Spacer(minLength: 8)
                            if rule.sourceModel.contains("*") {
                                Pill(text: "通配符", color: JNTheme.brass, background: JNTheme.brassSoft)
                            } else {
                                Pill(text: "精确", color: JNTheme.inkSecondary, background: JNTheme.paperSecondary)
                            }
                            Toggle("", isOn: Binding(get: { rule.enabled }, set: { setRuleEnabled(rule.id, $0) }))
                                .labelsHidden()
                                .toggleStyle(JNToggleStyle())
                                .tint(JNTheme.terracotta)
                                .controlSize(.small)
                            Button {
                                model.deleteRoutingRule(rule.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(IconButtonStyle(destructive: true))
                            .help("删除规则")
                        }
                        .padding(.vertical, 9)
                        if rule.id != model.config.routingRules.last?.id {
                            Rectangle().fill(JNTheme.hairline).frame(height: 1)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Preview

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "路由预览", subtitle: "输入模型名查看实际去向", symbol: "magnifyingglass")
            HStack(spacing: 8) {
                Image(systemName: "cube").font(.system(size: 11.5, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                TextField("输入模型名", text: $previewModel)
                    .textFieldStyle(.plain)
                    .font(JNFont.mono(12.5, weight: .medium))
                    .foregroundStyle(JNTheme.ink)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(JNTheme.input))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))

            HStack(spacing: 5) {
                ForEach(["gpt-4.1", "claude-sonnet-4-5", "deepseek-chat"], id: \.self) { sample in
                    Button(sample) { previewModel = sample }
                        .buttonStyle(GhostButtonStyle(compact: true))
                        .font(JNFont.mono(9.5))
                        .padding(.horizontal, -4)
                }
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("请求模型").font(JNFont.sans(10)).foregroundStyle(JNTheme.inkTertiary)
                        Text(previewModel.trimmed.isEmpty ? "—" : previewModel.trimmed)
                            .font(JNFont.mono(11.5, weight: .medium))
                            .foregroundStyle(JNTheme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: resolvedPreviewModel != previewModel.trimmed ? "arrow.right.circle.fill" : "equal.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(resolvedPreviewModel != previewModel.trimmed ? JNTheme.terracottaDeep : JNTheme.inkTertiary)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("生效模型").font(JNFont.sans(10)).foregroundStyle(JNTheme.inkTertiary)
                        Text(resolvedPreviewModel.isEmpty ? "—" : resolvedPreviewModel)
                            .font(JNFont.mono(11.5, weight: .semibold))
                            .foregroundStyle(resolvedPreviewModel != previewModel.trimmed ? JNTheme.terracottaDeep : JNTheme.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.cardMuted))

                if resolvedPreviewModel.isEmpty {
                    Text("请输入模型名以预览路由结果。")
                        .font(JNFont.sans(11.5))
                        .foregroundStyle(JNTheme.inkTertiary)
                } else if previewCandidates.isEmpty {
                    InlineNotice(text: "没有已启用的提供商支持该模型。请在「API 提供商」中添加或启用对应服务。", symbol: "exclamationmark.triangle", color: JNTheme.warning, background: JNTheme.warningSoft)
                    Button("前往配置提供商") { model.navigation = .providers }
                        .buttonStyle(SecondaryButtonStyle(fullWidth: true, compact: true))
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(model.config.gateway.fallbackEnabled ? "候选提供商（按尝试顺序）" : "仅尝试首个匹配提供商")
                                .font(JNFont.sans(11, weight: .medium))
                                .foregroundStyle(JNTheme.inkSecondary)
                            Spacer()
                        }
                        ForEach(Array(effectiveCandidates.enumerated()), id: \.element.id) { index, provider in
                            HStack(spacing: 8) {
                                Text("\(index + 1)")
                                    .font(JNFont.mono(10, weight: .semibold))
                                    .foregroundStyle(JNTheme.terracottaDeep)
                                    .frame(width: 20, height: 20)
                                    .background(Circle().fill(JNTheme.terracottaSoft))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(provider.name).font(JNFont.sans(12, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                                    Text(provider.protocolType.shortName).font(JNFont.mono(9.5)).foregroundStyle(JNTheme.inkTertiary)
                                }
                                Spacer()
                                Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(JNTheme.success)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(JNTheme.card))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
                        }
                        if model.config.gateway.fallbackEnabled && previewCandidates.count > 1 {
                            Text("共 \(previewCandidates.count) 个候选，前一个失败后依次切换。")
                                .font(JNFont.sans(10.5))
                                .foregroundStyle(JNTheme.inkTertiary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Compatibility

    private var compatibilityCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "协议兼容性", subtitle: "同协议请求直接透传；跨协议请求通过统一模型自动转换。", symbol: "arrow.left.and.right.square")
            VStack(spacing: 0) {
                ForEach(Array(UpstreamProtocol.allCases.enumerated()), id: \.element.id) { index, upstream in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(upstream.displayName).font(JNFont.sans(12.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                            Text(upstream == .openAIResponses ? "仅同协议透传" : "支持以下客户端协议接入").font(JNFont.sans(10.5)).foregroundStyle(JNTheme.inkTertiary)
                        }
                        .frame(width: 200, alignment: .leading)
                        HStack(spacing: 6) {
                            ForEach(UpstreamProtocol.allCases) { client in
                                let ok = RequestTranslator.canTranslate(client: client, to: upstream)
                                HStack(spacing: 4) {
                                    Image(systemName: ok ? "checkmark" : "xmark").font(.system(size: 8.5, weight: .bold))
                                    Text(client.shortName).font(JNFont.mono(10, weight: .medium))
                                }
                                .foregroundStyle(ok ? JNTheme.success : JNTheme.inkTertiary.opacity(0.65))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(ok ? JNTheme.successSoft : JNTheme.paperSecondary))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                    if index < UpstreamProtocol.allCases.count - 1 {
                        Rectangle().fill(JNTheme.hairline).frame(height: 1)
                    }
                }
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Helpers

    private func addRule() {
        let source = newSource.trimmed
        let target = newTarget.trimmed
        guard !source.isEmpty, !target.isEmpty else {
            model.showToast("请填写请求模型名与目标模型名", style: .error)
            return
        }
        model.addRoutingRule(source: source, target: target)
        newSource = ""
        newTarget = ""
    }

    private func setRuleEnabled(_ id: UUID, _ enabled: Bool) {
        var updated = model.config
        guard let index = updated.routingRules.firstIndex(where: { $0.id == id }) else { return }
        updated.routingRules[index].enabled = enabled
        model.config = updated
        model.persistConfig()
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

private struct StrategyToggle: View {
    let symbol: String
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                IconTile(symbol: symbol, color: isOn ? JNTheme.terracottaDeep : JNTheme.inkSecondary, background: isOn ? JNTheme.terracottaSoft : JNTheme.paperSecondary, size: 30)
                Spacer()
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(JNToggleStyle())
                    .tint(JNTheme.terracotta)
                    .controlSize(.small)
            }
            Text(title).font(JNFont.sans(13, weight: .semibold)).foregroundStyle(JNTheme.ink)
            Text(detail)
                .font(JNFont.sans(11.5))
                .foregroundStyle(JNTheme.inkSecondary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(JNTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isOn ? JNTheme.terracotta.opacity(0.24) : JNTheme.hairline, lineWidth: 1))
    }
}

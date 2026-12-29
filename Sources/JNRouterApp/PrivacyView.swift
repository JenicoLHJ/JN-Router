import SwiftUI
import JNCore

struct PrivacyView: View {
    @EnvironmentObject var model: AppModel
    @State private var ruleName = ""
    @State private var rulePattern = ""
    @State private var whitelistText = ""
    @State private var whitelistLoaded = false
    @State private var sampleText = "请帮我检查这段配置：\nOPENAI_API_KEY=sk-proj-demo1234567890abcdefghijklmnop\n联系邮箱：jenico@example.com，手机：13800138000"

    private var enabledCategoryCount: Int {
        PrivacyCategory.allCases.filter { $0 != .custom && model.config.privacy.categories.contains($0) }.count
    }

    private var builtInCategories: [PrivacyCategory] {
        PrivacyCategory.allCases.filter { $0 != .custom }
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "隐私保护", subtitle: "请求离开本机前完成敏感内容检测。可按需提醒、拦截或脱敏，并在模型响应中自动还原占位符。")

                heroCard
                modeSection

                HStack(alignment: .top, spacing: 16) {
                    categoriesCard
                    VStack(spacing: 16) {
                        customRulesCard
                        whitelistCard
                        restoreCard
                    }
                    .frame(width: 366)
                }

                testBenchCard
                AppPageFooter()
            }
            .padding(.horizontal, 34)
            .padding(.top, 38)
            .padding(.bottom, 32)
        }
        .background(JNTheme.paper)
        .onAppear {
            if !whitelistLoaded {
                whitelistText = model.config.privacy.whitelist.joined(separator: "\n")
                whitelistLoaded = true
            }
        }
    }

    // MARK: Hero

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(model.config.privacy.enabled ? JNTheme.terracottaSoft : JNTheme.paperSecondary)
                    Image(systemName: model.config.privacy.enabled ? "lock.shield.fill" : "lock.open")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(model.config.privacy.enabled ? JNTheme.terracottaDeep : JNTheme.inkSecondary)
                }
                .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(model.config.privacy.enabled ? "隐私保护已开启" : "隐私保护已关闭")
                            .font(JNFont.display(21, weight: .medium))
                            .foregroundStyle(JNTheme.ink)
                        Pill(text: model.config.privacy.mode.displayName, color: JNTheme.terracottaDeep, background: JNTheme.terracottaSoft, symbol: model.config.privacy.mode.symbolName)
                    }
                    Text("当前启用 \(enabledCategoryCount) 个内置检测类别与 \(model.config.privacy.customRules.filter { $0.enabled }.count) 条自定义规则，所有检测均在本机完成。")
                        .font(JNFont.sans(12.5))
                        .foregroundStyle(JNTheme.inkSecondary)
                }
                Spacer(minLength: 12)
                Toggle("", isOn: privacyBinding(\.enabled))
                    .labelsHidden()
                    .toggleStyle(JNToggleStyle())
                    .tint(JNTheme.terracotta)
                    .scaleEffect(1.08)
            }
            if !model.config.privacy.enabled {
                InlineNotice(text: "隐私保护关闭后，请求内容将原样发送给上游模型，敏感密钥与个人信息不会被检测或脱敏。", symbol: "exclamationmark.triangle", color: JNTheme.warning, background: JNTheme.warningSoft)
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Mode

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "处理方式", subtitle: "检测到敏感内容时网关如何响应", symbol: "slider.horizontal.3")
            HStack(spacing: 12) {
                ForEach(PrivacyMode.allCases) { mode in
                    ModeCard(mode: mode, selected: model.config.privacy.mode == mode) {
                        var updated = model.config
                        updated.privacy.mode = mode
                        model.config = updated
                        model.persistConfig()
                    }
                }
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Categories

    private var categoriesCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "检测类别", subtitle: "选择需要识别的敏感内容类型", symbol: "checklist") {
                AnyView(
                    Text("\(enabledCategoryCount) / \(builtInCategories.count) 已启用")
                        .font(JNFont.mono(10.5, weight: .medium))
                        .foregroundStyle(JNTheme.inkSecondary)
                )
            }
            VStack(spacing: 0) {
                ForEach(Array(builtInCategories.enumerated()), id: \.element.id) { index, category in
                    HStack(alignment: .center, spacing: 11) {
                        IconTile(symbol: category.symbolName, color: categoryColor(category), background: categoryColor(category).opacity(0.12), size: 32)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.displayName).font(JNFont.sans(13, weight: .semibold)).foregroundStyle(JNTheme.ink)
                            Text(category.detail)
                                .font(JNFont.sans(11.5))
                                .foregroundStyle(JNTheme.inkSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 10)
                        Toggle("", isOn: categoryBinding(category))
                            .labelsHidden()
                            .toggleStyle(JNToggleStyle())
                            .tint(JNTheme.terracotta)
                            .controlSize(.small)
                    }
                    .padding(.vertical, 11)
                    if index < builtInCategories.count - 1 {
                        Rectangle().fill(JNTheme.hairline).frame(height: 1)
                    }
                }
            }
            Text("关闭某个类别后，对应内容不会再被检测、记录或脱敏。")
                .font(JNFont.sans(11))
                .foregroundStyle(JNTheme.inkTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Custom rules

    private var customRulesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CardTitle(title: "自定义规则", subtitle: "使用正则表达式识别业务敏感信息", symbol: "curlybraces")
            VStack(spacing: 7) {
                TextField("规则名称，例如：内部工单号", text: $ruleName)
                    .jnInput()
                TextField("正则表达式，例如：TICKET-\\d{6}", text: $rulePattern)
                    .jnInput()
                    .font(JNFont.mono(12))
                    .onSubmit { addCustomRule() }
                Button {
                    addCustomRule()
                } label: {
                    Label("添加规则", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle(fullWidth: true, compact: true))
                .disabled(rulePattern.trimmed.isEmpty)
                .opacity(rulePattern.trimmed.isEmpty ? 0.45 : 1)
            }
            if model.config.privacy.customRules.isEmpty {
                Text("还没有自定义规则。添加后会替换为 [[JNR_CUSTOM_n]] 占位符，并在响应中还原。")
                    .font(JNFont.sans(11.5))
                    .foregroundStyle(JNTheme.inkTertiary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 7) {
                    ForEach(model.config.privacy.customRules) { rule in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rule.name).font(JNFont.sans(12, weight: .semibold)).foregroundStyle(JNTheme.ink).lineLimit(1)
                                Text(rule.pattern).font(JNFont.mono(10)).foregroundStyle(JNTheme.inkTertiary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            Toggle("", isOn: Binding(get: { rule.enabled }, set: { setCustomRuleEnabled(rule.id, $0) }))
                                .labelsHidden()
                                .toggleStyle(JNToggleStyle())
                                .tint(JNTheme.terracotta)
                                .controlSize(.mini)
                            Button {
                                deleteCustomRule(rule.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .buttonStyle(IconButtonStyle(destructive: true))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(JNTheme.card))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(JNTheme.hairline, lineWidth: 1))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 16, radius: 16, fill: JNTheme.cardMuted)
    }

    // MARK: Whitelist

    private var whitelistCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            CardTitle(title: "白名单", subtitle: "命中的内容将保持原样", symbol: "checkmark.seal")
            TextEditor(text: $whitelistText)
                .jnTextArea(minHeight: 74)
                .font(JNFont.mono(11.5))
            Text("每行一项，可填写邮箱域名（jnqj.net 或 @jnqj.net）、完整邮箱地址或任意完全匹配的字符串。")
                .font(JNFont.sans(10.5))
                .foregroundStyle(JNTheme.inkTertiary)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("\(parsedWhitelist().count) 项")
                    .font(JNFont.mono(10))
                    .foregroundStyle(JNTheme.inkTertiary)
                Spacer()
                Button("保存白名单") { saveWhitelist() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 16, radius: 16, fill: JNTheme.cardMuted)
    }

    // MARK: Restore

    private var restoreCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            SettingsToggleRow(
                title: "响应中还原占位符",
                description: "上游返回的占位符会在本机还原为原始内容，模型服务只能看到脱敏后的文本。",
                isOn: privacyBinding(\.restorePlaceholders)
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .paperCard(padding: 16, radius: 16, fill: JNTheme.cardMuted)
    }

    // MARK: Test bench

    private var testBenchCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            CardTitle(title: "脱敏试验台", subtitle: "在本地测试当前规则，不会发送任何网络请求，也不会写入请求日志。", symbol: "flask") {
                AnyView(
                    Button("填入示例") { sampleText = "请帮我检查这段配置：\nOPENAI_API_KEY=sk-proj-demo1234567890abcdefghijklmnop\n联系邮箱：junior@example.com，手机：13800138000" }
                        .buttonStyle(GhostButtonStyle())
                )
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("输入文本").font(JNFont.sans(11.5, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                    TextEditor(text: $sampleText)
                        .jnTextArea(minHeight: 130)
                        .font(JNFont.mono(11.5))
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("脱敏结果预览").font(JNFont.sans(11.5, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                    ScrollView(.vertical, showsIndicators: false) {
                        Text(scanPreview().redacted.isEmpty ? "（无内容）" : scanPreview().redacted)
                            .font(JNFont.mono(11.5))
                            .foregroundStyle(JNTheme.ink)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .frame(minHeight: 130, maxHeight: 130, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.code))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
                }
            }
            let hits = scanPreview().findings
            if !model.config.privacy.enabled {
                InlineNotice(text: "隐私保护当前已关闭，试验台不会进行任何检测。", symbol: "lock.open", color: JNTheme.warning, background: JNTheme.warningSoft)
            } else if hits.isEmpty {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(JNTheme.success)
                    Text("未命中当前启用的检测规则").font(JNFont.sans(12, weight: .medium)).foregroundStyle(JNTheme.inkSecondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("命中 \(hits.count) 处敏感内容").font(JNFont.sans(12, weight: .semibold)).foregroundStyle(JNTheme.ink)
                        Pill(text: "当前模式：\(model.config.privacy.mode.displayName)", color: JNTheme.terracottaDeep, background: JNTheme.terracottaSoft)
                    }
                    HStack(spacing: 7) {
                        ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in
                            HStack(spacing: 4) {
                                Image(systemName: hit.category.symbolName).font(.system(size: 9.5))
                                Text("\(hit.category.displayName) → \(hit.placeholder)").font(JNFont.mono(10))
                            }
                            .foregroundStyle(JNTheme.terracottaDeep)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(JNTheme.terracottaSoft))
                        }
                    }
                }
            }
        }
        .paperCard(padding: 18, radius: 16)
    }

    // MARK: Helpers

    private func privacyBinding<T>(_ keyPath: WritableKeyPath<PrivacySettings, T>) -> Binding<T> {
        Binding(
            get: { model.config.privacy[keyPath: keyPath] },
            set: { newValue in
                var updated = model.config
                updated.privacy[keyPath: keyPath] = newValue
                model.config = updated
                model.persistConfig()
            }
        )
    }

    private func categoryBinding(_ category: PrivacyCategory) -> Binding<Bool> {
        Binding(
            get: { model.config.privacy.categories.contains(category) },
            set: { newValue in
                var updated = model.config
                if newValue { updated.privacy.categories.insert(category) } else { updated.privacy.categories.remove(category) }
                model.config = updated
                model.persistConfig()
            }
        )
    }

    private func categoryColor(_ category: PrivacyCategory) -> Color {
        switch category {
        case .secrets: return JNTheme.terracottaDeep
        case .privateKey: return JNTheme.danger
        case .email: return JNTheme.info
        case .phone: return JNTheme.brass
        case .idCard: return JNTheme.success
        case .custom: return JNTheme.terracotta
        }
    }

    private func addCustomRule() {
        let name = ruleName.trimmed.isEmpty ? "自定义规则" : ruleName.trimmed
        let pattern = rulePattern.trimmed
        guard !pattern.isEmpty else {
            model.showToast("请输入正则表达式", style: .error)
            return
        }
        do {
            _ = try NSRegularExpression(pattern: pattern)
        } catch {
            model.showToast("正则表达式无效：\(error.localizedDescription)", style: .error)
            return
        }
        var updated = model.config
        updated.privacy.customRules.append(CustomPrivacyRule(name: name, pattern: pattern))
        updated.privacy.categories.insert(.custom)
        model.config = updated
        model.persistConfig()
        ruleName = ""
        rulePattern = ""
        model.showToast("已添加自定义规则「\(name)」")
    }

    private func setCustomRuleEnabled(_ id: UUID, _ enabled: Bool) {
        var updated = model.config
        guard let index = updated.privacy.customRules.firstIndex(where: { $0.id == id }) else { return }
        updated.privacy.customRules[index].enabled = enabled
        if enabled { updated.privacy.categories.insert(.custom) }
        model.config = updated
        model.persistConfig()
    }

    private func deleteCustomRule(_ id: UUID) {
        var updated = model.config
        updated.privacy.customRules.removeAll { $0.id == id }
        model.config = updated
        model.persistConfig()
    }

    private func parsedWhitelist() -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for line in whitelistText.components(separatedBy: .newlines) {
            let value = line.trimmed
            if value.isEmpty || seen.contains(value) { continue }
            seen.insert(value)
            result.append(value)
        }
        return result
    }

    private func saveWhitelist() {
        let entries = parsedWhitelist()
        var updated = model.config
        updated.privacy.whitelist = entries
        model.config = updated
        model.persistConfig()
        whitelistText = entries.joined(separator: "\n")
        model.showToast("白名单已保存（\(entries.count) 项）")
    }

    private func scanPreview() -> PrivacyScanResult {
        var mapping: [String: String] = [:]
        return PrivacyEngine().scan(sampleText, settings: model.config.privacy, mapping: &mapping)
    }
}

private struct ModeCard: View {
    let mode: PrivacyMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    IconTile(symbol: mode.symbolName, color: selected ? JNTheme.terracottaDeep : JNTheme.inkSecondary, background: selected ? JNTheme.terracottaSoft : JNTheme.paperSecondary, size: 32)
                    Spacer()
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? JNTheme.terracotta : JNTheme.hairlineStrong)
                }
                Text(mode.displayName).font(JNFont.sans(13.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                Text(mode.detail)
                    .font(JNFont.sans(11.5))
                    .foregroundStyle(JNTheme.inkSecondary)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? JNTheme.terracottaSoft.opacity(0.35) : JNTheme.cardMuted))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? JNTheme.terracotta.opacity(0.55) : JNTheme.hairline, lineWidth: selected ? 1.4 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

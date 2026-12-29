import SwiftUI
import AppKit
import JNCore

private enum LoginMethod: Hashable {
    case jnqj
    case email
}

struct LoginView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                LoginArtPanel()
                    .frame(width: max(440, min(geometry.size.width * 0.455, 620)))
                LoginFormPanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(JNTheme.paper.ignoresSafeArea())
    }
}

// MARK: - Left editorial panel

private struct LoginArtPanel: View {
    var body: some View {
        ZStack {
            JNTheme.artPanel
            LinearGradient(colors: [Color(hex: 0x2B2119).opacity(0.72), Color.clear, Color(hex: 0x15120F).opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RouteArtwork().opacity(0.9)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 11) {
                    BrandLogo(size: 38)
                        .padding(5)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0xFAF6EE).opacity(0.08)))
                    Text("JN-Router").font(JNFont.display(22, weight: .medium)).foregroundStyle(JNTheme.artInk)
                    Pill(text: "MACOS", color: JNTheme.artBrass, background: Color.white.opacity(0.07))
                    Spacer()
                }
                Spacer(minLength: 26)
                Eyebrow(text: "Local Privacy Gateway", color: JNTheme.artAccent)
                    .padding(.bottom, 16)
                Text("把每一次推理，\n交给正确的路径。")
                    .font(JNFont.display(43, weight: .regular))
                    .tracking(-0.7)
                    .lineSpacing(5)
                    .foregroundStyle(JNTheme.artInk)
                    .fixedSize(horizontal: false, vertical: true)
                Text("在请求离开你的 Mac 之前，先完成隐私检测、脱敏与模型路由。密钥只留在本机，敏感内容不会轻易抵达上游。")
                    .font(JNFont.sans(14.5))
                    .lineSpacing(6)
                    .foregroundStyle(JNTheme.artMuted)
                    .frame(maxWidth: 420, alignment: .leading)
                    .padding(.top, 20)
                VStack(alignment: .leading, spacing: 18) {
                    ArtFeatureRow(symbol: "lock.shield", title: "本地隐私保护", detail: "密钥、邮箱、手机号与私钥在发出前完成检测、拦截或脱敏")
                    ArtFeatureRow(symbol: "arrow.triangle.branch", title: "多协议模型路由", detail: "Chat / Responses / Messages / Gemini 统一接入，模型名重定向")
                    ArtFeatureRow(symbol: "bolt.horizontal.circle", title: "故障自动切换", detail: "按优先级选择提供商，失败重试并自动切换，会话保持粘性")
                }
                .padding(.top, 36)
                Spacer(minLength: 26)
                VStack(alignment: .leading, spacing: 12) {
                    Rectangle().fill(JNTheme.artLine).frame(height: 1)
                    HStack(alignment: .top) {
                        Text("“好的基础设施应当安静地工作，只有在你需要时才被看见。”")
                            .font(JNFont.display(14.5))
                            .italic()
                            .foregroundStyle(JNTheme.artMuted)
                            .lineSpacing(3)
                        Spacer(minLength: 10)
                        Text("v\(JNVersion.current)")
                            .font(JNFont.mono(11))
                            .foregroundStyle(Color(hex: 0x807666))
                    }
                }
            }
            .padding(.horizontal, 46)
            .padding(.top, 44)
            .padding(.bottom, 34)
        }
        .clipped()
    }
}

private struct ArtFeatureRow: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.065))
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(JNTheme.artAccent)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(JNFont.sans(13.5, weight: .semibold)).foregroundStyle(JNTheme.artInk)
                Text(detail).font(JNFont.sans(12.5)).foregroundStyle(JNTheme.artMuted).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct RouteArtwork: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let points: [(CGFloat, CGFloat)] = [
                (w * 0.86, h * 0.10), (w * 0.74, h * 0.27), (w * 0.92, h * 0.43), (w * 0.78, h * 0.61), (w * 0.90, h * 0.83)
            ]
            var path = Path()
            path.move(to: CGPoint(x: w * 1.02, y: h * -0.02))
            path.addCurve(to: CGPoint(x: points[0].0, y: points[0].1), control1: CGPoint(x: w * 0.93, y: h * 0.02), control2: CGPoint(x: w * 0.9, y: h * 0.05))
            path.addCurve(to: CGPoint(x: points[1].0, y: points[1].1), control1: CGPoint(x: w * 0.82, y: h * 0.16), control2: CGPoint(x: w * 0.7, y: h * 0.2))
            path.addCurve(to: CGPoint(x: points[2].0, y: points[2].1), control1: CGPoint(x: w * 0.77, y: h * 0.34), control2: CGPoint(x: w * 0.93, y: h * 0.37))
            path.addCurve(to: CGPoint(x: points[3].0, y: points[3].1), control1: CGPoint(x: w * 0.9, y: h * 0.5), control2: CGPoint(x: w * 0.76, y: h * 0.56))
            path.addCurve(to: CGPoint(x: points[4].0, y: points[4].1), control1: CGPoint(x: w * 0.82, y: h * 0.7), control2: CGPoint(x: w * 0.92, y: h * 0.76))
            path.addCurve(to: CGPoint(x: w * 0.56, y: h * 1.04), control1: CGPoint(x: w * 0.88, y: h * 0.91), control2: CGPoint(x: w * 0.75, y: h * 0.99))
            context.stroke(path, with: .color(Color.white.opacity(0.055)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            var path2 = Path()
            path2.move(to: CGPoint(x: w * 1.02, y: h * 0.30))
            path2.addCurve(to: CGPoint(x: w * 0.62, y: h * 0.52), control1: CGPoint(x: w * 0.86, y: h * 0.31), control2: CGPoint(x: w * 0.74, y: h * 0.40))
            path2.addCurve(to: CGPoint(x: w * 0.7, y: h * 0.76), control1: CGPoint(x: w * 0.52, y: h * 0.62), control2: CGPoint(x: w * 0.55, y: h * 0.72))
            context.stroke(path2, with: .color(Color.white.opacity(0.035)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            for (index, p) in points.enumerated() {
                let r: CGFloat = index == 2 ? 4.5 : 3
                let rect = CGRect(x: p.0 - r, y: p.1 - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: rect), with: .color(index == 2 ? JNTheme.artAccent.opacity(0.7) : JNTheme.artBrass.opacity(0.55)))
            }
            let glow = CGRect(x: w * 0.72, y: h * 0.05, width: w * 0.55, height: w * 0.55)
            context.fill(Path(ellipseIn: glow), with: .radialGradient(Gradient(colors: [Color(hex: 0xD27352).opacity(0.13), .clear]), center: CGPoint(x: glow.midX, y: glow.midY), startRadius: 0, endRadius: w * 0.3))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Right login form

private struct LoginFormPanel: View {
    @EnvironmentObject var model: AppModel
    @State private var method: LoginMethod = .email
    @State private var email = ""
    @State private var code = ""
    @State private var countdown = 0

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    model.openExternal("https://router.jnqj.net")
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "globe").font(.system(size: 11, weight: .medium))
                        Text("router.jnqj.net").font(JNFont.mono(11))
                    }
                    .foregroundStyle(JNTheme.inkTertiary)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 46)
            .padding(.trailing, 42)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    Eyebrow(text: "Secure Access")
                    Text("登录 JN-Router")
                        .font(JNFont.display(35, weight: .regular))
                        .tracking(-0.6)
                        .foregroundStyle(JNTheme.ink)
                        .padding(.top, 12)
                    Text("使用金牛 ID 或邮箱验证码完成身份验证后，方可启用本地网关。")
                        .font(JNFont.sans(14))
                        .lineSpacing(4)
                        .foregroundStyle(JNTheme.inkSecondary)
                        .padding(.top, 10)

                    if let notice = model.authNotice {
                        InlineNotice(text: notice, symbol: "lock.rotation", color: JNTheme.warning, background: JNTheme.warningSoft)
                            .padding(.top, 20)
                    }
                    if let error = model.authError {
                        ErrorBanner(message: error).padding(.top, 18)
                    }

                    JNPillTabs(items: [
                        JNTabItem(value: LoginMethod.jnqj, title: "金牛 ID", symbol: "person.badge.key"),
                        JNTabItem(value: LoginMethod.email, title: "邮箱验证码", symbol: "envelope")
                    ], selection: $method)
                    .padding(.top, 26)

                    Group {
                        switch method {
                        case .jnqj:
                            JNQJLoginSection()
                        case .email:
                            EmailLoginSection(email: $email, code: $code, countdown: $countdown)
                        }
                    }
                    .padding(.top, 22)

                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "lock").font(.system(size: 10, weight: .medium)).foregroundStyle(JNTheme.inkTertiary).padding(.top, 2)
                        Text("登录会话保存在本机钥匙串；上游 API 密钥与请求内容不会上传到登录服务。")
                            .font(JNFont.sans(11.5))
                            .foregroundStyle(JNTheme.inkTertiary)
                            .lineSpacing(3)
                    }
                    .padding(.top, 26)
                }
                .frame(maxWidth: 420, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 34)
                .padding(.top, 42)
                .padding(.bottom, 28)
            }

            VStack(spacing: 5) {
                Text("©️ 金牛论坛®️ 版权所有。 | ©️ JNQJ.net All Right.")
                    .font(JNFont.sans(11))
                    .foregroundStyle(JNTheme.inkTertiary)
                HStack(spacing: 8) {
                    Text("联系邮箱：Jenico@vip.qq.com")
                    Text("·")
                    Link("备案号：粤ICP备20023262号", destination: URL(string: "https://beian.miit.gov.cn")!)
                        .foregroundStyle(JNTheme.inkTertiary)
                }
                .font(JNFont.sans(11))
                .foregroundStyle(JNTheme.inkTertiary)
            }
            .padding(.bottom, 24)
            .padding(.top, 6)
        }
        .onReceive(timer) { _ in
            if countdown > 0 { countdown -= 1 }
        }
    }
}

private struct JNQJLoginSection: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous).fill(JNTheme.artPanel)
                    BrandLogo(size: 42)
                }
                .frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text("金牛 ID 统一身份认证").font(JNFont.sans(14.5, weight: .semibold)).foregroundStyle(JNTheme.ink)
                    Text("通过 id.jnqj.net 的 OAuth 2.0 + PKCE 授权。JN-Router 不会接触你的金牛 ID 密码。")
                        .font(JNFont.sans(12.5))
                        .lineSpacing(3)
                        .foregroundStyle(JNTheme.inkSecondary)
                }
            }
            .paperCard(padding: 16, radius: 14, fill: JNTheme.cardMuted)

            if model.jnqjWaiting {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text("已打开浏览器，请在金牛 ID 页面完成授权…").font(JNFont.sans(13, weight: .medium)).foregroundStyle(JNTheme.ink)
                    }
                    Text("回调地址：http://127.0.0.1:\(JNVersion.oauthCallbackPort)/callback · 授权完成后将自动返回此窗口。")
                        .font(JNFont.mono(10.5))
                        .foregroundStyle(JNTheme.inkTertiary)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(JNTheme.terracottaSoft))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(JNTheme.terracotta.opacity(0.22), lineWidth: 1))

                Button("取消登录") { model.cancelJNQJLogin() }
                    .buttonStyle(SecondaryButtonStyle(fullWidth: true))
            } else {
                Button {
                    Task { await model.startJNQJLogin() }
                } label: {
                    HStack(spacing: 8) {
                        if model.authBusy && !model.jnqjWaiting {
                            ProgressView().controlSize(.small).tint(.white)
                        }
                        Text(model.authBusy ? "正在连接金牛 ID…" : "使用金牛 ID 授权登录")
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(PrimaryButtonStyle(fullWidth: true))
                .disabled(model.authBusy)
                .opacity(model.authBusy ? 0.6 : 1)
            }

            VStack(alignment: .leading, spacing: 9) {
                StepHint(number: "1", text: "点击按钮后，系统浏览器将打开发金牛 ID 授权页面")
                StepHint(number: "2", text: "登录金牛 ID 账号并确认授权 JN-Router")
                StepHint(number: "3", text: "浏览器自动回调本机，完成登录并开启网关")
            }
            .padding(.top, 2)
        }
    }
}

private struct StepHint: View {
    let number: String
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Text(number)
                .font(JNFont.mono(10, weight: .semibold))
                .foregroundStyle(JNTheme.terracottaDeep)
                .frame(width: 18, height: 18)
                .background(Circle().fill(JNTheme.terracottaSoft))
            Text(text).font(JNFont.sans(12.5)).foregroundStyle(JNTheme.inkSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct EmailLoginSection: View {
    @EnvironmentObject var model: AppModel
    @Binding var email: String
    @Binding var code: String
    @Binding var countdown: Int

    private var emailValid: Bool {
        let trimmed = email.trimmed
        return trimmed.contains("@") && trimmed.contains(".") && trimmed.count >= 5
    }

    private var canSend: Bool {
        emailValid && countdown == 0 && !model.authBusy
    }

    private var canSubmit: Bool {
        emailValid && code.trimmed.count == 6 && !model.authBusy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                FieldLabel(text: "邮箱地址")
                HStack(spacing: 8) {
                    Image(systemName: "envelope").font(.system(size: 12, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                    TextField("name@example.com", text: $email)
                        .textFieldStyle(.plain)
                        .font(JNFont.sans(13.5))
                        .foregroundStyle(JNTheme.ink)
                        .disabled(model.authBusy)
                        .onSubmit { sendCode() }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 7) {
                FieldLabel(text: "邮箱验证码", hint: "6 位数字 · 10 分钟内有效")
                HStack(spacing: 9) {
                    HStack(spacing: 8) {
                        Image(systemName: "number").font(.system(size: 12, weight: .medium)).foregroundStyle(JNTheme.inkTertiary)
                        TextField("输入验证码", text: $code)
                            .textFieldStyle(.plain)
                            .font(JNFont.mono(14, weight: .medium))
                            .foregroundStyle(JNTheme.ink)
                            .disabled(model.authBusy)
                            .onChange(of: code) { newValue in
                                let digits = newValue.filter { $0.isNumber }
                                if digits != newValue || digits.count > 6 { code = String(digits.prefix(6)) }
                            }
                            .onSubmit { submit() }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(JNTheme.input))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(JNTheme.hairlineStrong, lineWidth: 1))

                    Button {
                        sendCode()
                    } label: {
                        Text(countdown > 0 ? "重新发送 (\(countdown)s)" : (model.authBusy ? "发送中…" : "发送验证码"))
                            .lineLimit(1)
                            .frame(minWidth: 102)
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(!canSend)
                    .opacity(canSend ? 1 : 0.48)
                }
            }

            if let message = model.emailCodeMessage {
                InlineNotice(text: message, symbol: "checkmark.seal", color: JNTheme.success, background: JNTheme.successSoft)
            }

            Button {
                submit()
            } label: {
                HStack(spacing: 8) {
                    if model.authBusy { ProgressView().controlSize(.small).tint(.white) }
                    Text(model.authBusy ? "正在验证…" : "验证并进入")
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            .disabled(!canSubmit)
            .opacity(canSubmit ? 1 : 0.45)
            .padding(.top, 2)

            Text("验证码将发送至你的邮箱；首次登录会自动创建 JN-Router 账号。")
                .font(JNFont.sans(11.5))
                .foregroundStyle(JNTheme.inkTertiary)
        }
    }

    private func sendCode() {
        guard canSend else { return }
        Task {
            let ok = await model.requestEmailCode(email: email)
            if ok {
                countdown = 60
                code = ""
            }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        Task { _ = await model.loginWithEmail(email: email, code: code) }
    }
}

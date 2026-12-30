# JN-Router

> 把每一次推理，交给正确的路径。

JN-Router 是一款为 macOS 打造的本地 AI 网关路由器：统一接入 OpenAI Chat、OpenAI Responses、Anthropic Messages 与 Google Gemini，在请求离开你的 Mac 之前完成隐私检测、脱敏与模型路由，并通过 GitHub Releases 实现全自动 OTA 升级。

官网：[https://router.jnqj.net](https://router.jnqj.net) · 发布页：[GitHub Releases](https://github.com/JenicoLHJ/JN-Router/releases)

## 功能特性

- **本地隐私网关**：密钥与令牌、PEM 私钥、邮箱、手机号、身份证号与自定义正则六类检测；支持提醒、拦截、脱敏三种模式；脱敏占位符在响应返回时本地还原（含流式 SSE 与跨增量拆分的占位符）。
- **统一协议接入**：本地网关提供 `/v1/chat/completions`、`/v1/responses`、`/v1/messages`、`/v1beta/models/{model}:generateContent` 与 `/v1/models`、`/health`，支持跨协议请求/响应/流式翻译与工具调用。
- **模型路由与高可用**：模型重定向（精确/通配符）、提供商优先级、同协议亲和、会话粘性、失败重试与自动切换，所有尝试均写入请求档案。
- **访问令牌**：令牌明文只在创建时展示一次，仅保存哈希；可设置有效期、撤销或删除；上游请求绝不透传调用方令牌，也不会注入 JN-Router 品牌头。
- **登录门禁**：必须通过金牛 ID 授权（OAuth 2.0 + PKCE）或邮箱验证码（6 位数字，10 分钟有效，限流与尝试次数保护）登录后，本地网关才会启动。
- **macOS 原生体验**：SwiftUI + AppKit 原生应用，暖白纸感、墨黑文字、陶土橙强调色、衬线标题与发丝线的编辑风格界面；密钥与会话保存在钥匙串，请求日志保存在本地 SQLite。
- **全自动 OTA**：应用以 60 秒心跳持续监听 GitHub 版本更新状态（连续失败自动退避），通过 GitHub Releases 读取 `ota.json`，校验大小、SHA-256、Bundle ID、版本与签名后自动替换应用并重启；每次发布同时上传安装包与完整源码备份。

## 截图

> 官网 `website/assets/screenshots/` 中的截图由应用真实运行生成（通过 `scripts/screenshot.sh` 可重新生成）。

## 仓库结构

| 路径 | 说明 |
| --- | --- |
| `Sources/JNCore/` | 核心库：配置与钥匙串、隐私引擎、协议翻译、流式转换、网关、SQLite、认证、OTA |
| `Sources/JNRouterApp/` | SwiftUI macOS 应用（登录、工作台、请求、提供商、路由、隐私、令牌、更新、设置） |
| `Tests/JNCoreTests/` `Tests/JNSelfTest/` | 无 XCTest 依赖的自研自测套件（22 项，含真实 HTTP 网关端到端测试） |
| `branding/` | 金牛 + 路由网关 Logo 与应用图标源文件、导出产物 |
| `website/` | 官网静态页面与 PHP 认证后端（金牛 ID / 邮箱验证码）、MySQL 结构 |
| `scripts/` | 打包（ad-hoc 签名、ZIP/DMG、OTA 清单、源码归档）与截图脚本 |
| `.github/workflows/` | CI 与 Release/OTA 自动发布工作流 |
| `release-notes/` | 各版本发布说明（写入 Release 与 `ota.json`） |

## 本地构建与测试

要求：macOS 13.4+、Swift 5.9+（Xcode 或 Command Line Tools）。

```bash
# 构建应用（产物为 .build/debug/JN-Router 可执行文件）
swift build

# 运行全部 22 项自测（单元 + 协议翻译 + 网关端到端）
swift run JNSelfTest
```

应用在未登录时不会启动网关。本地调试时可通过环境变量隔离数据与认证服务：

```bash
JN_ROUTER_HOME=/tmp/jnrouter-dev \
JN_ROUTER_KEYCHAIN_SERVICE=net.jnqj.router.dev \
JN_ROUTER_AUTH_BASE=https://router.jnqj.net \
JN_ROUTER_PORT=8317 \
.build/debug/JN-Router
```

## 发布新版本

每次发布都会通过 GitHub Actions 自动构建、自测、打包并发布到 GitHub Releases，同时推送 OTA 升级。

1. 更新 `Sources/JNCore/Models.swift` 中的 `JNVersion.current`（版本号）与 `JNVersion.build`（构建号）。
2. 在 `release-notes/<version>.md` 编写发布说明（可选，会写入 Release 与 `ota.json`）。
3. 提交并打标签推送：

   ```bash
   git tag v1.0.0
   git push origin main --tags
   ```

4. 工作流 `.github/workflows/release.yml` 会：
   - 运行 `swift build` 与 `swift run JNSelfTest`；
   - 运行 `scripts/package_app.sh` 生成通用架构（arm64 + x86_64）`JN-Router.app`、`.zip`、`.dmg`、`.sha256`、`ota.json`、`checksums.txt`，并用 `git archive` 生成源码备份；
   - 创建/更新 GitHub Release（标记为 Latest）并上传全部产物，包括 `ota.json` 与源码归档。

也可以在 GitHub Actions 页面手动触发 `Release & OTA`（`workflow_dispatch`），版本号同样取自 `Models.swift`。

> 应用内的 `UpdateService` 会优先请求 `https://github.com/JenicoLHJ/JN-Router/releases/latest/download/ota.json`，失败时回退到 GitHub Releases API 或 `.zip.sha256` 推导清单。

本地打包验证（不提交）：

```bash
JN_SKIP_CLEAN_CHECK=1 ./scripts/package_app.sh
```

当前版本采用 ad-hoc 签名（无 Apple Developer ID），应用包内已包含签名校验流程；用户首次打开需右键选择「打开」。自动更新会移除新版本的隔离属性。

## 官网与认证后端部署

官网与 PHP 认证后端位于 `website/`，部署说明与接口约定见 [`website/README.md`](website/README.md) 与 [`website/api/README.md`](website/api/README.md)。

安全要求：

- `website/api/config.php` 保存数据库密码、金牛 ID Client Secret、金牛邮箱 API Key 与验证码 pepper，**已被 `.gitignore` 忽略，严禁提交**。模板见 `website/api/config.example.php`。
- 服务端只负责登录认证（金牛 ID OAuth 2.0 + PKCE、邮箱验证码）与会话管理；应用的本机上游密钥、访问令牌与请求内容不会上传。
- 生产环境请确保 `/api/config.php`、`/api/lib/`、`/api/schema.sql` 无法被直接访问，并启用 HTTPS。

## 设计说明

- 品牌标识融合金牛（牛首）与路由网关（中枢节点、拱形网关）元素，见 `branding/jn-router-logo.svg` 与 `branding/jn-router-appicon.svg`。
- Apple Silicon 与 Intel 通用二进制由 GitHub Actions 的 Xcode 工具链通过 `swift build --arch arm64 --arch x86_64` 构建；本机仅有 Command Line Tools 时自动构建当前架构。
- 隐私占位符格式为 `[[JNR_<TAG>_<n>]]`，日志中仅记录类别、规则名与占位符，不记录敏感明文。

## 许可

本项目基于 [Apache License 2.0](LICENSE) 开源。

---

©️ 金牛论坛®️ 版权所有。 | ©️ JNQJ.net All Right.
联系邮箱：Jenico@vip.qq.com
备案号：粤ICP备20023262号

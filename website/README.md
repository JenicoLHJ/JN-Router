# JN-Router 官网与认证服务（router.jnqj.net）

`website/` 目录即 `https://router.jnqj.net` 的站点根目录。

## 页面

| 文件 | 说明 |
| --- | --- |
| `index.html` | 首页：黄金比例英雄区、特性、隐私网关、工作方式、OTA 与截图 |
| `download.html` | 下载页：优先读取 `api/version.php`（60 秒服务端心跳缓存），回退 GitHub Releases API |
| `docs.html` | 文档：快速上手、隐私网关、协议端点表、OTA、FAQ |
| `login.html` | 登录页：金牛 ID（OAuth 2.0 + PKCE S256）或邮箱验证码 |
| `callback.html` | 金牛 ID 授权回调页：校验 state、用授权码换会话 |
| `console.html` | 登录后控制台（门禁页）：账户信息 + 60 秒 OTA 心跳监控环 |
| `privacy.html` / `terms.html` | 隐私政策与服务条款 |
| `assets/` | 样式、脚本、品牌资源与截图 |
| `api/` | PHP 认证后端（详见 `api/README.md`） |

## 12 国语言（默认英语）

- 引擎：`assets/js/i18n.js`；字典：`assets/js/i18n/<code>.js`（按语言动态加载，英语内建回退）。
- 语言：English（默认）、简体中文、繁體中文、日本語、한국어、Español、Français、Deutsch、Português、Русский、العربية（RTL）、Italiano。
- 所有可见文本均由 `data-i18n*` 属性驱动；切换语言时整页彻底替换，无混排。
- 语言选择持久化在 `localStorage.jn_locale`；`<head>` 内联脚本在首帧前设置 `lang`/`dir`。
- 质量门禁：`python3 tools/check_i18n.py` 校验 12 份字典键完全对齐，并扫描各语言脚本纯净度（非中语言不得含 CJK/假名/谚文；zh-TW 不得含简体字；ja 不得含简体字；ko 仅谚文）。页脚法定文本（`footer.legal_*`）为各语言统一的固定字符串，豁免扫描。

## 登录门禁

- 金牛 ID：`https://id.jnqj.net/oauth/authorize`（OAuth 2.0 + PKCE S256，前端生成 verifier/state，回调 `callback.html` 动态携带当前 origin 含端口）。
- 邮箱验证码：`api/auth/send-code.php` → 金牛邮箱 API（mail.jnqj.net）发信 → `api/auth/verify-code.php` 验证（HMAC 哈希、限流、10 分钟有效、一次性）。
- 会话：Bearer Token 存 `localStorage.jn_router_session`；`console.html` 带 `data-auth-required` 门禁，未登录跳转登录页。
- 回调白名单：金牛 ID 控制台需添加域名白名单 `router.jnqj.net`（桌面应用本地回调 `127.0.0.1:10008` 加入 IP 白名单）；服务端 `config.php` 的 `allowed_redirect_uris` 需包含 `https://router.jnqj.net/callback.html` 与 `http://127.0.0.1:10008/callback`。

## OTA 心跳

- `api/version.php`：服务端每 60 秒缓存一次 GitHub 最新 Release 的 `ota.json`（`version_cache` 表），GitHub 不可达时返回过期缓存（`stale: true`）。
- 应用端 60 秒心跳直连 `releases/latest/download/ota.json`（不占 GitHub API 限额），连续失败指数退避（上限 10 分钟）。
- 控制台以 60 秒倒计时环实时展示心跳状态。

## 部署清单

1. 将 `website/` 内所有文件上传到 `router.jnqj.net` 的 Web 根目录（FTP 根即 Web 根）。可用 `scripts/deploy_website.py`（凭据走环境变量，见脚本头部说明）。
2. 为 `/api/` 配置 PHP 8.0+（需要 `pdo_mysql`、`curl`、`openssl`、`mbstring`）。**上传 `api/config.php` 前务必确认 PHP 被执行而非被当作源码下载**（部署脚本自带探针）。
3. 按 `api/README.md` 创建数据库表（`api/schema.sql`，含 `version_cache`）并生成 `api/config.php`（模板 `config.example.php`；已被 `.gitignore` 排除，严禁提交）。
4. 金牛 ID 控制台回调白名单：域名 `router.jnqj.net`；IP `127.0.0.1:10008`。

### nginx 参考配置

```nginx
server {
    listen 443 ssl http2;
    server_name router.jnqj.net;

    root /var/www/router.jnqj.net;
    index index.html;

    # 禁止直接访问敏感文件与内部库
    location ~ ^/api/(config\.php|config\.local\.php|schema\.sql|README\.md)$ { return 404; }
    location ^~ /api/lib/ { return 404; }

    location / {
        try_files $uri $uri/ =404;
    }

    location ~ ^/api/.*\.php$ {
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_pass unix:/run/php/php8.2-fpm.sock;
    }

    location ~* \.(css|js|png|svg|icns|ico|woff2?)$ {
        expires 7d;
        add_header Cache-Control "public";
    }
}
```

## 上线前检查

- `https://router.jnqj.net/api/health.php` 返回 `database: ok`。
- `https://router.jnqj.net/api/version.php` 返回最新版本号（`data.version`）。
- `https://router.jnqj.net/api/auth/config.php` 返回 `jnqj_enabled` / `email_enabled` 为 `true`。
- 直接访问 `/api/config.php`、`/api/lib/bootstrap.php` 不泄露任何凭据（PHP 执行时无输出；若被当源码返回必须立即修复）。
- 登录页两种方式的错误提示均随语言切换。
- GitHub 最新 Release 包含 `ota.json`、`JN-Router-<version>.zip`（及 `.sha256`）、`.dmg`（及 `.sha256`）与源码归档。

所有页面底部统一展示：

```
©️ 金牛论坛®️ 版权所有。 | ©️ JNQJ.net All Right.
联系邮箱：Jenico@vip.qq.com
备案号：粤ICP备20023262号（链接至 https://beian.miit.gov.cn）
```

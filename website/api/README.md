# JN-Router 认证服务（PHP）

`website/api/` 为 JN-Router macOS 应用提供登录认证接口（金牛 ID OAuth 2.0 + PKCE、邮箱验证码）与会话管理。它不会接触你的上游 API 密钥或 AI 请求内容。

## 目录

| 文件 | 说明 |
| --- | --- |
| `config.example.php` | 配置模板；复制为 `config.php` 后填写真实凭据（已被忽略，不会提交） |
| `schema.sql` | MySQL 数据表结构 |
| `auth/config.php` | `GET` 返回登录方式配置（Client ID、是否启用邮箱/金牛 ID） |
| `auth/send-code.php` | `POST {email}` 发送 6 位邮箱验证码（60 秒间隔、每小时限额） |
| `auth/verify-code.php` | `POST {email, code, device_id}` 校验验证码并签发会话 |
| `auth/jnqj/exchange.php` | `POST {code, code_verifier, redirect_uri, device_id}` 服务端换取金牛 ID 令牌并签发会话 |
| `auth/me.php` | `GET`（Bearer）校验会话并返回用户信息 |
| `auth/logout.php` | `POST`（Bearer）撤销当前会话 |
| `health.php` | `GET` 健康检查（含数据库连通性） |

所有接口返回统一信封：成功 `{"ok":true,"data":...,"message":"..."}`，失败 `{"ok":false,"message":"...","code":"..."}`。

## 部署步骤

1. 将整个 `website/` 目录部署到 `https://router.jnqj.net` 的站点根目录，确保 `/api/auth/*.php` 可被 PHP 8.0+ 执行。需要扩展：`pdo_mysql`、`curl`、`openssl`、`mbstring`。
2. 在 MySQL 中创建数据库与账号，然后导入表结构：
   ```bash
   mysql -h HOST -u USER -p DBNAME < website/api/schema.sql
   ```
3. 复制配置模板并填写真实凭据：
   ```bash
   cp website/api/config.example.php website/api/config.php
   chmod 600 website/api/config.php
   ```
   - `security.pepper`：至少 32 字节的随机字符串（可用 `openssl rand -hex 32` 生成）。
   - `database.*`：数据库连接信息。
   - `mail.api_key`：金牛邮箱 API 密钥；`mail.from` 为发件账号（例如 `JNmu@qq.com`）。
   - `jnqj.client_id` / `jnqj.client_secret`：金牛 ID 应用凭据，只在服务端保存。
   - `jnqj.allowed_redirect_uris`：必须与金牛 ID 控制台的回调白名单一致（桌面应用使用 `http://127.0.0.1:10008/callback`）。
4. 也可通过环境变量 `JN_ROUTER_CONFIG` 指定位于 Web 根目录之外的配置文件路径（更安全）：
   ```php
   // nginx fastcgi_params 或 pool 配置中
   fastcgi_param JN_ROUTER_CONFIG /path/outside/webroot/config.php;
   ```
5. 访问 `https://router.jnqj.net/api/health.php` 应返回 `{"ok":true,...,"database":"ok"}`。

## 安全说明

- `config.php`、`lib/` 下的文件在直接访问时会返回 404；Apache 环境下 `.htaccess` 也会拒绝访问。**nginx 环境请额外配置规则**，拒绝访问 `/api/config.php`、`/api/lib/` 与 `/api/schema.sql`，并确保 `.php` 由 PHP-FPM 正常解析。
- 会话令牌、验证码均只保存哈希：会话令牌使用 SHA-256，验证码使用带 `security.pepper` 的 HMAC-SHA256。
- 所有数据库写入均使用 PDO 预处理语句；所有输出均经过 JSON 编码。
- 服务器时间以 UTC 写入数据库，接口中的 `expires_at` 为 ISO 8601 UTC 时间。
- 若前面有可信反向代理，才可将 `security.trust_proxy` 设为 `true`，否则限流会按代理 IP 统计。

## 接口约定（App 侧）

App 默认请求 `https://router.jnqj.net/api/auth/…`。登录成功返回：

```json
{
  "ok": true,
  "data": {
    "token": "<64 位十六进制会话令牌，仅此一次返回明文>",
    "expires_at": "2027-01-28T04:00:00Z",
    "device_id": "…",
    "user": {
      "id": "1",
      "email": "user@example.com",
      "display_name": "Jenico",
      "avatar_url": null,
      "provider": "jnqj",
      "verified": true
    }
  },
  "message": "登录成功"
}
```

## 验证码与限流

- 6 位数字验证码，默认 10 分钟有效，最多尝试 5 次，验证成功立即失效；只保留同一邮箱最新一条未消费验证码。
- 同一邮箱默认 60 秒发送间隔、每小时最多 5 次；同一 IP 每小时最多 20 次。
- 首次邮箱验证通过后自动创建用户并标记为已验证。

# JN-Router 官网与认证服务

`website/` 目录即 `https://router.jnqj.net` 的站点根目录。

## 页面

| 文件 | 说明 |
| --- | --- |
| `index.html` | 首页：产品介绍、特性、隐私网关演示、接入步骤、截图与 OTA 说明 |
| `docs.html` | 部署文档与 API 参考 |
| `download.html` | 下载页（自动读取 GitHub 最新 Release 的 DMG / ZIP / 源码归档链接） |
| `privacy.html` | 隐私政策 |
| `terms.html` | 服务条款 |
| `assets/` | 样式、脚本、品牌资源与截图 |
| `api/` | PHP 认证后端（详见 `api/README.md`） |

所有页面底部统一展示：

```
©️ 金牛论坛®️ 版权所有。 | ©️ JNQJ.net All Right.
联系邮箱：Jenico@vip.qq.com
备案号：粤ICP备20023262号（链接至 https://beian.miit.gov.cn）
```

## 部署清单

1. 将 `website/` 内的所有文件（不含本 README 也可）上传到 `router.jnqj.net` 的 Web 根目录。
2. 为 `/api/` 配置 PHP 8.0+（需要 `pdo_mysql`、`curl`、`openssl`、`mbstring`）。
3. 按 `api/README.md` 创建数据库表并生成 `api/config.php`（不要提交到仓库）。
4. 配置 HTTPS 证书，并将 `router.jnqj.net` 的地址提供给桌面应用（应用默认使用 `https://router.jnqj.net/api/auth/`）。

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
        # 可选：把配置文件放在 Web 根目录之外
        # fastcgi_param JN_ROUTER_CONFIG /etc/jn-router/config.php;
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
- `https://router.jnqj.net/api/auth/config.php` 返回正确的 `jnqj_client_id` 且 `jnqj_enabled` / `email_enabled` 为 `true`。
- 直接访问 `/api/config.php`、`/api/lib/bootstrap.php` 返回 404 或空内容，不泄露任何凭据。
- 金牛 ID 控制台回调白名单包含 `http://127.0.0.1:10008/callback`。
- GitHub 最新 Release 包含 `ota.json`、`JN-Router-<version>.zip`（及 `.sha256`）、`.dmg`（及 `.sha256`）与源码归档。

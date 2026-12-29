<?php
/**
 * JN-Router 认证服务配置示例。
 *
 * 复制本文件为 config.php，并填入真实的数据库、金牛 ID 与金牛邮箱 API 凭据。
 * config.php 已被 .gitignore 忽略，切勿提交到 Git 仓库或通过网页直接暴露。
 */
if (!defined('JN_ROUTER_API')) {
    http_response_code(404);
    exit;
}

return [
    'app' => [
        'website' => 'https://router.jnqj.net',
        'timezone' => 'Asia/Shanghai',
    ],
    'database' => [
        'host' => '127.0.0.1',
        'port' => 3306,
        'name' => 'jnrouter',
        'user' => 'jnrouter',
        'password' => 'CHANGE_ME_DATABASE_PASSWORD',
        'charset' => 'utf8mb4',
    ],
    'security' => [
        // 用于对邮箱验证码做 HMAC 哈希的私钥，请替换为至少 32 字节的随机字符串。
        'pepper' => 'CHANGE_ME_TO_A_LONG_RANDOM_SECRET',
        // 如果站点前面有可信反向代理（如 CDN / nginx），设为 true 才读取 X-Forwarded-For。
        'trust_proxy' => false,
        'session_days' => 30,
        'code_ttl_seconds' => 600,
        'code_resend_seconds' => 60,
        'code_max_per_hour_email' => 5,
        'code_max_per_hour_ip' => 20,
        'code_max_attempts' => 5,
    ],
    'mail' => [
        'endpoint' => 'https://mail.jnqj.net/api/mail/send.php',
        'api_key' => 'CHANGE_ME_JNQJ_MAIL_API_KEY',
        'from' => 'JNmu@qq.com',
    ],
    'jnqj' => [
        'enabled' => true,
        'client_id' => 'CHANGE_ME_JNQJ_ID_CLIENT_ID',
        'client_secret' => 'CHANGE_ME_JNQJ_ID_CLIENT_SECRET',
        'token_endpoint' => 'https://id.jnqj.net/api/oauth.php?action=token',
        'userinfo_endpoint' => 'https://id.jnqj.net/api/oauth.php?action=userinfo',
        // 金牛 ID 控制台「回调地址白名单」需要包含以下地址（精确匹配）。
        'allowed_redirect_uris' => [
            'http://127.0.0.1:10008/callback',
        ],
    ],
    'email' => [
        'enabled' => true,
    ],
];

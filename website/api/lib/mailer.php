<?php
if (!defined('JN_ROUTER_API')) {
    http_response_code(404);
    exit;
}

/**
 * Sends an HTML email through the JNQJ mail API.
 * Returns [bool $success, string $message]. Never logs the API key or message body.
 */
function jn_send_mail(string $to, string $subject, string $html): array
{
    $config = jn_config();
    $mail = $config['mail'] ?? [];
    $endpoint = (string)($mail['endpoint'] ?? 'https://mail.jnqj.net/api/mail/send.php');
    $apiKey = (string)($mail['api_key'] ?? '');
    if ($apiKey === '') {
        return [false, '邮件服务尚未配置'];
    }
    $payload = [
        'api_key' => $apiKey,
        'to' => $to,
        'subject' => $subject,
        'content' => $html,
        'is_html' => true,
    ];
    $body = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    if ($body === false) {
        return [false, '无法构造邮件内容'];
    }
    $result = jn_curl('POST', $endpoint, ['Content-Type: application/json', 'Accept: application/json'], $body, 25);
    if (!$result['ok']) {
        error_log('[jn-router-auth] mail transport error: ' . $result['error']);
        return [false, '邮件服务连接失败'];
    }
    $decoded = json_decode($result['body'], true);
    if ($result['status'] === 200 && is_array($decoded) && (($decoded['success'] ?? false) === true)) {
        return [true, 'sent'];
    }
    $message = is_array($decoded) && isset($decoded['message']) ? (string)$decoded['message'] : ('HTTP ' . $result['status']);
    error_log('[jn-router-auth] mail API rejected request: ' . $message);
    return [false, $message];
}

function jn_build_code_email(string $code, int $ttlMinutes): string
{
    $safeCode = htmlspecialchars($code, ENT_QUOTES, 'UTF-8');
    $ttl = (int)$ttlMinutes;
    return '<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"></head>'
        . '<body style="margin:0;padding:32px 16px;background:#f3f1eb;font-family:-apple-system,BlinkMacSystemFont,\'Segoe UI\',\'PingFang SC\',\'Microsoft YaHei\',sans-serif;color:#181715;">'
        . '<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="max-width:560px;margin:0 auto;background:#fffefb;border:1px solid #e8e4db;border-radius:16px;">'
        . '<tr><td style="padding:34px 36px 8px;">'
        . '<div style="font-size:12px;font-weight:700;letter-spacing:2px;color:#969085;text-transform:uppercase;">JN-ROUTER · LOCAL GATEWAY</div>'
        . '<h1 style="margin:16px 0 8px;font-size:26px;font-weight:600;letter-spacing:-0.5px;color:#181715;">你的登录验证码</h1>'
        . '<p style="margin:0;font-size:14px;line-height:1.8;color:#5f5b53;">请将下面的 6 位验证码填入 JN-Router 登录窗口，验证码在 ' . $ttl . ' 分钟内有效。</p>'
        . '</td></tr>'
        . '<tr><td style="padding:24px 36px 10px;">'
        . '<div style="padding:18px 20px;background:#f6e7df;border:1px solid #ecd3c6;border-radius:12px;text-align:center;font-family:\'SF Mono\',Menlo,Consolas,monospace;font-size:34px;font-weight:700;letter-spacing:10px;color:#b65b3d;">' . $safeCode . '</div>'
        . '</td></tr>'
        . '<tr><td style="padding:12px 36px 30px;">'
        . '<p style="margin:0 0 8px;font-size:13px;line-height:1.8;color:#5f5b53;">验证码仅可使用一次。如果这不是你本人的操作，请忽略这封邮件，你的账户不会受到影响。</p>'
        . '<p style="margin:0;font-size:12px;line-height:1.8;color:#969085;">此邮件由系统自动发送，请勿直接回复。©️ 金牛论坛®️ 版权所有。 | ©️ JNQJ.net All Right.</p>'
        . '</td></tr>'
        . '</table></body></html>';
}

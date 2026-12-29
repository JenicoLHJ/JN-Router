<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/lib/bootstrap.php';
jn_require_method('POST');

$cfg = jn_config();
if (empty($cfg['email']['enabled']) || (string)($cfg['mail']['api_key'] ?? '') === '') {
    jn_fail('邮箱验证码登录尚未启用。', 503, 'email_disabled');
}
$body = jn_json_body();
$email = jn_normalize_email($body['email'] ?? null);
if ($email === null) {
    jn_fail('请输入有效的邮箱地址。', 400, 'invalid_email');
}

$security = $cfg['security'] ?? [];
$resend = max(30, (int)($security['code_resend_seconds'] ?? 60));
$maxPerHourEmail = max(1, (int)($security['code_max_per_hour_email'] ?? 5));
$maxPerHourIp = max(1, (int)($security['code_max_per_hour_ip'] ?? 20));
$ttl = max(120, (int)($security['code_ttl_seconds'] ?? 600));
$ip = jn_client_ip();
$emailBucket = 'email:' . $email;
$ipBucket = 'ip:' . $ip;
$now = time();

$latest = jn_rate_latest($emailBucket, 'send_code');
if ($latest !== null && ($now - $latest) < $resend) {
    $wait = max(1, $resend - ($now - $latest));
    if (!headers_sent()) {
        header('Retry-After: ' . $wait);
    }
    jn_fail('发送过于频繁，请在 ' . $wait . ' 秒后重试。', 429, 'rate_limited');
}
if (jn_rate_count($emailBucket, 'send_code', $now - 3600) >= $maxPerHourEmail) {
    jn_fail('该邮箱本小时的验证码发送次数已达上限，请稍后再试。', 429, 'rate_limited');
}
if (jn_rate_count($ipBucket, 'send_code', $now - 3600) >= $maxPerHourIp) {
    jn_fail('当前网络请求验证码过于频繁，请稍后再试。', 429, 'rate_limited');
}

$code = (string)random_int(100000, 999999);
$insertedId = 0;
try {
    $pdo = jn_db();
    $nowSql = gmdate('Y-m-d H:i:s', $now);
    $pdo->prepare('UPDATE email_codes SET consumed_at = ? WHERE email = ? AND consumed_at IS NULL')->execute([$nowSql, $email]);
    $insert = $pdo->prepare('INSERT INTO email_codes (email, code_hash, request_ip, attempts, expires_at, created_at) VALUES (?, ?, ?, 0, ?, ?)');
    $insert->execute([$email, jn_code_hash($code), $ip, gmdate('Y-m-d H:i:s', $now + $ttl), $nowSql]);
    $insertedId = (int)$pdo->lastInsertId();
} catch (Throwable $error) {
    error_log('[jn-router-auth] send-code store failed: ' . $error->getMessage());
    jn_fail('验证码生成失败，请稍后重试。', 500, 'code_store_failed');
}

$minutes = (int)ceil($ttl / 60);
$sent = jn_send_mail($email, 'JN-Router 登录验证码：' . $code, jn_build_code_email($code, $minutes));
if (!$sent[0]) {
    try {
        jn_db()->prepare('DELETE FROM email_codes WHERE id = ?')->execute([$insertedId]);
    } catch (Throwable $error) {
        // Ignore cleanup failure.
    }
    jn_fail('验证码邮件发送失败，请稍后重试。', 502, 'mail_failed');
}

jn_rate_record($emailBucket, 'send_code');
jn_rate_record($ipBucket, 'send_code');

$parts = explode('@', $email);
$local = $parts[0] ?? '';
$domain = $parts[1] ?? '';
$masked = (strlen($local) <= 2 ? substr($local, 0, 1) : substr($local, 0, 2)) . '***@' . $domain;
jn_ok([
    'expires_in' => $ttl,
    'resend_after' => $resend,
], '验证码已发送至 ' . $masked . '，' . $minutes . ' 分钟内有效。');

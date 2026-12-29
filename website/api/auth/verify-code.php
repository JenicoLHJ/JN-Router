<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/lib/bootstrap.php';
jn_require_method('POST');

$cfg = jn_config();
$body = jn_json_body();
$email = jn_normalize_email($body['email'] ?? null);
if ($email === null) {
    jn_fail('请输入有效的邮箱地址。', 400, 'invalid_email');
}
$code = preg_replace('/\s+/', '', (string)($body['code'] ?? ''));
if (!is_string($code) || !preg_match('/^\d{6}$/', $code)) {
    jn_fail('请输入 6 位邮箱验证码。', 400, 'invalid_code');
}
$deviceId = jn_clean_device_id($body['device_id'] ?? '');
$maxAttempts = max(1, (int)($cfg['security']['code_max_attempts'] ?? 5));
$pdo = jn_db();
$failure = null;
$user = null;

$pdo->beginTransaction();
try {
    $stmt = $pdo->prepare('SELECT * FROM email_codes WHERE email = ? AND consumed_at IS NULL ORDER BY id DESC LIMIT 1 FOR UPDATE');
    $stmt->execute([$email]);
    $row = $stmt->fetch();
    $now = jn_now();
    if (!$row) {
        $failure = ['请先获取邮箱验证码。', 400, 'code_missing'];
    } elseif ((int)$row['attempts'] >= $maxAttempts) {
        $failure = ['验证码尝试次数过多，请重新获取。', 429, 'too_many_attempts'];
    } elseif ((string)$row['expires_at'] < $now) {
        $failure = ['验证码已过期，请重新获取。', 400, 'code_expired'];
    } else {
        $expected = jn_code_hash($code);
        if (!hash_equals((string)$row['code_hash'], $expected)) {
            $pdo->prepare('UPDATE email_codes SET attempts = attempts + 1 WHERE id = ?')->execute([$row['id']]);
            $pdo->commit();
            jn_fail('验证码不正确，请检查后重试。', 400, 'code_mismatch');
        }
        $pdo->prepare('UPDATE email_codes SET consumed_at = ? WHERE id = ?')->execute([$now, $row['id']]);
        $user = jn_find_or_create_email_user($email);
        $pdo->commit();
    }
} catch (Throwable $error) {
    if ($pdo->inTransaction()) {
        $pdo->rollBack();
    }
    throw $error;
}

if ($failure !== null) {
    if ($pdo->inTransaction()) {
        $pdo->rollBack();
    }
    jn_fail($failure[0], $failure[1], $failure[2]);
}
if (!$user) {
    jn_fail('登录失败，请稍后重试。', 500, 'login_failed');
}
$session = jn_issue_session((int)$user['id'], $deviceId);
jn_ok(jn_session_payload($user, $session), '登录成功');

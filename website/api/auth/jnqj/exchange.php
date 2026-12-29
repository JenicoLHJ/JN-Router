<?php
declare(strict_types=1);
require_once dirname(__DIR__, 2) . '/lib/bootstrap.php';
jn_require_method('POST');

$cfg = jn_config();
if (empty($cfg['jnqj']['enabled'])) {
    jn_fail('金牛 ID 登录尚未启用。', 503, 'jnqj_disabled');
}
$body = jn_json_body();
$code = trim((string)($body['code'] ?? ''));
$verifier = trim((string)($body['code_verifier'] ?? ''));
$redirect = trim((string)($body['redirect_uri'] ?? ''));
$deviceId = jn_clean_device_id($body['device_id'] ?? '');
if ($code === '' || strlen($code) > 512) {
    jn_fail('授权码无效。', 400, 'invalid_code');
}
if (!preg_match('/^[A-Za-z0-9\-._~]{43,128}$/', $verifier)) {
    jn_fail('PKCE 校验值无效。', 400, 'invalid_verifier');
}
$allowed = $cfg['jnqj']['allowed_redirect_uris'] ?? [];
if (!is_array($allowed) || !in_array($redirect, $allowed, true)) {
    jn_fail('回调地址不在允许列表中。', 400, 'invalid_redirect_uri');
}
try {
    $token = jn_jnqj_exchange_code($code, $verifier, $redirect, $cfg);
    $profile = jn_jnqj_fetch_userinfo((string)$token['access_token'], $cfg);
} catch (RuntimeException $error) {
    error_log('[jn-router-auth] jnqj login failed: ' . $error->getMessage());
    jn_fail($error->getMessage(), 400, 'jnqj_failed');
}
$user = jn_find_or_create_jnqj_user($profile);
$session = jn_issue_session((int)$user['id'], $deviceId);
jn_ok(jn_session_payload($user, $session), '登录成功');

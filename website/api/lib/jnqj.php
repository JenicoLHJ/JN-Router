<?php
if (!defined('JN_ROUTER_API')) {
    http_response_code(404);
    exit;
}

/**
 * Exchanges an authorization code for a JNQJ ID token using PKCE.
 * Throws RuntimeException with a user-safe message on failure.
 */
function jn_jnqj_exchange_code(string $code, string $verifier, string $redirectURI, array $config): array
{
    $clientId = (string)($config['jnqj']['client_id'] ?? '');
    $clientSecret = (string)($config['jnqj']['client_secret'] ?? '');
    $endpoint = (string)($config['jnqj']['token_endpoint'] ?? 'https://id.jnqj.net/api/oauth.php?action=token');
    if ($clientId === '' || $clientSecret === '') {
        throw new RuntimeException('金牛 ID 登录尚未配置');
    }
    $form = http_build_query([
        'grant_type' => 'authorization_code',
        'client_id' => $clientId,
        'client_secret' => $clientSecret,
        'code' => $code,
        'redirect_uri' => $redirectURI,
        'code_verifier' => $verifier,
    ]);
    $result = jn_curl('POST', $endpoint, ['Content-Type: application/x-www-form-urlencoded', 'Accept: application/json'], $form, 25);
    if (!$result['ok']) {
        error_log('[jn-router-auth] jnqj token transport error: ' . $result['error']);
        throw new RuntimeException('金牛 ID 服务暂时不可用，请稍后重试。');
    }
    $decoded = json_decode($result['body'], true);
    if (!is_array($decoded) || empty($decoded['access_token']) || !is_string($decoded['access_token'])) {
        $reason = is_array($decoded) ? (string)($decoded['error_description'] ?? $decoded['error'] ?? $decoded['message'] ?? '') : '';
        error_log('[jn-router-auth] jnqj token exchange rejected (HTTP ' . $result['status'] . '): ' . substr($reason, 0, 200));
        throw new RuntimeException('金牛 ID 授权验证失败，请重新授权登录。');
    }
    return $decoded;
}

/**
 * Fetches and normalizes the JNQJ ID user profile.
 *
 * @return array{uid:string,email:?string,display_name:string,avatar_url:?string,verified:bool}
 */
function jn_jnqj_fetch_userinfo(string $accessToken, array $config): array
{
    $endpoint = (string)($config['jnqj']['userinfo_endpoint'] ?? 'https://id.jnqj.net/api/oauth.php?action=userinfo');
    $result = jn_curl('GET', $endpoint, [
        'Authorization: Bearer ' . $accessToken,
        'Accept: application/json',
    ], null, 20);
    if (!$result['ok'] || $result['status'] < 200 || $result['status'] >= 300) {
        error_log('[jn-router-auth] jnqj userinfo failed (HTTP ' . $result['status'] . '): ' . substr((string)$result['error'], 0, 120));
        throw new RuntimeException('无法获取金牛 ID 用户信息，请重新授权登录。');
    }
    $decoded = json_decode($result['body'], true);
    if (!is_array($decoded)) {
        throw new RuntimeException('金牛 ID 用户信息格式异常，请稍后重试。');
    }
    $payload = isset($decoded['data']) && is_array($decoded['data']) ? $decoded['data'] : $decoded;
    $successFlag = $decoded['success'] ?? null;
    $codeFlag = $decoded['code'] ?? null;
    $accepted = $successFlag === true || (int)$codeFlag === 200 || (int)$codeFlag === 0 || isset($payload['user_id']) || isset($payload['openid']);
    if (!$accepted) {
        $message = (string)($decoded['message'] ?? 'unknown error');
        error_log('[jn-router-auth] jnqj userinfo rejected: ' . substr($message, 0, 200));
        throw new RuntimeException('无法获取金牛 ID 用户信息，请重新授权登录。');
    }
    $uid = (string)($payload['user_id'] ?? $payload['openid'] ?? $payload['sub'] ?? $payload['id'] ?? '');
    if ($uid === '') {
        throw new RuntimeException('金牛 ID 未返回有效的用户标识。');
    }
    $email = isset($payload['email']) && is_string($payload['email']) ? jn_normalize_email($payload['email']) : null;
    $display = (string)($payload['username'] ?? $payload['nickname'] ?? $payload['name'] ?? '');
    if ($display === '') {
        $display = $email !== null ? (string)strstr($email, '@', true) : '金牛用户';
    }
    $display = mb_substr(trim($display), 0, 80, 'UTF-8');
    if ($display === '') {
        $display = '金牛用户';
    }
    $avatar = $payload['avatar_url'] ?? $payload['avatar'] ?? $payload['headimgurl'] ?? null;
    $avatarUrl = is_string($avatar) && preg_match('#^https?://#i', $avatar) ? substr($avatar, 0, 500) : null;
    $verified = !empty($payload['real_name_verified']) || $email !== null;
    return [
        'uid' => substr($uid, 0, 64),
        'email' => $email,
        'display_name' => $display,
        'avatar_url' => $avatarUrl,
        'verified' => $verified,
    ];
}

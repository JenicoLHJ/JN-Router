<?php
/**
 * JN-Router authentication service — shared bootstrap.
 * Compatible with PHP 8.0+ (no Composer dependencies).
 */
declare(strict_types=1);

define('JN_ROUTER_API', true);
define('JN_API_ROOT', dirname(__DIR__));

ini_set('display_errors', '0');
ini_set('log_errors', '1');
error_reporting(E_ALL);

require_once __DIR__ . '/mailer.php';
require_once __DIR__ . '/jnqj.php';

function jn_config(): array
{
    static $config = null;
    if ($config !== null) {
        return $config;
    }
    $path = getenv('JN_ROUTER_CONFIG');
    if ($path === false || $path === '') {
        $path = JN_API_ROOT . '/config.php';
    }
    if (!is_file($path)) {
        jn_fail('认证服务尚未完成配置，请联系管理员。', 500, 'not_configured');
    }
    $loaded = require $path;
    if (!is_array($loaded)) {
        jn_fail('认证服务配置无效。', 500, 'bad_config');
    }
    $config = $loaded;
    return $config;
}

function jn_security_headers(): void
{
    if (headers_sent()) {
        return;
    }
    header('Content-Type: application/json; charset=utf-8');
    header('Cache-Control: no-store, no-cache, must-revalidate, max-age=0');
    header('Pragma: no-cache');
    header('X-Content-Type-Options: nosniff');
    header('X-Frame-Options: DENY');
    header('Referrer-Policy: no-referrer');
    header('Permissions-Policy: camera=(), microphone=(), geolocation=()');
}

function jn_bootstrap(): void
{
    $config = jn_config();
    $timezone = (string)($config['app']['timezone'] ?? 'Asia/Shanghai');
    if (in_array($timezone, timezone_identifiers_list(), true)) {
        date_default_timezone_set($timezone);
    }
    jn_security_headers();
    set_exception_handler(function (Throwable $error): void {
        error_log('[jn-router-auth] ' . get_class($error) . ': ' . $error->getMessage());
        jn_json(500, ['ok' => false, 'message' => '服务器内部错误，请稍后重试。', 'code' => 'server_error']);
    });
}

/** Current UTC time in MySQL DATETIME format. */
function jn_now(): string
{
    return gmdate('Y-m-d H:i:s');
}

function jn_db_to_iso(string $value): string
{
    $timestamp = strtotime($value . ' UTC');
    if ($timestamp === false) {
        $timestamp = time();
    }
    return gmdate('Y-m-d\TH:i:s\Z', $timestamp);
}

function jn_json(int $status, array $payload): void
{
    if (!headers_sent()) {
        http_response_code($status);
        header('Content-Type: application/json; charset=utf-8');
        header('Cache-Control: no-store, no-cache, must-revalidate, max-age=0');
    }
    echo json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES | JSON_INVALID_UTF8_SUBSTITUTE);
    exit;
}

function jn_ok($data = [], string $message = 'ok'): void
{
    jn_json(200, ['ok' => true, 'message' => $message, 'data' => $data]);
}

function jn_fail(string $message, int $status = 400, string $code = 'bad_request'): void
{
    jn_json($status, ['ok' => false, 'message' => $message, 'code' => $code]);
}

function jn_require_method($methods): void
{
    $allowed = is_array($methods) ? $methods : [$methods];
    $method = strtoupper((string)($_SERVER['REQUEST_METHOD'] ?? 'GET'));
    if (!in_array($method, $allowed, true)) {
        if (!headers_sent()) {
            header('Allow: ' . implode(', ', $allowed));
        }
        jn_fail('不支持的请求方法。', 405, 'method_not_allowed');
    }
}

function jn_json_body(): array
{
    $raw = file_get_contents('php://input');
    if ($raw === false) {
        jn_fail('无法读取请求内容。', 400, 'bad_request');
    }
    if (strlen($raw) > 65536) {
        jn_fail('请求内容过大。', 413, 'payload_too_large');
    }
    if (trim($raw) === '') {
        return [];
    }
    $data = json_decode($raw, true);
    if (!is_array($data)) {
        jn_fail('请求体必须是合法的 JSON 对象。', 400, 'invalid_json');
    }
    return $data;
}

function jn_db(): PDO
{
    static $pdo = null;
    if ($pdo instanceof PDO) {
        return $pdo;
    }
    $config = jn_config();
    $db = $config['database'] ?? [];
    $host = (string)($db['host'] ?? '127.0.0.1');
    $port = (int)($db['port'] ?? 3306);
    $name = (string)($db['name'] ?? '');
    $user = (string)($db['user'] ?? '');
    $password = (string)($db['password'] ?? '');
    $charset = (string)($db['charset'] ?? 'utf8mb4');
    if ($name === '' || $user === '') {
        jn_fail('认证服务数据库配置不完整。', 500, 'bad_config');
    }
    $dsn = 'mysql:host=' . $host . ';port=' . $port . ';dbname=' . $name . ';charset=' . $charset;
    try {
        $pdo = new PDO($dsn, $user, $password, [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
            PDO::ATTR_STRINGIFY_FETCHES => false,
            PDO::ATTR_TIMEOUT => 8,
        ]);
    } catch (PDOException $error) {
        error_log('[jn-router-auth] database connection failed: ' . $error->getMessage());
        jn_fail('数据库暂时不可用，请稍后重试。', 503, 'database_unavailable');
    }
    return $pdo;
}

function jn_client_ip(): string
{
    $config = jn_config();
    $ip = (string)($_SERVER['REMOTE_ADDR'] ?? '0.0.0.0');
    if (!empty($config['security']['trust_proxy'])) {
        $forwarded = (string)($_SERVER['HTTP_X_FORWARDED_FOR'] ?? '');
        if ($forwarded !== '') {
            $first = trim(explode(',', $forwarded)[0]);
            if (filter_var($first, FILTER_VALIDATE_IP) !== false) {
                $ip = $first;
            }
        }
    }
    return substr($ip, 0, 45);
}

function jn_normalize_email($value): ?string
{
    if (!is_string($value)) {
        return null;
    }
    $email = mb_strtolower(trim($value), 'UTF-8');
    if ($email === '' || strlen($email) > 190 || filter_var($email, FILTER_VALIDATE_EMAIL) === false) {
        return null;
    }
    return $email;
}

function jn_clean_device_id($value): string
{
    if (!is_string($value)) {
        return '';
    }
    $clean = preg_replace('/[^A-Za-z0-9._:\-]/', '', trim($value));
    return is_string($clean) ? substr($clean, 0, 128) : '';
}

function jn_rate_latest(string $bucket, string $action): ?int
{
    $stmt = jn_db()->prepare('SELECT MAX(created_at) AS latest FROM auth_events WHERE bucket_key = ? AND action = ?');
    $stmt->execute([$bucket, $action]);
    $row = $stmt->fetch();
    $latest = $row['latest'] ?? null;
    if (!is_string($latest) || $latest === '') {
        return null;
    }
    $timestamp = strtotime($latest . ' UTC');
    return $timestamp === false ? null : $timestamp;
}

function jn_rate_count(string $bucket, string $action, int $since): int
{
    $stmt = jn_db()->prepare('SELECT COUNT(*) AS total FROM auth_events WHERE bucket_key = ? AND action = ? AND created_at >= ?');
    $stmt->execute([$bucket, $action, gmdate('Y-m-d H:i:s', $since)]);
    $row = $stmt->fetch();
    return (int)($row['total'] ?? 0);
}

function jn_rate_record(string $bucket, string $action): void
{
    $stmt = jn_db()->prepare('INSERT INTO auth_events (bucket_key, action, created_at) VALUES (?, ?, ?)');
    $stmt->execute([$bucket, $action, jn_now()]);
}

function jn_random_cleanup(): void
{
    if (random_int(1, 100) > 4) {
        return;
    }
    try {
        $pdo = jn_db();
        $pdo->prepare('DELETE FROM email_codes WHERE expires_at < ?')->execute([gmdate('Y-m-d H:i:s', time() - 86400)]);
        $pdo->prepare('DELETE FROM auth_events WHERE created_at < ?')->execute([gmdate('Y-m-d H:i:s', time() - 172800)]);
        $pdo->prepare('DELETE FROM auth_sessions WHERE expires_at < ? OR (revoked_at IS NOT NULL AND revoked_at < ?)')
            ->execute([gmdate('Y-m-d H:i:s', time() - 604800), gmdate('Y-m-d H:i:s', time() - 604800)]);
    } catch (Throwable $error) {
        // Cleanup is best-effort only.
    }
}

function jn_code_hash(string $code): string
{
    $config = jn_config();
    $pepper = (string)($config['security']['pepper'] ?? '');
    if ($pepper === '') {
        throw new RuntimeException('Missing security pepper');
    }
    return hash_hmac('sha256', $code, $pepper);
}

function jn_public_user(array $user): array
{
    $email = isset($user['email']) && $user['email'] !== '' ? (string)$user['email'] : null;
    $avatar = isset($user['avatar_url']) && $user['avatar_url'] !== '' ? (string)$user['avatar_url'] : null;
    $name = isset($user['display_name']) && $user['display_name'] !== '' ? (string)$user['display_name'] : ($email !== null ? $email : '金牛用户');
    return [
        'id' => (string)$user['id'],
        'email' => $email,
        'display_name' => $name,
        'avatar_url' => $avatar,
        'provider' => (string)($user['provider'] ?? 'email'),
        'verified' => !empty($user['verified']),
    ];
}

function jn_issue_session(int $userId, string $deviceId): array
{
    $config = jn_config();
    $days = max(1, (int)($config['security']['session_days'] ?? 30));
    $token = bin2hex(random_bytes(32));
    $tokenHash = hash('sha256', $token);
    $now = time();
    $expiresTs = $now + $days * 86400;
    $stmt = jn_db()->prepare('INSERT INTO auth_sessions (user_id, token_hash, device_id, user_agent, ip, created_at, expires_at, last_seen_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)');
    $stmt->execute([
        $userId,
        $tokenHash,
        $deviceId !== '' ? $deviceId : null,
        substr((string)($_SERVER['HTTP_USER_AGENT'] ?? ''), 0, 255),
        jn_client_ip(),
        gmdate('Y-m-d H:i:s', $now),
        gmdate('Y-m-d H:i:s', $expiresTs),
        gmdate('Y-m-d H:i:s', $now),
    ]);
    jn_random_cleanup();
    return [
        'token' => $token,
        'expires_at' => gmdate('Y-m-d\TH:i:s\Z', $expiresTs),
        'expires_ts' => $expiresTs,
        'device_id' => $deviceId,
    ];
}

function jn_session_payload(array $user, array $session): array
{
    return [
        'token' => $session['token'],
        'expires_at' => $session['expires_at'],
        'device_id' => $session['device_id'],
        'user' => jn_public_user($user),
    ];
}

function jn_bearer_token(): string
{
    $header = '';
    if (!empty($_SERVER['HTTP_AUTHORIZATION'])) {
        $header = (string)$_SERVER['HTTP_AUTHORIZATION'];
    } elseif (!empty($_SERVER['REDIRECT_HTTP_AUTHORIZATION'])) {
        $header = (string)$_SERVER['REDIRECT_HTTP_AUTHORIZATION'];
    } elseif (function_exists('getallheaders')) {
        foreach (getallheaders() as $key => $value) {
            if (strtolower((string)$key) === 'authorization') {
                $header = (string)$value;
                break;
            }
        }
    }
    if (preg_match('/^Bearer\s+(.+)$/i', trim($header), $matches)) {
        return trim($matches[1]);
    }
    return '';
}

function jn_authenticate(): array
{
    $token = jn_bearer_token();
    if ($token === '' || strlen($token) > 256) {
        jn_fail('未登录或登录会话无效，请重新登录。', 401, 'unauthorized');
    }
    $hash = hash('sha256', $token);
    $stmt = jn_db()->prepare(
        'SELECT s.id AS session_id, s.device_id, s.expires_at AS session_expires_at, s.revoked_at, s.token_hash, '
        . 'u.id, u.provider, u.jnqj_uid, u.email, u.display_name, u.avatar_url, u.verified '
        . 'FROM auth_sessions s INNER JOIN users u ON u.id = s.user_id WHERE s.token_hash = ? LIMIT 1'
    );
    $stmt->execute([$hash]);
    $row = $stmt->fetch();
    $now = jn_now();
    if (!$row || !empty($row['revoked_at']) || (string)$row['session_expires_at'] <= $now) {
        jn_fail('登录会话已失效，请重新登录。', 401, 'session_expired');
    }
    try {
        $touch = jn_db()->prepare('UPDATE auth_sessions SET last_seen_at = ? WHERE id = ?');
        $touch->execute([$now, $row['session_id']]);
    } catch (Throwable $error) {
        // Presence of a valid session is enough; last_seen updates are best-effort.
    }
    $user = [
        'id' => $row['id'],
        'provider' => $row['provider'],
        'jnqj_uid' => $row['jnqj_uid'],
        'email' => $row['email'],
        'display_name' => $row['display_name'],
        'avatar_url' => $row['avatar_url'],
        'verified' => $row['verified'],
    ];
    $session = [
        'id' => $row['session_id'],
        'device_id' => $row['device_id'],
        'expires_at' => $row['session_expires_at'],
        'token_hash' => $row['token_hash'],
    ];
    return ['user' => $user, 'session' => $session];
}

function jn_find_or_create_email_user(string $email): array
{
    $pdo = jn_db();
    $now = jn_now();
    $stmt = $pdo->prepare('SELECT * FROM users WHERE email = ? LIMIT 1');
    $stmt->execute([$email]);
    $user = $stmt->fetch();
    if ($user) {
        $pdo->prepare('UPDATE users SET verified = 1, last_login_at = ?, updated_at = ? WHERE id = ?')
            ->execute([$now, $now, $user['id']]);
        $user['verified'] = 1;
        $user['last_login_at'] = $now;
        return $user;
    }
    $local = strstr($email, '@', true);
    $name = is_string($local) && $local !== '' ? $local : '金牛用户';
    $name = mb_substr($name, 0, 60, 'UTF-8');
    try {
        $insert = $pdo->prepare('INSERT INTO users (provider, email, display_name, verified, created_at, updated_at, last_login_at) VALUES (?, ?, ?, 1, ?, ?, ?)');
        $insert->execute(['email', $email, $name, $now, $now, $now]);
    } catch (PDOException $error) {
        $stmt->execute([$email]);
        $existing = $stmt->fetch();
        if (!$existing) {
            throw $error;
        }
        return $existing;
    }
    $stmt->execute([$email]);
    $created = $stmt->fetch();
    if (!$created) {
        throw new RuntimeException('Unable to load user after creation');
    }
    return $created;
}

function jn_find_or_create_jnqj_user(array $profile): array
{
    $pdo = jn_db();
    $now = jn_now();
    $uid = (string)$profile['uid'];
    $email = isset($profile['email']) && is_string($profile['email']) && $profile['email'] !== '' ? $profile['email'] : null;
    $display = (string)$profile['display_name'];
    $avatar = isset($profile['avatar_url']) && is_string($profile['avatar_url']) && $profile['avatar_url'] !== '' ? $profile['avatar_url'] : null;
    $verified = !empty($profile['verified']) ? 1 : 0;

    $stmt = $pdo->prepare('SELECT * FROM users WHERE jnqj_uid = ? LIMIT 1');
    $stmt->execute([$uid]);
    $user = $stmt->fetch();
    if (!$user && $email !== null) {
        $byEmail = $pdo->prepare('SELECT * FROM users WHERE email = ? LIMIT 1');
        $byEmail->execute([$email]);
        $user = $byEmail->fetch();
        if ($user && !empty($user['jnqj_uid']) && (string)$user['jnqj_uid'] !== $uid) {
            // The email is already linked to another JNQJ identity; create a separate account.
            $user = null;
            $email = null;
        }
    }
    if ($user) {
        $update = $pdo->prepare('UPDATE users SET provider = ?, jnqj_uid = ?, email = COALESCE(?, email), display_name = ?, avatar_url = COALESCE(?, avatar_url), verified = CASE WHEN ? = 1 THEN 1 ELSE verified END, updated_at = ?, last_login_at = ? WHERE id = ?');
        $update->execute(['jnqj', $uid, $email, $display, $avatar, $verified, $now, $now, $user['id']]);
        $byId = $pdo->prepare('SELECT * FROM users WHERE id = ?');
        $byId->execute([$user['id']]);
        $fresh = $byId->fetch();
        return $fresh ?: $user;
    }
    try {
        $insert = $pdo->prepare('INSERT INTO users (provider, jnqj_uid, email, display_name, avatar_url, verified, created_at, updated_at, last_login_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)');
        $insert->execute(['jnqj', $uid, $email, $display, $avatar, $verified, $now, $now, $now]);
    } catch (PDOException $error) {
        $stmt->execute([$uid]);
        $existing = $stmt->fetch();
        if (!$existing) {
            throw $error;
        }
        return $existing;
    }
    $stmt->execute([$uid]);
    $created = $stmt->fetch();
    if (!$created) {
        throw new RuntimeException('Unable to load JNQJ user after creation');
    }
    return $created;
}

/** HTTP helper for outbound JSON/form requests. Never logs request bodies. */
function jn_curl(string $method, string $url, array $headers = [], ?string $body = null, int $timeout = 20): array
{
    $ch = curl_init($url);
    if ($ch === false) {
        return ['ok' => false, 'status' => 0, 'body' => '', 'error' => 'curl init failed'];
    }
    $options = [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_SSL_VERIFYPEER => true,
        CURLOPT_SSL_VERIFYHOST => 2,
        CURLOPT_CONNECTTIMEOUT => 8,
        CURLOPT_TIMEOUT => $timeout,
        CURLOPT_FOLLOWLOCATION => false,
        CURLOPT_HTTPHEADER => $headers,
        CURLOPT_CUSTOMREQUEST => $method,
        CURLOPT_USERAGENT => 'JN-Router-Auth/1.0',
    ];
    if ($body !== null) {
        $options[CURLOPT_POSTFIELDS] = $body;
    }
    curl_setopt_array($ch, $options);
    $response = curl_exec($ch);
    $errno = curl_errno($ch);
    $error = curl_error($ch);
    $status = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    if ($errno !== 0 || $response === false) {
        return ['ok' => false, 'status' => $status, 'body' => '', 'error' => $error !== '' ? $error : 'network error'];
    }
    return ['ok' => true, 'status' => $status, 'body' => (string)$response, 'error' => ''];
}

jn_bootstrap();

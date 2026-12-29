<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/lib/bootstrap.php';
jn_require_method('POST');
$token = jn_bearer_token();
if ($token === '' || strlen($token) > 256) {
    jn_fail('未登录。', 401, 'unauthorized');
}
$hash = hash('sha256', $token);
jn_db()->prepare('UPDATE auth_sessions SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL')->execute([jn_now(), $hash]);
jn_ok([], '已退出登录');

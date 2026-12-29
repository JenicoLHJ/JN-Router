<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/lib/bootstrap.php';
jn_require_method('GET');
$auth = jn_authenticate();
jn_ok([
    'user' => jn_public_user($auth['user']),
    'expires_at' => jn_db_to_iso((string)$auth['session']['expires_at']),
    'device_id' => (string)($auth['session']['device_id'] ?? ''),
]);

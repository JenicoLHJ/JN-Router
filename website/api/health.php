<?php
declare(strict_types=1);
require_once __DIR__ . '/lib/bootstrap.php';
jn_require_method('GET');
try {
    jn_db()->query('SELECT 1');
} catch (Throwable $error) {
    error_log('[jn-router-auth] health database check failed: ' . $error->getMessage());
    jn_fail('数据库暂时不可用。', 503, 'database_unavailable');
}
jn_ok([
    'service' => 'jn-router-auth',
    'version' => '1.0.0',
    'database' => 'ok',
    'time' => gmdate('Y-m-d\TH:i:s\Z'),
]);

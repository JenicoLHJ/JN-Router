<?php
declare(strict_types=1);
require_once dirname(__DIR__) . '/lib/bootstrap.php';
jn_require_method('GET');
$cfg = jn_config();
$jnqjEnabled = !empty($cfg['jnqj']['enabled'])
    && (string)($cfg['jnqj']['client_id'] ?? '') !== ''
    && (string)($cfg['jnqj']['client_secret'] ?? '') !== '';
$emailEnabled = !empty($cfg['email']['enabled'])
    && (string)($cfg['mail']['api_key'] ?? '') !== '';
jn_ok([
    'jnqj_client_id' => (string)($cfg['jnqj']['client_id'] ?? ''),
    'jnqj_enabled' => $jnqjEnabled,
    'email_enabled' => $emailEnabled,
    'email_from' => (string)($cfg['mail']['from'] ?? ''),
    'website' => (string)($cfg['app']['website'] ?? 'https://router.jnqj.net'),
]);

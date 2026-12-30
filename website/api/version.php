<?php
/**
 * JN-Router — server-side OTA heartbeat endpoint.
 *
 * Caches the latest GitHub Release (ota.json) for 60 seconds so every visitor
 * and the web console read a fast, rate-limit-free snapshot instead of
 * hitting the GitHub API. Stale cache is served when GitHub is unreachable.
 */
declare(strict_types=1);
require_once __DIR__ . '/lib/bootstrap.php';
jn_require_method('GET');
jn_bootstrap();

const JN_VERSION_CACHE_KEY = 'latest_release';
const JN_VERSION_CACHE_TTL = 60; // seconds — heartbeat interval

$repository = 'JenicoLHJ/JN-Router';
$otaUrl = 'https://github.com/' . $repository . '/releases/latest/download/ota.json';

$cached = null;

// 1) Try the database cache first.
try {
    $pdo = jn_db();
    $stmt = $pdo->prepare('SELECT payload, updated_at FROM version_cache WHERE cache_key = ?');
    $stmt->execute([JN_VERSION_CACHE_KEY]);
    $row = $stmt->fetch();
    if ($row) {
        $decoded = json_decode((string)$row['payload'], true);
        if (is_array($decoded) && !empty($decoded['version'])) {
            $cached = $decoded;
            $updatedAt = strtotime((string)$row['updated_at'] . ' UTC');
            $age = $updatedAt === false ? PHP_INT_MAX : time() - $updatedAt;
            if ($age < JN_VERSION_CACHE_TTL) {
                $decoded['cached'] = true;
                jn_ok($decoded);
            }
        }
    }
} catch (Throwable $error) {
    error_log('[jn-router-version] cache read failed: ' . $error->getMessage());
}

// 2) Fetch a fresh ota.json straight from the latest release (no API rate limit).
$result = jn_curl('GET', $otaUrl, [
    'Accept: application/json',
    'User-Agent: JN-Router-Version/1.0 (+https://router.jnqj.net)',
], null, 20);

if ($result['ok'] && $result['status'] >= 200 && $result['status'] < 300) {
    $manifest = json_decode((string)$result['body'], true);
    if (is_array($manifest) && !empty($manifest['version']) && is_string($manifest['version'])) {
        $version = trim($manifest['version']);
        $releaseURL = isset($manifest['releaseURL']) && is_string($manifest['releaseURL'])
            ? $manifest['releaseURL']
            : 'https://github.com/' . $repository . '/releases/latest';
        $payload = [
            'version' => $version,
            'build' => isset($manifest['build']) ? (string)$manifest['build'] : '',
            'publishedAt' => isset($manifest['publishedAt']) ? (string)$manifest['publishedAt'] : '',
            'minimumSystemVersion' => isset($manifest['minimumSystemVersion']) ? (string)$manifest['minimumSystemVersion'] : '13.4',
            'releaseURL' => $releaseURL,
            'zip' => isset($manifest['zip']) && is_array($manifest['zip']) ? $manifest['zip'] : null,
            'dmg' => isset($manifest['dmg']) && is_array($manifest['dmg']) ? $manifest['dmg'] : null,
            'source' => [
                'url' => 'https://github.com/' . $repository . '/releases/download/v' . $version . '/JN-Router-' . $version . '-source.tar.gz',
            ],
            'checkedAt' => gmdate('Y-m-d\TH:i:s\Z'),
            'cached' => false,
        ];

        // Persist best-effort so the next 60 seconds are free.
        try {
            $pdo = jn_db();
            $pdo->exec(
                'CREATE TABLE IF NOT EXISTS version_cache (
                    cache_key VARCHAR(64) NOT NULL,
                    payload MEDIUMTEXT NOT NULL,
                    updated_at DATETIME NOT NULL,
                    PRIMARY KEY (cache_key)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci'
            );
            $json = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
            $stmt = $pdo->prepare(
                'INSERT INTO version_cache (cache_key, payload, updated_at) VALUES (?, ?, ?)
                 ON DUPLICATE KEY UPDATE payload = VALUES(payload), updated_at = VALUES(updated_at)'
            );
            $stmt->execute([JN_VERSION_CACHE_KEY, $json === false ? '{}' : $json, gmdate('Y-m-d H:i:s')]);
        } catch (Throwable $error) {
            error_log('[jn-router-version] cache write failed: ' . $error->getMessage());
        }

        jn_ok($payload);
    }
}

// 3) GitHub unreachable — serve the stale cache if we have one.
if ($cached !== null) {
    $cached['cached'] = true;
    $cached['stale'] = true;
    jn_ok($cached);
}

jn_fail('无法连接 GitHub Releases，请稍后重试。', 502, 'version_fetch_failed');

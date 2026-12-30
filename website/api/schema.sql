-- =====================================================================
-- JN-Router 认证服务数据库结构（MySQL 5.7+ / 8.0+）
-- 在已经选定的数据库中执行：mysql -u USER -p DBNAME < schema.sql
-- =====================================================================

CREATE TABLE IF NOT EXISTS users (
    id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    provider VARCHAR(16) NOT NULL DEFAULT 'email' COMMENT '最近一次登录方式：email / jnqj',
    jnqj_uid VARCHAR(64) NULL COMMENT '金牛 ID user_id / openid',
    email VARCHAR(191) NULL,
    display_name VARCHAR(191) NOT NULL DEFAULT '',
    avatar_url VARCHAR(512) NULL,
    verified TINYINT(1) NOT NULL DEFAULT 0,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    last_login_at DATETIME NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_users_email (email),
    UNIQUE KEY uq_users_jnqj_uid (jnqj_uid),
    KEY idx_users_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS email_codes (
    id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    email VARCHAR(191) NOT NULL,
    code_hash CHAR(64) NOT NULL COMMENT 'HMAC-SHA256 哈希，不保存验证码明文',
    request_ip VARCHAR(45) NULL,
    attempts TINYINT UNSIGNED NOT NULL DEFAULT 0,
    expires_at DATETIME NOT NULL,
    consumed_at DATETIME NULL,
    created_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    KEY idx_codes_email_created (email, created_at),
    KEY idx_codes_expires_at (expires_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS auth_sessions (
    id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    user_id BIGINT UNSIGNED NOT NULL,
    token_hash CHAR(64) NOT NULL COMMENT 'SHA-256(会话令牌)，不保存令牌明文',
    device_id VARCHAR(128) NULL,
    user_agent VARCHAR(255) NULL,
    ip VARCHAR(45) NULL,
    created_at DATETIME NOT NULL,
    expires_at DATETIME NOT NULL,
    last_seen_at DATETIME NULL,
    revoked_at DATETIME NULL,
    PRIMARY KEY (id),
    UNIQUE KEY uq_sessions_token_hash (token_hash),
    KEY idx_sessions_user (user_id),
    KEY idx_sessions_expires_at (expires_at),
    CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS auth_events (
    id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
    bucket_key VARCHAR(191) NOT NULL COMMENT '例如 email:user@example.com 或 ip:1.2.3.4',
    action VARCHAR(32) NOT NULL COMMENT '例如 send_code',
    created_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    KEY idx_events_bucket (bucket_key, action, created_at),
    KEY idx_events_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS version_cache (
    cache_key VARCHAR(64) NOT NULL COMMENT '心跳缓存键，例如 latest_release',
    payload MEDIUMTEXT NOT NULL COMMENT 'GitHub 最新 Release 的 ota.json 快照',
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (cache_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

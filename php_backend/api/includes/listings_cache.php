<?php
/**
 * Listings GET cache (Redis -> APCu -> File).
 * New/removed listings change MAX(id)/COUNT so the cache key changes and the next fetch is live.
 */
if (is_file(__DIR__ . '/redis_cache.php')) {
    require_once __DIR__ . '/redis_cache.php';
}

function listings_cache_ttl() {
    return 90;
}

function listings_cache_dir() {
    $candidates = [
        __DIR__ . '/listing_cache',
        sys_get_temp_dir() . '/hr_listing_cache',
    ];
    foreach ($candidates as $dir) {
        if (is_dir($dir) || @mkdir($dir, 0775, true)) {
            if (is_dir($dir) && is_writable($dir)) {
                return $dir;
            }
        }
    }
    return sys_get_temp_dir();
}

function listings_cache_stamp($conn) {
    if (!($conn instanceof PDO)) {
        return '0-0';
    }
    try {
        $row = $conn->query('SELECT MAX(id) AS max_id, COUNT(*) AS cnt FROM properties')->fetch(PDO::FETCH_ASSOC);
        return (string) ((int) ($row['max_id'] ?? 0)) . '-' . (string) ((int) ($row['cnt'] ?? 0));
    } catch (Exception $e) {
        return (string) time();
    }
}

function listings_cache_key($queryString) {
    return md5($queryString === '' ? 'all' : $queryString);
}

function listings_cache_file($queryString) {
    return rtrim(listings_cache_dir(), '/\\') . '/listings_' . listings_cache_key($queryString) . '.json';
}

function listings_cache_apcu_key($queryString) {
    return 'hr_listings_' . listings_cache_key($queryString);
}

function listings_cache_get($queryString) {
    $cacheKey = listings_cache_apcu_key($queryString);
    if (class_exists('HrRedis')) {
        $rawRedis = HrRedis::get($cacheKey);
        if (is_string($rawRedis) && $rawRedis !== '') {
            $wrap = json_decode($rawRedis, true);
            if (is_array($wrap) && !empty($wrap['json']) && !empty($wrap['etag'])) {
                $expires = (int) ($wrap['expires'] ?? 0);
                if ($expires > 0 && $expires >= time()) {
                    return $wrap;
                }
            }
        }
    }

    if (function_exists('apcu_fetch')) {
        $ok = false;
        $wrap = apcu_fetch($cacheKey, $ok);
        if ($ok && is_array($wrap) && !empty($wrap['json']) && !empty($wrap['etag'])) {
            $expires = (int) ($wrap['expires'] ?? 0);
            if ($expires > 0 && $expires >= time()) {
                return $wrap;
            }
        }
    }

    $file = listings_cache_file($queryString);
    if (!is_file($file) || !is_readable($file)) {
        return null;
    }

    $raw = @file_get_contents($file);
    if ($raw === false || $raw === '') {
        return null;
    }

    $wrap = json_decode($raw, true);
    if (!is_array($wrap) || empty($wrap['json']) || empty($wrap['etag'])) {
        return null;
    }

    $expires = (int) ($wrap['expires'] ?? 0);
    if ($expires <= 0 || $expires < time()) {
        @unlink($file);
        return null;
    }
    return $wrap;
}

function listings_cache_put($queryString, $payloadJson) {
    $wrap = [
        'etag' => '"' . md5($payloadJson) . '"',
        'expires' => time() + listings_cache_ttl(),
        'json' => $payloadJson,
    ];

    $encoded = json_encode($wrap);
    if (class_exists('HrRedis') && is_string($encoded)) {
        HrRedis::set(listings_cache_apcu_key($queryString), $encoded, listings_cache_ttl());
    }

    @file_put_contents(listings_cache_file($queryString), $encoded, LOCK_EX);

    if (function_exists('apcu_store')) {
        @apcu_store(listings_cache_apcu_key($queryString), $wrap, listings_cache_ttl());
    }

    return $wrap;
}

function listings_cache_clear() {
    if (class_exists('HrRedis')) {
        HrRedis::delByPrefix('hr_listings_');
    }

    $dirs = [
        listings_cache_dir(),
        __DIR__ . '/listing_cache',
        sys_get_temp_dir() . '/hr_listing_cache',
    ];
    $seen = [];
    foreach ($dirs as $dir) {
        $dir = rtrim(str_replace('\\', '/', $dir), '/');
        if ($dir === '' || isset($seen[$dir]) || !is_dir($dir)) {
            continue;
        }
        $seen[$dir] = true;
        foreach (glob($dir . '/listings_*.json') ?: [] as $file) {
            @unlink($file);
        }
    }

    if (function_exists('apcu_cache_info') && function_exists('apcu_delete')) {
        $info = @apcu_cache_info(false);
        if (is_array($info) && !empty($info['cache_list'])) {
            foreach ($info['cache_list'] as $entry) {
                $key = $entry['info'] ?? '';
                if (is_string($key) && strpos($key, 'hr_listings_') === 0) {
                    @apcu_delete($key);
                }
            }
        }
    }
}

function listings_cache_send($wrap, $hit = false) {
    header('Content-Type: application/json; charset=UTF-8');
    header('Cache-Control: private, no-store, no-cache, must-revalidate');
    header('Pragma: no-cache');
    header('X-Listings-Cache: ' . ($hit ? 'HIT' : 'MISS'));
    echo $wrap['json'];
}

function send_listings_cache_headers($hit = false) {
    header('Cache-Control: private, no-store, no-cache, must-revalidate');
    header('Pragma: no-cache');
    header('X-Listings-Cache: ' . ($hit ? 'HIT' : 'MISS'));
}

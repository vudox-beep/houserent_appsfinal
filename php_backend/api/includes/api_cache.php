<?php
/**
 * Short JSON cache for hot public/authenticated GET-style APIs (Redis -> APCu -> File).
 * Mutations must call hr_api_cache_clear($namespace).
 */
if (is_file(__DIR__ . '/redis_cache.php')) {
    require_once __DIR__ . '/redis_cache.php';
}

function hr_api_cache_dir()
{
    $candidates = [
        __DIR__ . '/api_cache',
        sys_get_temp_dir() . '/hr_api_cache',
    ];
    foreach ($candidates as $dir) {
        if (is_dir($dir) || @mkdir($dir, 0755, true)) {
            if (is_dir($dir) && is_writable($dir)) {
                if (!is_file($dir . '/.htaccess')) {
                    @file_put_contents($dir . '/.htaccess', "Require all denied\nDeny from all\n");
                }
                return $dir;
            }
        }
    }
    return sys_get_temp_dir();
}

function hr_api_cache_file($namespace, $key)
{
    $safeNs = preg_replace('/[^a-z0-9_]/i', '', (string) $namespace) ?: 'ns';
    return rtrim(hr_api_cache_dir(), '/\\') . '/' . $safeNs . '_' . md5((string) $key) . '.json';
}

function hr_api_cache_apcu_key($namespace, $key)
{
    return 'hr_api_' . $namespace . '_' . md5((string) $key);
}

function hr_api_cache_get($namespace, $key)
{
    $cacheKey = hr_api_cache_apcu_key($namespace, $key);
    if (class_exists('HrRedis')) {
        $rawRedis = HrRedis::get($cacheKey);
        if (is_string($rawRedis) && $rawRedis !== '') {
            $wrap = json_decode($rawRedis, true);
            if (is_array($wrap) && !empty($wrap['json']) && !empty($wrap['etag'])) {
                $expires = (int) ($wrap['expires'] ?? 0);
                if ($expires <= 0 || $expires >= time()) {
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
            if ($expires <= 0 || $expires >= time()) {
                return $wrap;
            }
        }
    }

    $file = hr_api_cache_file($namespace, $key);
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
    if ($expires > 0 && $expires < time()) {
        return null;
    }

    return $wrap;
}

function hr_api_cache_put($namespace, $key, $payloadJson, $ttl = 45)
{
    $ttl = max(5, (int) $ttl);
    $wrap = [
        'etag' => '"' . md5($payloadJson) . '"',
        'expires' => time() + $ttl,
        'json' => $payloadJson,
    ];

    $encoded = json_encode($wrap);
    if (class_exists('HrRedis') && is_string($encoded)) {
        HrRedis::set(hr_api_cache_apcu_key($namespace, $key), $encoded, $ttl);
    }

    @file_put_contents(hr_api_cache_file($namespace, $key), $encoded, LOCK_EX);

    if (function_exists('apcu_store')) {
        @apcu_store(hr_api_cache_apcu_key($namespace, $key), $wrap, $ttl);
    }

    return $wrap;
}

function hr_api_cache_clear($namespace)
{
    if (class_exists('HrRedis')) {
        HrRedis::delByPrefix('hr_api_' . $namespace . '_');
    }

    $safeNs = preg_replace('/[^a-z0-9_]/i', '', (string) $namespace) ?: 'ns';
    $dir = hr_api_cache_dir();
    foreach (glob(rtrim($dir, '/\\') . '/' . $safeNs . '_*.json') ?: [] as $file) {
        @unlink($file);
    }

    if (function_exists('apcu_cache_info') && function_exists('apcu_delete')) {
        $info = @apcu_cache_info(false);
        if (is_array($info) && !empty($info['cache_list'])) {
            $prefix = 'hr_api_' . $namespace . '_';
            foreach ($info['cache_list'] as $entry) {
                $key = $entry['info'] ?? '';
                if (is_string($key) && strpos($key, $prefix) === 0) {
                    @apcu_delete($key);
                }
            }
        }
    }
}

function hr_api_cache_send($wrap, $hit = false, $private = false)
{
    $ttl = (int) ($wrap['expires'] ?? 0) - time();
    if ($ttl < 1) {
        $ttl = 30;
    }

    $scope = $private ? 'private' : 'public';
    header('Content-Type: application/json; charset=UTF-8');
    header('Cache-Control: ' . $scope . ', max-age=' . $ttl);
    header('ETag: ' . $wrap['etag']);
    header('X-Api-Cache: ' . ($hit ? 'HIT' : 'MISS'));

    $ifNone = trim((string) ($_SERVER['HTTP_IF_NONE_MATCH'] ?? ''));
    if ($ifNone !== '' && $ifNone === $wrap['etag']) {
        http_response_code(304);
        exit;
    }

    echo $wrap['json'];
}

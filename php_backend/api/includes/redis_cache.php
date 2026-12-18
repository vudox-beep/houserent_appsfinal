<?php
/**
 * Redis Cache Client with Automatic Fallback (HouseRent Africa)
 *
 * Configure in live config/config.php or .env:
 *   define('REDIS_ENABLED', true);
 *   define('REDIS_HOST', '127.0.0.1');   // or cPanel Redis Unix socket path
 *   define('REDIS_PORT', 6379);
 *   define('REDIS_PASSWORD', '');        // optional
 *   define('REDIS_DB', 0);               // optional
 *
 * - Uses native phpredis extension when installed.
 * - Falls back to a lightweight pure-PHP RESP TCP client if phpredis is absent.
 * - Fast 1.5s connect timeout + circuit breaker: if Redis is not configured or
 *   unreachable, all calls cleanly return null/false so APCu/file cache takes over.
 */

if (!class_exists('HrRedis')) {
    class HrRedis
    {
        private static $client = null;
        private static bool $attempted = false;
        private static bool $useNative = false;
        private static string $prefix = 'hr:';

        private static function cfg(string $name, string $default = ''): string
        {
            if (defined($name)) {
                return (string) constant($name);
            }
            $env = getenv($name);
            return ($env !== false && trim((string) $env) !== '') ? trim((string) $env) : $default;
        }

        public static function isEnabled(): bool
        {
            $enabled = strtolower(trim(self::cfg('REDIS_ENABLED', '')));
            if (in_array($enabled, ['0', 'false', 'off', 'no'], true)) {
                return false;
            }
            // Activate automatically if REDIS_HOST is defined or REDIS_ENABLED is explicitly true.
            $host = trim(self::cfg('REDIS_HOST', ''));
            return $host !== '' || in_array($enabled, ['1', 'true', 'on', 'yes'], true);
        }

        private static function connect(): bool
        {
            if (self::$client !== null) {
                return true;
            }
            if (self::$attempted) {
                return false;
            }
            self::$attempted = true;

            if (!self::isEnabled()) {
                return false;
            }

            $host = trim(self::cfg('REDIS_HOST', '127.0.0.1'));
            $port = (int) self::cfg('REDIS_PORT', '6379');
            $password = self::cfg('REDIS_PASSWORD', '');
            $db = (int) self::cfg('REDIS_DB', '0');

            // 1. Prefer native phpredis extension (supports persistent pooled connections)
            if (class_exists('Redis')) {
                try {
                    $r = new Redis();
                    $connected = strpos($host, '/') === 0
                        ? @$r->pconnect($host)
                        : @$r->pconnect($host, $port > 0 ? $port : 6379, 1.5);
                    if ($connected) {
                        if ($password !== '') {
                            $r->auth($password);
                        }
                        if ($db > 0) {
                            $r->select($db);
                        }
                        $r->setOption(Redis::OPT_READ_TIMEOUT, 1.5);
                        self::$client = $r;
                        self::$useNative = true;
                        return true;
                    }
                } catch (Throwable $e) {
                    error_log('HrRedis phpredis connect failed: ' . $e->getMessage());
                }
            }

            // 2. Fallback: lightweight persistent TCP stream (RESP protocol, zero dependencies)
            try {
                $target = strpos($host, '/') === 0
                    ? ('unix://' . $host)
                    : ('tcp://' . $host . ':' . ($port > 0 ? $port : 6379));
                $errno = 0;
                $errstr = '';
                $sock = @stream_socket_client($target, $errno, $errstr, 1.5, STREAM_CLIENT_CONNECT | STREAM_CLIENT_PERSISTENT);
                if (!is_resource($sock)) {
                    return false;
                }
                stream_set_timeout($sock, 1, 500000);
                self::$client = $sock;
                self::$useNative = false;

                if ($password !== '') {
                    self::respCommand(['AUTH', $password]);
                }
                if ($db > 0) {
                    self::respCommand(['SELECT', (string) $db]);
                }
                return true;
            } catch (Throwable $e) {
                self::$client = null;
                return false;
            }
        }

        private static function respCommand(array $args)
        {
            if (!is_resource(self::$client)) {
                return null;
            }
            $cmd = '*' . count($args) . "\r\n";
            foreach ($args as $arg) {
                $s = (string) $arg;
                $cmd .= '$' . strlen($s) . "\r\n" . $s . "\r\n";
            }
            if (@fwrite(self::$client, $cmd) === false) {
                self::$client = null;
                return null;
            }
            return self::respRead();
        }

        private static function respRead()
        {
            if (!is_resource(self::$client)) {
                return null;
            }
            $line = @fgets(self::$client);
            if ($line === false || $line === '') {
                return null;
            }
            $type = $line[0];
            $payload = substr($line, 1, -2);
            if ($type === '+') {
                return $payload;
            }
            if ($type === ':') {
                return (int) $payload;
            }
            if ($type === '-') {
                return null;
            }
            if ($type === '$') {
                $len = (int) $payload;
                if ($len < 0) {
                    return null;
                }
                $data = '';
                while (strlen($data) < $len + 2) {
                    $chunk = @fread(self::$client, ($len + 2) - strlen($data));
                    if ($chunk === false || $chunk === '') {
                        break;
                    }
                    $data .= $chunk;
                }
                return substr($data, 0, $len);
            }
            if ($type === '*') {
                $count = (int) $payload;
                if ($count < 0) {
                    return null;
                }
                $items = [];
                for ($i = 0; $i < $count; $i++) {
                    $items[] = self::respRead();
                }
                return $items;
            }
            return null;
        }

        public static function isAvailable(): bool
        {
            return self::connect();
        }

        public static function get(string $key): ?string
        {
            if (!self::connect()) {
                return null;
            }
            $fullKey = self::$prefix . $key;
            try {
                if (self::$useNative) {
                    $val = self::$client->get($fullKey);
                    return is_string($val) ? $val : null;
                }
                $val = self::respCommand(['GET', $fullKey]);
                return is_string($val) ? $val : null;
            } catch (Throwable $e) {
                return null;
            }
        }

        public static function set(string $key, string $value, int $ttlSeconds = 60): bool
        {
            if (!self::connect()) {
                return false;
            }
            $fullKey = self::$prefix . $key;
            $ttl = max(1, $ttlSeconds);
            try {
                if (self::$useNative) {
                    return (bool) self::$client->setex($fullKey, $ttl, $value);
                }
                $res = self::respCommand(['SETEX', $fullKey, (string) $ttl, $value]);
                return $res === 'OK';
            } catch (Throwable $e) {
                return false;
            }
        }

        public static function del(string $key): void
        {
            if (!self::connect()) {
                return;
            }
            $fullKey = self::$prefix . $key;
            try {
                if (self::$useNative) {
                    self::$client->del($fullKey);
                } else {
                    self::respCommand(['DEL', $fullKey]);
                }
            } catch (Throwable $e) {
                // Ignore cache delete errors.
            }
        }

        public static function delByPrefix(string $prefix): void
        {
            if (!self::connect()) {
                return;
            }
            $pattern = self::$prefix . $prefix . '*';
            try {
                if (self::$useNative) {
                    $keys = self::$client->keys($pattern);
                    if (is_array($keys) && !empty($keys)) {
                        self::$client->del($keys);
                    }
                } else {
                    $keys = self::respCommand(['KEYS', $pattern]);
                    if (is_array($keys) && !empty($keys)) {
                        self::respCommand(array_merge(['DEL'], $keys));
                    }
                }
            } catch (Throwable $e) {
                // Ignore cache clear errors.
            }
        }
    }
}

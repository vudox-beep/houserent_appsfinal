<?php
/**
 * MySQL Read Replica Router (HouseRent Africa)
 *
 * Configure one or more read replicas in config/config.php or .env:
 *   define('DB_READ_HOSTS', 'replica1.internal,replica2.internal'); // or DB_READ_HOST
 *   define('DB_READ_USER', 'readonly_user');   // optional (defaults to DB_USER)
 *   define('DB_READ_PASS', 'readonly_pass');   // optional (defaults to DB_PASS)
 *   define('DB_READ_NAME', 'atphieleqa_house');// optional (defaults to DB_NAME)
 *
 * Usage:
 *   $readPdo  = hr_db_read();  // Uses a healthy read replica, or falls back to primary $conn
 *   $writePdo = hr_db_write(); // Always uses primary $conn for INSERT/UPDATE/DELETE
 */

if (!function_exists('hr_db_write')) {
    function hr_db_write(): PDO
    {
        global $conn;
        if (!($conn instanceof PDO)) {
            throw new RuntimeException('Primary database connection is not initialized.');
        }
        return $conn;
    }
}

if (!function_exists('hr_db_read')) {
    function hr_db_read(): PDO
    {
        static $readConn = null;
        static $attempted = false;

        global $conn;
        if ($readConn instanceof PDO) {
            return $readConn;
        }
        if ($attempted) {
            return hr_db_write();
        }
        $attempted = true;

        $hostsRaw = '';
        if (defined('DB_READ_HOSTS') && trim((string) DB_READ_HOSTS) !== '') {
            $hostsRaw = trim((string) DB_READ_HOSTS);
        } elseif (defined('DB_READ_HOST') && trim((string) DB_READ_HOST) !== '') {
            $hostsRaw = trim((string) DB_READ_HOST);
        } else {
            $envHosts = getenv('DB_READ_HOSTS') ?: getenv('DB_READ_HOST') ?: '';
            $hostsRaw = trim((string) $envHosts);
        }

        if ($hostsRaw === '') {
            return hr_db_write();
        }

        $hosts = array_values(array_filter(array_map('trim', explode(',', $hostsRaw))));
        if (empty($hosts)) {
            return hr_db_write();
        }

        // Randomize order to load-balance across multiple read replicas
        if (count($hosts) > 1) {
            shuffle($hosts);
        }

        $dbName = defined('DB_READ_NAME') && trim((string) DB_READ_NAME) !== ''
            ? trim((string) DB_READ_NAME)
            : (defined('DB_NAME') ? (string) DB_NAME : (string) (getenv('DB_NAME') ?: 'atphieleqa_house'));
        $dbUser = defined('DB_READ_USER') && trim((string) DB_READ_USER) !== ''
            ? trim((string) DB_READ_USER)
            : (defined('DB_USER') ? (string) DB_USER : (string) (getenv('DB_USER') ?: 'root'));
        $dbPass = defined('DB_READ_PASS')
            ? (string) DB_READ_PASS
            : (defined('DB_PASS') ? (string) DB_PASS : (string) (getenv('DB_PASS') ?: ''));

        $readPort = defined('DB_READ_PORT') ? (int) DB_READ_PORT : 3306;
        $usePersistent = !defined('DB_PERSISTENT') || (bool) DB_PERSISTENT;

        foreach ($hosts as $replicaHost) {
            try {
                $dsn = 'mysql:host=' . $replicaHost
                    . ($readPort > 0 && $readPort !== 3306 ? ';port=' . $readPort : '')
                    . ';dbname=' . $dbName . ';charset=utf8mb4';
                $pdo = new PDO(
                    $dsn,
                    $dbUser,
                    $dbPass,
                    [
                        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
                        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
                        PDO::ATTR_PERSISTENT => $usePersistent,
                        PDO::ATTR_EMULATE_PREPARES => false,
                        PDO::ATTR_TIMEOUT => 3,
                    ]
                );
                $pdo->exec('SET NAMES utf8mb4');
                $readConn = $pdo;
                return $readConn;
            } catch (Throwable $e) {
                error_log('Read replica connection failed (' . $replicaHost . '): ' . $e->getMessage());
            }
        }

        // Seamless automatic failover to primary DB if all replicas are unreachable
        return hr_db_write();
    }
}

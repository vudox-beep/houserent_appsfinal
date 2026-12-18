<?php
/**
 * Rent Savings API entry (Play Store app → /api/rent_savings.php).
 * This thin file always sets JSON headers first so LiteSpeed never returns a blank HTML 500.
 */
define('RENT_SAVINGS_BOOTSTRAPPED', true);

ob_start();
@ini_set('display_errors', '0');
@ini_set('log_errors', '1');
error_reporting(E_ALL);

register_shutdown_function(function () {
    $err = error_get_last();
    if (! is_array($err)) {
        return;
    }
    $fatalTypes = array(E_ERROR, E_PARSE, E_CORE_ERROR, E_COMPILE_ERROR, E_USER_ERROR);
    if (! in_array((int) (isset($err['type']) ? $err['type'] : 0), $fatalTypes, true)) {
        return;
    }
    error_log('Rent Savings fatal error: '
        .(string) (isset($err['message']) ? $err['message'] : 'fatal')
        .' in '.(string) (isset($err['file']) ? $err['file'] : '')
        .':'.(int) (isset($err['line']) ? $err['line'] : 0));
    while (ob_get_level() > 0) {
        @ob_end_clean();
    }
    if (! headers_sent()) {
        header('Content-Type: application/json; charset=UTF-8');
        header('Access-Control-Allow-Origin: *');
        http_response_code(500);
    }
    echo json_encode(array(
        'status' => 'error',
        'message' => 'Rent Savings is temporarily unavailable.',
    ));
});

header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('Content-Type: application/json; charset=UTF-8');

$method = strtoupper((string) (isset($_SERVER['REQUEST_METHOD']) ? $_SERVER['REQUEST_METHOD'] : 'GET'));
if ($method === 'OPTIONS') {
    http_response_code(204);
    exit;
}

// Use the same signing key as php_backend/api/auth.php before loading settings
// that might otherwise define JWT_SECRET from a different fallback source.
$sharedJwtConfig = __DIR__ . '/../config/jwt.php';
if (is_file($sharedJwtConfig)) {
    require_once $sharedJwtConfig;
}

$configLoaded = false;
$configTried = array();
foreach (array(
    __DIR__ . '/../config/config.php',
    __DIR__ . '/../../config/config.php',
    __DIR__ . '/../house/config/config.php',
    __DIR__ . '/../../house/config/config.php',
    __DIR__ . '/../php_backend/config/config.php',
    dirname(__DIR__) . '/house/config/config.php',
) as $cfg) {
    $configTried[] = $cfg;
    if (is_file($cfg)) {
        require_once $cfg;
        $configLoaded = true;
        break;
    }
}

while (ob_get_level() > 0) {
    @ob_end_clean();
}
ob_start();
@ini_set('display_errors', '0');

if (! $configLoaded || ! defined('DB_HOST') || ! defined('DB_NAME') || ! defined('DB_USER') || ! defined('DB_PASS')) {
    while (ob_get_level() > 0) {
        @ob_end_clean();
    }
    http_response_code(500);
    echo json_encode(array(
        'status' => 'error',
        'message' => 'Rent Savings is temporarily unavailable.',
    ));
    exit;
}

if (! defined('JWT_SECRET')) {
    // Shared file used by login + Save Rent (preferred).
    foreach (array(
        __DIR__ . '/../config/jwt.php',
        __DIR__ . '/../../config/jwt.php',
        dirname(__DIR__) . '/config/jwt.php',
    ) as $jwtFile) {
        if (is_file($jwtFile)) {
            require_once $jwtFile;
            if (defined('JWT_SECRET') && trim((string) JWT_SECRET) !== '') {
                break;
            }
        }
    }
}

if (! defined('JWT_SECRET')) {
    $jwtFromEnv = getenv('JWT_SECRET');
    if ($jwtFromEnv === false || trim((string) $jwtFromEnv) === '') {
        $jwtFromEnv = '';
        if (isset($_SERVER['JWT_SECRET'])) {
            $jwtFromEnv = $_SERVER['JWT_SECRET'];
        } elseif (isset($_ENV['JWT_SECRET'])) {
            $jwtFromEnv = $_ENV['JWT_SECRET'];
        }
    }
    // Load short secrets too — login may use the same value (<32).
    foreach (array(
        __DIR__ . '/../.env',
        __DIR__ . '/../php_backend/.env',
        __DIR__ . '/../backend/.env',
        __DIR__ . '/../../php_backend/.env',
        dirname(__DIR__) . '/backend/.env',
        dirname(__DIR__) . '/php_backend/.env',
    ) as $envFile) {
        if ($jwtFromEnv !== '' && trim((string) $jwtFromEnv) !== '') {
            break;
        }
        if (! is_file($envFile) || ! is_readable($envFile)) {
            continue;
        }
        $lines = @file($envFile, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES);
        if (! is_array($lines)) {
            continue;
        }
        foreach ($lines as $line) {
            $line = trim((string) $line);
            if (strpos($line, 'JWT_SECRET=') === 0) {
                $jwtFromEnv = trim(substr($line, strlen('JWT_SECRET=')), " \t\"'");
                break;
            }
        }
    }
    $jwtFromEnv = trim((string) $jwtFromEnv);
    if ($jwtFromEnv !== '') {
        define('JWT_SECRET', $jwtFromEnv);
    }
}

// Master switch for the Rent Savings API.
if (! defined('RENT_SAVINGS_ENABLED')) {
    define('RENT_SAVINGS_ENABLED', true);
}

// Deploy check — open in browser: /api/rent_savings.php?health=1
$health = isset($_GET['health']) ? (string) $_GET['health'] : '';
if ($health === '1' || $health === 'true') {
    while (ob_get_level() > 0) {
        @ob_end_clean();
    }
    echo json_encode(array(
        'status' => 'success',
        'message' => 'Rent Savings entry OK',
        'enabled' => RENT_SAVINGS_ENABLED ? true : false,
    ));
    exit;
}

// Temporarily disabled for all app / web clients.
if (! RENT_SAVINGS_ENABLED) {
    while (ob_get_level() > 0) {
        @ob_end_clean();
    }
    header('Retry-After: 86400');
    http_response_code(503);
    echo json_encode(array(
        'status' => 'maintenance',
        'message' => 'Rent Savings is temporarily unavailable. Please try again later.',
    ));
    exit;
}

if (! defined('RENT_SAVINGS_REQUIRE_WITHDRAW_OTP')) {
    define('RENT_SAVINGS_REQUIRE_WITHDRAW_OTP', true);
}
if (! defined('RENT_SAVINGS_DEPOSITS_ENABLED')) {
    define('RENT_SAVINGS_DEPOSITS_ENABLED', true);
}
$depositSetting = filter_var(RENT_SAVINGS_DEPOSITS_ENABLED, FILTER_VALIDATE_BOOLEAN, FILTER_NULL_ON_FAILURE);
$RENT_SAVINGS_DEPOSITS_ON = $depositSetting === null
    ? (bool) RENT_SAVINGS_DEPOSITS_ENABLED
    : $depositSetting;
if (! defined('RENT_SAVINGS_IGNORE_LOCK')) {
    define('RENT_SAVINGS_IGNORE_LOCK', false);
}
if (! defined('RENT_SAVINGS_REPAIR_FAILED_WITHDRAWALS')) {
    define('RENT_SAVINGS_REPAIR_FAILED_WITHDRAWALS', false);
}
if (! defined('RENT_SAVINGS_MAX_DEPOSIT')) {
    define('RENT_SAVINGS_MAX_DEPOSIT', 50000.00);
}
if (! defined('RENT_SAVINGS_MAX_WITHDRAW')) {
    define('RENT_SAVINGS_MAX_WITHDRAW', 50000.00);
}
if (! defined('RENT_SAVINGS_PAY_LINK_TTL')) {
    define('RENT_SAVINGS_PAY_LINK_TTL', 172800);
}
if (! defined('RENT_SAVINGS_PLATFORM_FEE')) {
    define('RENT_SAVINGS_PLATFORM_FEE', 20.00);
}
if (! defined('RENT_SAVINGS_LENCO_FEE')) {
    define('RENT_SAVINGS_LENCO_FEE', 8.50);
}
if (! defined('RENT_SAVINGS_WITHDRAWAL_FEE')) {
    define(
        'RENT_SAVINGS_WITHDRAWAL_FEE',
        (float) RENT_SAVINGS_PLATFORM_FEE + (float) RENT_SAVINGS_LENCO_FEE
    );
}
if (! defined('RENT_SAVINGS_FULL_FEE_SINCE')) {
    define('RENT_SAVINGS_FULL_FEE_SINCE', '2026-08-06 12:10:00');
}

$core = __DIR__ . '/rent_savings_core.php';
if (! is_file($core)) {
    while (ob_get_level() > 0) {
        @ob_end_clean();
    }
    http_response_code(500);
    echo json_encode(array(
        'status' => 'error',
        'message' => 'Rent Savings is temporarily unavailable.',
    ));
    exit;
}

require $core;

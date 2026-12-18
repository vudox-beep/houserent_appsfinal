<?php
/**
 * Mobile app → Activity Logs (admin panel).
 * POST JSON: { "action": "page_view|logout|...", "description": "...", "screen": "/rent-savings" }
 */
require_once __DIR__ . '/cors.php';
require_once __DIR__ . '/db.php';
require_once __DIR__ . '/auth.php';

header('Content-Type: application/json; charset=UTF-8');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(204);
    exit;
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['status' => 'error', 'message' => 'POST required']);
    exit;
}

$user = verifyToken();
if (!$user) {
    http_response_code(401);
    echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
    exit;
}

$raw = file_get_contents('php://input');
$data = json_decode($raw ?: '', true);
if (!is_array($data)) {
    $data = $_POST;
}

$action = strtolower(trim((string) ($data['action'] ?? '')));
$description = trim((string) ($data['description'] ?? ''));
$screen = trim((string) ($data['screen'] ?? ''));

$allowedActions = [
    'page_view',
    'login',
    'logout',
    'register',
    'deposit',
    'withdraw',
    'payment',
    'view_property',
    'save_property',
    'contact_unlock',
    'open_chat',
    'moving_booking',
    'buy_tokens',
    'update_profile',
    'app_open',
    'search',
    'other',
];

if ($action === '' || !in_array($action, $allowedActions, true)) {
    http_response_code(422);
    echo json_encode(['status' => 'error', 'message' => 'Invalid action']);
    exit;
}

// Simple per-user rate limit (file-based if available).
try {
    if (is_file(__DIR__ . '/includes/RateLimiter.php') && is_file(__DIR__ . '/includes/client_ip.php')) {
        require_once __DIR__ . '/includes/RateLimiter.php';
        require_once __DIR__ . '/includes/client_ip.php';
        $limiter = new RateLimiter(120, 600);
        $key = 'app_activity_' . (int) $user['id'];
        if ($limiter->isBlocked($key)) {
            http_response_code(429);
            echo json_encode(['status' => 'error', 'message' => 'Too many activity events']);
            exit;
        }
        $limiter->record($key);
    }
} catch (Throwable $e) {
    // continue without rate limit
}

$userId = (int) $user['id'];
$role = (string) ($user['role'] ?? 'user');

$name = '';
$email = '';
try {
    $stmt = $conn->prepare('SELECT name, email FROM users WHERE id = ? LIMIT 1');
    $stmt->execute([$userId]);
    $row = $stmt->fetch(PDO::FETCH_ASSOC);
    if ($row) {
        $name = (string) ($row['name'] ?? '');
        $email = (string) ($row['email'] ?? '');
    }
} catch (Throwable $e) {
    // ignore
}

$screenLabels = [
    '/' => 'Splash',
    '/welcome' => 'Welcome',
    '/home' => 'Home',
    '/login' => 'Login',
    '/register' => 'Register',
    '/tenant-dashboard' => 'Tenant dashboard',
    '/dealer-dashboard' => 'Dealer dashboard',
    '/driver-dashboard' => 'Driver dashboard',
    '/rent-savings' => 'Rent Savings',
    '/tenant-rent-support' => 'Rent support',
    '/moving' => 'Moving marketplace',
    '/notifications' => 'Notifications',
    '/tenant-requests' => 'Tenant requests',
    '/search-results' => 'Search results',
    '/near-me' => 'Near me map',
    '/video-walkthroughs' => 'Video walkthroughs',
    '/rental-leases' => 'Rental leases',
];

$screenLabel = $screenLabels[$screen] ?? ($screen !== '' ? trim($screen, '/') : 'App');
if ($description === '') {
    $who = $name !== '' ? $name : ('User #' . $userId);
    $roleLabel = $role === 'user' ? 'tenant' : $role;
    if ($action === 'page_view') {
        $description = sprintf('%s (%s) opened %s in the mobile app', $who, $roleLabel, $screenLabel);
    } elseif ($action === 'logout') {
        $description = sprintf('%s (%s) logged out of the mobile app', $who, $email !== '' ? $email : $roleLabel);
    } else {
        $description = sprintf('%s performed %s in the mobile app', $who, $action);
    }
}

$ip = 'unknown';
if (function_exists('hr_client_ip')) {
    $ip = hr_client_ip();
} elseif (!empty($_SERVER['HTTP_CF_CONNECTING_IP'])) {
    $ip = trim((string) $_SERVER['HTTP_CF_CONNECTING_IP']);
} elseif (!empty($_SERVER['REMOTE_ADDR'])) {
    $ip = trim((string) $_SERVER['REMOTE_ADDR']);
}
$ua = substr(trim((string) ($_SERVER['HTTP_USER_AGENT'] ?? 'HouseRent App')), 0, 255);
$pageUrl = $screen !== '' ? ('app:' . $screen) : 'app';

$logged = false;

// Prefer website ActivityLogger when deployed beside php_backend.
foreach ([
    __DIR__ . '/../../house/includes/ActivityLogger.php',
    __DIR__ . '/../../../house/includes/ActivityLogger.php',
    dirname(__DIR__, 2) . '/house/includes/ActivityLogger.php',
] as $loggerFile) {
    if (!is_file($loggerFile)) {
        continue;
    }
    try {
        require_once $loggerFile;
        $logger = new ActivityLogger();
        $logged = (bool) $logger->log($userId, $role, $action, $description, [
            'user_name' => $name,
            'user_email' => $email,
            'source' => 'mobile_app',
            'page_url' => $pageUrl,
            'request_method' => 'APP',
            'ip_address' => $ip,
            'user_agent' => $ua,
        ]);
        break;
    } catch (Throwable $e) {
        $logged = false;
    }
}

if (!$logged) {
    try {
        // Ensure richer columns exist (safe no-op if already present).
        foreach ([
            'user_name VARCHAR(150) NULL',
            'user_email VARCHAR(190) NULL',
            'source VARCHAR(40) NULL',
            'page_url VARCHAR(500) NULL',
            'request_method VARCHAR(10) NULL',
            'user_agent VARCHAR(255) NULL',
        ] as $colDef) {
            $col = strtok($colDef, ' ');
            $check = $conn->query("SHOW COLUMNS FROM activity_logs LIKE " . $conn->quote($col));
            if ($check && !$check->fetch(PDO::FETCH_ASSOC)) {
                $conn->exec("ALTER TABLE activity_logs ADD COLUMN {$colDef}");
            }
        }

        $stmt = $conn->prepare(
            'INSERT INTO activity_logs
             (user_id, user_role, user_name, user_email, action, description, source, page_url, request_method, ip_address, user_agent)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'
        );
        $logged = $stmt->execute([
            $userId,
            $role,
            $name !== '' ? $name : null,
            $email !== '' ? $email : null,
            $action,
            $description,
            'mobile_app',
            $pageUrl,
            'APP',
            $ip,
            $ua,
        ]);
    } catch (Throwable $e) {
        try {
            $stmt = $conn->prepare(
                'INSERT INTO activity_logs (user_id, user_role, action, description, ip_address)
                 VALUES (?, ?, ?, ?, ?)'
            );
            $logged = $stmt->execute([$userId, $role, $action, $description, $ip]);
        } catch (Throwable $e2) {
            http_response_code(500);
            echo json_encode(['status' => 'error', 'message' => 'Could not write activity log']);
            exit;
        }
    }
}

echo json_encode([
    'status' => $logged ? 'success' : 'error',
    'message' => $logged ? 'Logged' : 'Not logged',
]);

<?php 
require_once '../cors.php'; 
require_once '../db.php'; 
require_once '../auth.php'; 

// --- Rate Limiting Start ---
if (is_file(__DIR__ . '/../includes/RateLimiter.php')) {
    require_once __DIR__ . '/../includes/RateLimiter.php';
}
if (is_file(__DIR__ . '/../includes/client_ip.php')) {
    require_once __DIR__ . '/../includes/client_ip.php';
}

$limiter = null;
$emailLimiter = null;
$ip = function_exists('hr_client_ip')
    ? hr_client_ip()
    : ($_SERVER['REMOTE_ADDR'] ?? 'unknown');
$rawInput = file_get_contents("php://input");
$data = json_decode($rawInput);
$emailKey = '';
if (is_object($data) && isset($data->email)) {
    $emailKey = strtolower(trim((string) $data->email));
}

if (class_exists('RateLimiter')) {
    try {
        $limiter = new RateLimiter(5, 900);
        $emailLimiter = new RateLimiter(12, 900);
        if (
            $limiter->isBlocked($ip . '_login') ||
            ($emailKey !== '' && $emailLimiter->isBlocked('email_' . $emailKey . '_login'))
        ) {
            http_response_code(200);
            echo json_encode([
                'status' => 'error',
                'message' => 'Too many failed login attempts. Please try again in 15 minutes.',
                'code' => 'rate_limited'
            ]);
            exit();
        }
    } catch (Throwable $e) {
        $limiter = null;
        $emailLimiter = null;
    }
}
// --- Rate Limiting End ---

if ($_SERVER['REQUEST_METHOD'] !== 'POST') { 
    http_response_code(405); 
    exit(); 
} 

if (!is_object($data) || !isset($data->email) || !isset($data->password)) { 
    http_response_code(400); 
    echo json_encode(["message" => "Incomplete data"]); 
    exit(); 
} 

try { 
    $stmt = $conn->prepare("SELECT * FROM users WHERE email = ?"); 
    $stmt->execute([$data->email]); 
    
    if ($stmt->rowCount() == 0) { 
        if ($limiter) {
            try { $limiter->record($ip . '_login'); } catch (Throwable $e) {}
        }
        if ($emailLimiter && $emailKey !== '') {
            try { $emailLimiter->record('email_' . $emailKey . '_login'); } catch (Throwable $e) {}
        }
        http_response_code(200); 
        echo json_encode([
            "status" => "error",
            "message" => "Invalid email or password",
            "code" => "invalid_credentials"
        ]); 
        exit(); 
    } 

    $user = $stmt->fetch(); 

    if (password_verify($data->password, $user['password'])) { 
        // Block admin and internal staff accounts from logging in via the mobile app API.
        $userRoleNormalized = strtolower(trim((string) ($user['role'] ?? '')));
        if (in_array($userRoleNormalized, ['admin', 'staff_admin', 'it_support', 'call_center'], true)) {
            error_log('Blocked mobile API login attempt for ' . $userRoleNormalized . ' account: ' . ($user['email'] ?? 'unknown') . ' from IP ' . $ip);
            http_response_code(403);
            echo json_encode([
                "status" => "error",
                "message" => "Admin and staff accounts cannot log in on the mobile app. Please use the web portal.",
                "code" => "admin_app_login_blocked"
            ]);
            exit();
        }

        // Check if banned 
        if (isset($user['is_banned']) && $user['is_banned'] == 1) { 
            http_response_code(200); 
            echo json_encode([ 
                "status" => "error", 
                "message" => "Your account has been banned.", 
                "code" => "banned" 
            ]); 
            exit(); 
        } 

        // Check if email verified 
        // If verification_token is NOT null/empty, it means they haven't clicked the link in their email yet! 
        if (!empty($user['verification_token'])) { 
            http_response_code(200); 
            echo json_encode([ 
                "status" => "error", 
                "message" => "Please verify your email address before logging in.", 
                "code" => "email_unverified" 
            ]); 
            exit(); 
        } 

        // Two-Factor Authentication (2FA) gate when enabled by the user.
        if (!empty($user['two_factor_enabled']) && (int) $user['two_factor_enabled'] === 1) {
            if (is_file(__DIR__ . '/../includes/two_factor_helpers.php')) {
                require_once __DIR__ . '/../includes/two_factor_helpers.php';
                $created2fa = hr_2fa_create_code($conn, (int) $user['id'], 'login_2fa');
                $sent2fa = hr_2fa_send_code_email(
                    (string) $user['email'],
                    (string) ($user['name'] ?? ''),
                    $created2fa['code'],
                    'login_2fa'
                );
                if (!$sent2fa) {
                    http_response_code(200);
                    echo json_encode([
                        "status" => "error",
                        "message" => "Could not send your 2FA security code. Please try again.",
                        "code" => "two_factor_send_failed"
                    ]);
                    exit();
                }
                http_response_code(200);
                echo json_encode([
                    "status" => "2fa_required",
                    "requires_2fa" => true,
                    "challenge_token" => $created2fa['challenge_token'],
                    "email_masked" => hr_2fa_mask_email((string) $user['email']),
                    "message" => "Enter the 6-digit security code sent to your email."
                ]);
                exit();
            }
        }

        $sub_status = 'inactive'; 
        if ($user['role'] === 'dealer') { 
            $subStmt = $conn->prepare("SELECT subscription_status, subscription_expiry FROM dealers WHERE user_id = ?"); 
            $subStmt->execute([$user['id']]); 
            $dealerData = $subStmt->fetch(PDO::FETCH_ASSOC); 
            
            if ($dealerData) { 
                $sub_status = $dealerData['subscription_status']; 
                $expiry = $dealerData['subscription_expiry']; 
                if ($sub_status === 'active' && !empty($expiry) && strtotime($expiry) < time()) { 
                    $sub_status = 'expired'; 
                    $upd = $conn->prepare("UPDATE dealers SET subscription_status = 'expired' WHERE user_id = ?"); 
                    $upd->execute([$user['id']]); 
                } 
            } 
            // We no longer block login for inactive subscriptions. 
            // The frontend dashboard will handle the lockout UI. 
        } elseif ($user['role'] === 'agent') {
            try {
                $subStmt = $conn->prepare("SELECT subscription_status, subscription_expiry FROM agents WHERE user_id = ? LIMIT 1");
                $subStmt->execute([$user['id']]);
                $agentData = $subStmt->fetch(PDO::FETCH_ASSOC);
                if ($agentData) {
                    $sub_status = $agentData['subscription_status'] ?? 'inactive';
                    $expiry = $agentData['subscription_expiry'] ?? null;
                    if ($sub_status === 'active' && !empty($expiry) && strtotime((string)$expiry) < time()) {
                        $sub_status = 'expired';
                        $conn->prepare("UPDATE agents SET subscription_status = 'expired' WHERE user_id = ?")
                            ->execute([$user['id']]);
                    }
                }
            } catch (Throwable $e) {
                $sub_status = 'inactive';
            }
        } elseif ($user['role'] === 'company') {
            try {
                $subStmt = $conn->prepare("SELECT subscription_status, subscription_expiry FROM private_companies WHERE user_id = ? LIMIT 1");
                $subStmt->execute([$user['id']]);
                $companyData = $subStmt->fetch(PDO::FETCH_ASSOC);
                if ($companyData) {
                    $sub_status = $companyData['subscription_status'] ?? 'inactive';
                    $expiry = $companyData['subscription_expiry'] ?? null;
                    if ($sub_status === 'active' && !empty($expiry) && strtotime((string)$expiry) < time()) {
                        $sub_status = 'expired';
                        $conn->prepare("UPDATE private_companies SET subscription_status = 'expired' WHERE user_id = ?")
                            ->execute([$user['id']]);
                    }
                }
            } catch (Throwable $e) {
                $sub_status = 'inactive';
            }
        }

        // Added for drivers only — same email/password login as everyone else.
        $driver = null;
        if ($user['role'] === 'driver') {
            $drvStmt = $conn->prepare("SELECT vehicle_type, vehicle_capacity, vehicle_plate, service_area, availability_status, booking_tokens FROM drivers WHERE user_id = ? LIMIT 1");
            $drvStmt->execute([$user['id']]);
            $driver = $drvStmt->fetch(PDO::FETCH_ASSOC) ?: null;
        }

        $token = generateToken($user['id'], $user['role']); 
        
        $response = [ 
            "status" => "success", 
            "id" => $user['id'], 
            "name" => $user['name'], 
            "email" => $user['email'], 
            "role" => $user['role'], 
            "identity_verified" => $user['identity_verified'] ?? 0, 
            "subscription_status" => $sub_status, 
            "token" => $token, 
            "user" => [ 
                "id" => $user['id'], 
                "name" => $user['name'], 
                "email" => $user['email'], 
                "role" => $user['role'], 
                "identity_verified" => $user['identity_verified'] ?? 0, 
                "subscription_status" => $sub_status, 
                "token" => $token 
            ] 
        ];

        // Extra fields only when this account is a driver.
        if ($driver !== null) {
            $response["driver"] = $driver;
            $response["user"]["driver"] = $driver;
        }

        $limiter->clear($ip . '_login');
        if ($emailKey !== '') {
            $emailLimiter->clear('email_' . $emailKey . '_login');
        }

        // Activity Logs: app login (shows as Mobile app on admin logs page).
        try {
            $loginName = trim((string) ($user['name'] ?? 'User'));
            $loginEmail = trim((string) ($user['email'] ?? ''));
            $loginRole = (string) ($user['role'] ?? 'user');
            $loginDesc = sprintf(
                '%s (%s) logged in on the mobile app as %s',
                $loginName !== '' ? $loginName : 'User',
                $loginEmail !== '' ? $loginEmail : ('ID #' . (int) $user['id']),
                $loginRole === 'user' ? 'tenant' : $loginRole
            );
            $ua = substr(trim((string) ($_SERVER['HTTP_USER_AGENT'] ?? 'HouseRent App')), 0, 255);
            $loggedApp = false;
            foreach ([
                __DIR__ . '/../../../house/includes/ActivityLogger.php',
                __DIR__ . '/../../../../house/includes/ActivityLogger.php',
            ] as $loggerFile) {
                if (!is_file($loggerFile)) {
                    continue;
                }
                require_once $loggerFile;
                $logger = new ActivityLogger();
                $loggedApp = (bool) $logger->log((int) $user['id'], $loginRole, 'login', $loginDesc, [
                    'user_name' => $loginName,
                    'user_email' => $loginEmail,
                    'source' => 'mobile_app',
                    'page_url' => 'app:/login',
                    'request_method' => 'APP',
                    'ip_address' => $ip,
                    'user_agent' => $ua,
                ]);
                break;
            }
            if (!$loggedApp) {
                try {
                    $conn->exec("CREATE TABLE IF NOT EXISTS activity_logs (
                        id INT AUTO_INCREMENT PRIMARY KEY,
                        user_id INT NULL,
                        user_role VARCHAR(50) NULL,
                        user_name VARCHAR(150) NULL,
                        user_email VARCHAR(190) NULL,
                        action VARCHAR(255) NOT NULL,
                        description TEXT NULL,
                        source VARCHAR(40) NULL,
                        page_url VARCHAR(500) NULL,
                        request_method VARCHAR(10) NULL,
                        ip_address VARCHAR(45) NULL,
                        user_agent VARCHAR(255) NULL,
                        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
                    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
                } catch (Throwable $e) {
                    // table may already exist
                }
                $ins = $conn->prepare(
                    'INSERT INTO activity_logs
                     (user_id, user_role, user_name, user_email, action, description, source, page_url, request_method, ip_address, user_agent)
                     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)'
                );
                $ins->execute([
                    (int) $user['id'],
                    $loginRole,
                    $loginName !== '' ? $loginName : null,
                    $loginEmail !== '' ? $loginEmail : null,
                    'login',
                    $loginDesc,
                    'mobile_app',
                    'app:/login',
                    'APP',
                    $ip,
                    $ua,
                ]);
            }
        } catch (Throwable $e) {
            error_log('App login activity log failed: ' . $e->getMessage());
        }

        http_response_code(200); 
        echo json_encode($response); 
    } else { 
        if ($limiter) {
            try { $limiter->record($ip . '_login'); } catch (Throwable $e) {}
        }
        if ($emailLimiter && $emailKey !== '') {
            try { $emailLimiter->record('email_' . $emailKey . '_login'); } catch (Throwable $e) {}
        }
        http_response_code(200); 
        echo json_encode([
            "status" => "error",
            "message" => "Invalid email or password",
            "code" => "invalid_credentials"
        ]); 
    } 
} catch (Exception $e) { 
    http_response_code(500); 
    echo json_encode(["message" => "Server error"]); 
} 
?>

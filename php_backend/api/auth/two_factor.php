<?php
require_once __DIR__ . '/../cors.php';
require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../auth.php';
require_once __DIR__ . '/../includes/two_factor_helpers.php';

if (is_file(__DIR__ . '/../includes/RateLimiter.php')) {
    require_once __DIR__ . '/../includes/RateLimiter.php';
}
if (is_file(__DIR__ . '/../includes/client_ip.php')) {
    require_once __DIR__ . '/../includes/client_ip.php';
}

header('Content-Type: application/json; charset=UTF-8');

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'OPTIONS') {
    http_response_code(200);
    exit;
}

$input = json_decode(file_get_contents('php://input'), true);
if (!is_array($input) || empty($input)) {
    $input = $_POST;
}
$action = strtolower(trim((string) ($input['action'] ?? $_GET['action'] ?? 'status')));

function hr_2fa_rate_limit(string $key, int $limit, int $windowSec): void
{
    if (!class_exists('RateLimiter')) {
        return;
    }
    try {
        $limiter = new RateLimiter($limit, $windowSec);
        if (!$limiter->check($key)) {
            http_response_code(429);
            echo json_encode([
                'status' => 'error',
                'message' => 'Too many security requests. Please wait a few minutes and try again.',
            ]);
            exit;
        }
    } catch (Throwable $e) {
        // Ignore storage issues.
    }
}

function hr_2fa_build_login_response(PDO $conn, array $user): array
{
    $roleLower = strtolower(trim((string) ($user['role'] ?? '')));
    if (in_array($roleLower, ['admin', 'staff_admin', 'it_support', 'call_center'], true)) {
        http_response_code(403);
        echo json_encode([
            'status' => 'error',
            'message' => 'Admin and staff accounts cannot log in on the mobile app. Please use the web portal.',
            'code' => 'admin_app_login_blocked',
        ]);
        exit;
    }

    $sub_status = 'inactive';
    if ($user['role'] === 'dealer') {
        $subStmt = $conn->prepare('SELECT subscription_status, subscription_expiry FROM dealers WHERE user_id = ?');
        $subStmt->execute([$user['id']]);
        $dealerData = $subStmt->fetch(PDO::FETCH_ASSOC);
        if ($dealerData) {
            $sub_status = $dealerData['subscription_status'];
            $expiry = $dealerData['subscription_expiry'];
            if ($sub_status === 'active' && !empty($expiry) && strtotime($expiry) < time()) {
                $sub_status = 'expired';
                $conn->prepare("UPDATE dealers SET subscription_status = 'expired' WHERE user_id = ?")
                    ->execute([$user['id']]);
            }
        }
    } elseif ($user['role'] === 'agent') {
        try {
            $subStmt = $conn->prepare('SELECT subscription_status, subscription_expiry FROM agents WHERE user_id = ? LIMIT 1');
            $subStmt->execute([$user['id']]);
            $agentData = $subStmt->fetch(PDO::FETCH_ASSOC);
            if ($agentData) {
                $sub_status = $agentData['subscription_status'] ?? 'inactive';
                $expiry = $agentData['subscription_expiry'] ?? null;
                if ($sub_status === 'active' && !empty($expiry) && strtotime((string) $expiry) < time()) {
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
            $subStmt = $conn->prepare('SELECT subscription_status, subscription_expiry FROM private_companies WHERE user_id = ? LIMIT 1');
            $subStmt->execute([$user['id']]);
            $companyData = $subStmt->fetch(PDO::FETCH_ASSOC);
            if ($companyData) {
                $sub_status = $companyData['subscription_status'] ?? 'inactive';
                $expiry = $companyData['subscription_expiry'] ?? null;
                if ($sub_status === 'active' && !empty($expiry) && strtotime((string) $expiry) < time()) {
                    $sub_status = 'expired';
                    $conn->prepare("UPDATE private_companies SET subscription_status = 'expired' WHERE user_id = ?")
                        ->execute([$user['id']]);
                }
            }
        } catch (Throwable $e) {
            $sub_status = 'inactive';
        }
    }

    $driver = null;
    if ($user['role'] === 'driver') {
        $drvStmt = $conn->prepare('SELECT vehicle_type, vehicle_capacity, vehicle_plate, service_area, availability_status, booking_tokens FROM drivers WHERE user_id = ? LIMIT 1');
        $drvStmt->execute([$user['id']]);
        $driver = $drvStmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }

    $token = generateToken($user['id'], $user['role']);

    $response = [
        'status' => 'success',
        'id' => $user['id'],
        'name' => $user['name'],
        'email' => $user['email'],
        'role' => $user['role'],
        'identity_verified' => $user['identity_verified'] ?? 0,
        'two_factor_enabled' => (int) ($user['two_factor_enabled'] ?? 1),
        'subscription_status' => $sub_status,
        'token' => $token,
        'user' => [
            'id' => $user['id'],
            'name' => $user['name'],
            'email' => $user['email'],
            'phone' => $user['phone'] ?? '',
            'role' => $user['role'],
            'identity_verified' => $user['identity_verified'] ?? 0,
            'two_factor_enabled' => (int) ($user['two_factor_enabled'] ?? 1),
            'subscription_status' => $sub_status,
            'token' => $token,
        ],
    ];
    if ($driver !== null) {
        $response['driver'] = $driver;
        $response['user']['driver'] = $driver;
    }
    return $response;
}

try {
    hr_2fa_ensure_schema($conn);
    $ip = function_exists('hr_client_ip') ? hr_client_ip() : ($_SERVER['REMOTE_ADDR'] ?? 'unknown');

    // Step-2 Login Verification (uses challenge_token instead of JWT because JWT hasn't been issued yet).
    if ($action === 'verify_login') {
        hr_2fa_rate_limit('2fa_verify_ip_' . $ip, 15, 600);
        $challengeToken = trim((string) ($input['challenge_token'] ?? ''));
        $code = trim((string) ($input['code'] ?? ''));

        if ($challengeToken === '' || $code === '') {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'Security code is required.']);
            exit;
        }

        $stmt = $conn->prepare('
            SELECT user_id FROM user_two_factor_codes
            WHERE challenge_token = ? AND purpose = "login_2fa"
            ORDER BY id DESC LIMIT 1
        ');
        $stmt->execute([$challengeToken]);
        $row = $stmt->fetch(PDO::FETCH_ASSOC);
        if (!$row) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'Login session expired. Please sign in again.']);
            exit;
        }

        $userId = (int) $row['user_id'];
        $verify = hr_2fa_verify_code($conn, $userId, 'login_2fa', $code, $challengeToken);
        if (!$verify['ok']) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => $verify['message']]);
            exit;
        }

        $uStmt = $conn->prepare('SELECT * FROM users WHERE id = ? LIMIT 1');
        $uStmt->execute([$userId]);
        $user = $uStmt->fetch(PDO::FETCH_ASSOC);
        if (!$user || (!empty($user['is_banned']) && (int) $user['is_banned'] === 1)) {
            http_response_code(403);
            echo json_encode(['status' => 'error', 'message' => 'Account unavailable.']);
            exit;
        }

        echo json_encode(hr_2fa_build_login_response($conn, $user));
        exit;
    }

    if ($action === 'resend_login') {
        hr_2fa_rate_limit('2fa_resend_ip_' . $ip, 5, 600);
        $challengeToken = trim((string) ($input['challenge_token'] ?? ''));
        if ($challengeToken === '') {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'Login session expired. Please sign in again.']);
            exit;
        }

        $stmt = $conn->prepare('
            SELECT user_id FROM user_two_factor_codes
            WHERE challenge_token = ? AND purpose = "login_2fa" AND created_at >= DATE_SUB(NOW(), INTERVAL 30 MINUTE)
            ORDER BY id DESC LIMIT 1
        ');
        $stmt->execute([$challengeToken]);
        $row = $stmt->fetch(PDO::FETCH_ASSOC);
        if (!$row) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'Login session expired. Please sign in again.']);
            exit;
        }

        $userId = (int) $row['user_id'];
        $uStmt = $conn->prepare('SELECT id, name, email FROM users WHERE id = ? LIMIT 1');
        $uStmt->execute([$userId]);
        $user = $uStmt->fetch(PDO::FETCH_ASSOC);
        if (!$user) {
            http_response_code(404);
            echo json_encode(['status' => 'error', 'message' => 'Account not found.']);
            exit;
        }

        $created = hr_2fa_create_code($conn, $userId, 'login_2fa');
        $sent = hr_2fa_send_code_email((string) $user['email'], (string) ($user['name'] ?? ''), $created['code'], 'login_2fa');
        if (!$sent) {
            http_response_code(500);
            echo json_encode(['status' => 'error', 'message' => 'Could not send security code right now. Please try again.']);
            exit;
        }

        echo json_encode([
            'status' => 'success',
            'challenge_token' => $created['challenge_token'],
            'email_masked' => hr_2fa_mask_email((string) $user['email']),
            'message' => 'A new 6-digit security code has been sent to your email.',
        ]);
        exit;
    }

    // All profile 2FA actions require a verified JWT.
    $authUser = verifyToken();
    if (!is_array($authUser) || empty($authUser['id'])) {
        http_response_code(401);
        echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
        exit;
    }
    $userId = (int) $authUser['id'];

    $uStmt = $conn->prepare('SELECT id, name, email, password, two_factor_enabled FROM users WHERE id = ? LIMIT 1');
    $uStmt->execute([$userId]);
    $user = $uStmt->fetch(PDO::FETCH_ASSOC);
    if (!$user) {
        http_response_code(404);
        echo json_encode(['status' => 'error', 'message' => 'Account not found.']);
        exit;
    }

    $enabled = !empty($user['two_factor_enabled']) && (int) $user['two_factor_enabled'] === 1;
    $masked = hr_2fa_mask_email((string) ($user['email'] ?? ''));

    if ($action === 'status') {
        echo json_encode([
            'status' => 'success',
            'enabled' => $enabled,
            'email_masked' => $masked,
        ]);
        exit;
    }

    if ($action === 'request_enable') {
        hr_2fa_rate_limit('2fa_enable_' . $userId, 5, 600);
        if ($enabled) {
            echo json_encode(['status' => 'success', 'enabled' => true, 'message' => 'Two-Factor Authentication is already enabled.']);
            exit;
        }
        $created = hr_2fa_create_code($conn, $userId, 'enable_2fa');
        $sent = hr_2fa_send_code_email((string) $user['email'], (string) ($user['name'] ?? ''), $created['code'], 'enable_2fa');
        if (!$sent) {
            http_response_code(500);
            echo json_encode(['status' => 'error', 'message' => 'Could not send security code email. Please try again.']);
            exit;
        }
        echo json_encode([
            'status' => 'success',
            'email_masked' => $masked,
            'message' => "A 6-digit security code was sent to {$masked}.",
        ]);
        exit;
    }

    if ($action === 'confirm_enable') {
        hr_2fa_rate_limit('2fa_confirm_' . $userId, 10, 600);
        $code = trim((string) ($input['code'] ?? ''));
        $verify = hr_2fa_verify_code($conn, $userId, 'enable_2fa', $code);
        if (!$verify['ok']) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => $verify['message']]);
            exit;
        }
        $conn->prepare('UPDATE users SET two_factor_enabled = 1 WHERE id = ?')->execute([$userId]);
        echo json_encode([
            'status' => 'success',
            'enabled' => true,
            'email_masked' => $masked,
            'message' => 'Two-Factor Authentication is now enabled on your account.',
        ]);
        exit;
    }

    if ($action === 'request_disable') {
        hr_2fa_rate_limit('2fa_disable_' . $userId, 5, 600);
        if (!$enabled) {
            echo json_encode(['status' => 'success', 'enabled' => false, 'message' => 'Two-Factor Authentication is already turned off.']);
            exit;
        }
        $created = hr_2fa_create_code($conn, $userId, 'disable_2fa');
        $sent = hr_2fa_send_code_email((string) $user['email'], (string) ($user['name'] ?? ''), $created['code'], 'disable_2fa');
        if (!$sent) {
            http_response_code(500);
            echo json_encode(['status' => 'error', 'message' => 'Could not send security code email. Please try again.']);
            exit;
        }
        echo json_encode([
            'status' => 'success',
            'email_masked' => $masked,
            'message' => "Enter the 6-digit code sent to {$masked} to turn off 2FA.",
        ]);
        exit;
    }

    if ($action === 'confirm_disable') {
        hr_2fa_rate_limit('2fa_confirm_' . $userId, 10, 600);
        $code = trim((string) ($input['code'] ?? ''));
        $verify = hr_2fa_verify_code($conn, $userId, 'disable_2fa', $code);
        if (!$verify['ok']) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => $verify['message']]);
            exit;
        }
        $conn->prepare('UPDATE users SET two_factor_enabled = 0 WHERE id = ?')->execute([$userId]);
        echo json_encode([
            'status' => 'success',
            'enabled' => false,
            'email_masked' => $masked,
            'message' => 'Two-Factor Authentication has been turned off.',
        ]);
        exit;
    }

    if ($action === 'request_password_change') {
        hr_2fa_rate_limit('pw_change_req_' . $userId, 5, 600);
        $currentPassword = (string) ($input['current_password'] ?? '');
        $newPassword = (string) ($input['new_password'] ?? '');

        if ($currentPassword === '' || $newPassword === '') {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'Current password and new password are required.']);
            exit;
        }
        if (!password_verify($currentPassword, (string) ($user['password'] ?? ''))) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'Current password is incorrect.']);
            exit;
        }
        if (strlen($newPassword) < 8 || !preg_match('/[A-Za-z]/', $newPassword) || !preg_match('/\d/', $newPassword)) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'New password must be at least 8 characters and include a letter and a number.']);
            exit;
        }
        if ($currentPassword === $newPassword) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'New password must be different from your current password.']);
            exit;
        }

        $created = hr_2fa_create_code($conn, $userId, 'change_password');
        $sent = hr_2fa_send_code_email((string) $user['email'], (string) ($user['name'] ?? ''), $created['code'], 'change_password');
        if (!$sent) {
            http_response_code(500);
            echo json_encode(['status' => 'error', 'message' => 'Could not send security code email. Please try again.']);
            exit;
        }

        echo json_encode([
            'status' => 'success',
            'email_masked' => $masked,
            'message' => "A 6-digit security code was sent to {$masked}.",
        ]);
        exit;
    }

    if ($action === 'confirm_password_change') {
        hr_2fa_rate_limit('pw_change_confirm_' . $userId, 10, 600);
        $currentPassword = (string) ($input['current_password'] ?? '');
        $newPassword = (string) ($input['new_password'] ?? '');
        $code = trim((string) ($input['code'] ?? ''));

        if ($currentPassword === '' || $newPassword === '' || $code === '') {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'All fields and the 6-digit code are required.']);
            exit;
        }
        if (!password_verify($currentPassword, (string) ($user['password'] ?? ''))) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'Current password is incorrect.']);
            exit;
        }
        if (strlen($newPassword) < 8 || !preg_match('/[A-Za-z]/', $newPassword) || !preg_match('/\d/', $newPassword)) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => 'New password must be at least 8 characters and include a letter and a number.']);
            exit;
        }

        $verify = hr_2fa_verify_code($conn, $userId, 'change_password', $code);
        if (!$verify['ok']) {
            http_response_code(400);
            echo json_encode(['status' => 'error', 'message' => $verify['message']]);
            exit;
        }

        $hashed = password_hash($newPassword, PASSWORD_DEFAULT);
        $conn->prepare('UPDATE users SET password = ? WHERE id = ?')->execute([$hashed, $userId]);

        echo json_encode([
            'status' => 'success',
            'message' => 'Your password has been updated securely.',
        ]);
        exit;
    }

    http_response_code(400);
    echo json_encode(['status' => 'error', 'message' => 'Invalid action']);
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Security service temporarily unavailable.']);
}

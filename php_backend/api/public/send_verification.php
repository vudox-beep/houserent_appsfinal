<?php
ob_start();
if (is_file(__DIR__ . '/../includes/hr_cors.php')) {
    require_once __DIR__ . '/../includes/hr_cors.php';
}
if (function_exists('hr_apply_cors')) {
    hr_apply_cors();
}
header('Content-Type: application/json; charset=UTF-8');

try {
    require_once __DIR__ . '/../includes/site_bootstrap.php';
    require_once __DIR__ . '/../includes/registration_helpers.php';
    if (is_file(__DIR__ . '/../includes/RateLimiter.php')) {
        require_once __DIR__ . '/../includes/RateLimiter.php';
    }
    if (is_file(__DIR__ . '/../includes/client_ip.php')) {
        require_once __DIR__ . '/../includes/client_ip.php';
    }
    hr_api_bootstrap();
} catch (Throwable $e) {
    hr_json_error('Verification service is temporarily unavailable. Please try again later.', 500);
}

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit();
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    hr_json_error('Invalid request method', 405);
}

global $conn;

$data = json_decode(file_get_contents('php://input'), true);
if (!is_array($data)) {
    $data = $_POST;
}

$email = strtolower(trim((string) ($data['email'] ?? '')));
$name = trim((string) ($data['name'] ?? 'User'));

if ($email === '') {
    hr_json_error('Email is required');
}

if (!filter_var($email, FILTER_VALIDATE_EMAIL)) {
    hr_json_error('Invalid email format');
}

// Per-IP and per-email rate limiting to prevent email-bombing and enumeration.
if (class_exists('RateLimiter')) {
    try {
        $ip = function_exists('hr_client_ip') ? hr_client_ip() : ($_SERVER['REMOTE_ADDR'] ?? 'unknown');
        $ipLimiter = new RateLimiter(10, 600);
        if (!$ipLimiter->check('send_verif_ip_' . $ip)) {
            hr_json_error('Too many requests. Please wait a few minutes and try again.', 429);
        }

        $emailLimiter = new RateLimiter(3, 600);
        if (!$emailLimiter->check('send_verif_email_' . hash('sha256', $email))) {
            hr_json_error('Too many verification emails requested. Please check your inbox or wait a few minutes.', 429);
        }
    } catch (Throwable $e) {
        // Do not block legitimate verification if temp storage is unwritable.
    }
}

$genericSuccess = 'If an unverified account exists for this email, a verification link has been sent. Please check your inbox and spam folder.';

try {
    $stmt = $conn->prepare(
        'SELECT name, verification_token, token_expiry FROM users WHERE email = :email LIMIT 1'
    );
    $stmt->execute([':email' => $email]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    // Return the same generic response when not found or already verified so attackers cannot enumerate emails.
    if (!$user || empty($user['verification_token'])) {
        hr_json_success($genericSuccess);
    }

    $token = (string) $user['verification_token'];
    $name = $user['name'] ?: $name;

    $expired = !empty($user['token_expiry']) && strtotime($user['token_expiry']) < time();
    if ($expired || $token === '') {
        $token = bin2hex(random_bytes(32));
        $expiry = date('Y-m-d H:i:s', strtotime('+24 hours'));
        $update = $conn->prepare(
            'UPDATE users SET verification_token = ?, token_expiry = ? WHERE email = ?'
        );
        $update->execute([$token, $expiry, $email]);
    }

    if (hr_send_registration_verification_email($email, $name, $token)) {
        hr_json_success($genericSuccess);
    }

    hr_json_error('Failed to send verification email. Please try again later.', 500);
} catch (Throwable $e) {
    hr_json_error('Verification service is temporarily unavailable. Please try again later.', 500);
}

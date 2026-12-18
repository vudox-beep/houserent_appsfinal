<?php
require_once __DIR__ . '/../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json; charset=UTF-8');

require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../auth.php';

// Lock down legacy email relay endpoint to authenticated admins only.
// Public flows use /public/send_password_reset.php and /public/send_verification.php.
$authUser = verifyToken();
if (!is_array($authUser) || strtolower((string) ($authUser['role'] ?? '')) !== 'admin') {
    http_response_code(403);
    echo json_encode(['status' => 'error', 'message' => 'Forbidden']);
    exit;
}

http_response_code(410);
echo json_encode(['status' => 'error', 'message' => 'Deprecated endpoint. Use authenticated mailer flows.']);

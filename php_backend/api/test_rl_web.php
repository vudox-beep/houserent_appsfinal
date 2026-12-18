<?php
header('Content-Type: application/json; charset=UTF-8');
require_once __DIR__ . '/db.php';
require_once __DIR__ . '/auth.php';

$authUser = verifyToken();
if (!is_array($authUser) || strtolower((string) ($authUser['role'] ?? '')) !== 'admin') {
    http_response_code(403);
    echo json_encode(['status' => 'error', 'message' => 'Forbidden']);
    exit;
}

http_response_code(410);
echo json_encode(['status' => 'error', 'message' => 'Diagnostic endpoint disabled in production.']);

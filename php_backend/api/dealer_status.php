<?php
require_once __DIR__ . '/includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') === 'OPTIONS') {
    http_response_code(200);
    exit();
}

require_once __DIR__ . '/db.php';
require_once __DIR__ . '/auth.php';

// Always derive user identity from a verified JWT — never trust raw user_id from GET/POST.
$authUser = verifyToken();
if (!is_array($authUser) || empty($authUser['id'])) {
    http_response_code(401);
    echo json_encode([
        'status' => 'error',
        'message' => 'Unauthorized',
        'is_locked' => true,
    ]);
    exit;
}

$user_id = (int) $authUser['id'];

try {
    $db = new Database();
    $conn = $db->connect();

    $stmtUser = $conn->prepare('SELECT id, name, role FROM users WHERE id = ?');
    $stmtUser->execute([$user_id]);
    $user = $stmtUser->fetch(PDO::FETCH_ASSOC);

    if (!$user) {
        http_response_code(404);
        echo json_encode([
            'status' => 'error',
            'message' => 'User not found',
            'is_locked' => true,
        ]);
        exit;
    }

    if ($user['role'] !== 'dealer') {
        echo json_encode([
            'status' => 'success',
            'is_dealer' => false,
            'name' => $user['name'],
            'account_type' => 'non_dealer',
            'paid_type' => 'none',
            'subscription_status' => 'none',
            'subscription_expiry' => null,
            'is_locked' => false,
            'lock_message' => '',
        ]);
        exit;
    }

    $stmtDealer = $conn->prepare('SELECT subscription_status, subscription_expiry FROM dealers WHERE user_id = ?');
    $stmtDealer->execute([$user_id]);
    $dealer = $stmtDealer->fetch(PDO::FETCH_ASSOC);

    $subscription_status = 'inactive';
    $subscription_expiry = null;

    if ($dealer) {
        $subscription_status = strtolower(trim((string) ($dealer['subscription_status'] ?? 'inactive')));
        $subscription_expiry = $dealer['subscription_expiry'];

        if ($subscription_status !== 'active' && !empty($subscription_expiry)) {
            if ($subscription_expiry !== '0000-00-00 00:00:00' && strtotime($subscription_expiry) > time()) {
                $subscription_status = 'active';
                $stmtUpd = $conn->prepare("UPDATE dealers SET subscription_status = 'active' WHERE user_id = ?");
                $stmtUpd->execute([$user_id]);
            }
        } elseif ($subscription_status === 'active' && !empty($subscription_expiry)) {
            if ($subscription_expiry !== '0000-00-00 00:00:00' && strtotime($subscription_expiry) < time()) {
                $subscription_status = 'expired';
                $stmtUpd = $conn->prepare("UPDATE dealers SET subscription_status = 'expired' WHERE user_id = ?");
                $stmtUpd->execute([$user_id]);
            }
        }
    }

    $is_locked = ($subscription_status !== 'active');
    $paid_type = $subscription_status === 'active' ? 'paid' : 'unpaid';
    $account_type = $subscription_status === 'active'
        ? 'Dealer Pro'
        : ($subscription_status === 'expired' ? 'Expired Dealer' : 'Free Trial');
    $lock_message = '';

    if ($subscription_status === 'expired') {
        $lock_message = 'Your subscription has expired. Please renew to continue.';
    } elseif ($is_locked) {
        $lock_message = 'Your subscription is inactive. Please make payment to continue.';
    }

    $days_remaining = 0;
    if (!empty($subscription_expiry) && $subscription_expiry !== '0000-00-00 00:00:00') {
        $seconds = strtotime($subscription_expiry) - time();
        $days_remaining = $seconds > 0 ? (int) floor($seconds / 86400) : 0;
    }

    echo json_encode([
        'status' => 'success',
        'is_dealer' => true,
        'user_id' => $user_id,
        'name' => $user['name'],
        'account_type' => $account_type,
        'paid_type' => $paid_type,
        'subscription_status' => $subscription_status,
        'subscription_expiry' => $subscription_expiry,
        'days_remaining' => $days_remaining,
        'is_locked' => $is_locked,
        'lock_message' => $lock_message,
    ]);
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode([
        'status' => 'error',
        'message' => 'Service temporarily unavailable',
    ]);
}

<?php
require_once __DIR__ . '/includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

require_once 'db.php';
require_once 'auth.php';
require_once __DIR__ . '/includes/api_cache.php';

// Handle preflight OPTIONS request for CORS
if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit();
}

$data = json_decode(file_get_contents("php://input"), true);
if (!$data) $data = $_POST;
if (!$data) $data = $_GET;

$user = authorize(['dealer', 'admin']);
$user_id = (int)$user['id'];

$subCacheKey = 'u' . $user_id;
$cachedSub = hr_api_cache_get('dealer_sub', $subCacheKey);
if (is_array($cachedSub)) {
    hr_api_cache_send($cachedSub, true, true);
    exit;
}

// Check user role, identity verification, and name, and verification_doc
$stmtUser = $conn->prepare("SELECT name, role, identity_verified, verification_doc FROM users WHERE id = ?");
$stmtUser->execute([$user_id]);
$user = $stmtUser->fetch(PDO::FETCH_ASSOC);

if (!$user) {
    echo json_encode(['status' => 'error', 'message' => 'User not found', 'is_locked' => true]);
    exit;
}

if ($user['role'] !== 'dealer') {
    echo json_encode(['status' => 'success', 'message' => 'User is not a dealer', 'is_dealer' => false, 'is_locked' => false]);
    exit;
}

$stmt = $conn->prepare("SELECT subscription_status, subscription_expiry FROM dealers WHERE user_id = ?");
$stmt->execute([$user_id]);
$dealerData = $stmt->fetch(PDO::FETCH_ASSOC);

$sub_status = 'inactive';
$expiry = null;

if ($dealerData) {
    $sub_status = strtolower(trim((string)($dealerData['subscription_status'] ?? 'inactive'))); 
    $expiry = $dealerData['subscription_expiry'];
    
    // Check if expired using the robust !empty check provided by the user
    // AND auto-heal logic if status is empty but expiry is valid
    // We must ensure the expiry check is robust
    if ($sub_status !== 'active' && !empty($expiry)) {
        // If expiry is essentially '0000-00-00', ignore it
        if ($expiry !== '0000-00-00 00:00:00' && strtotime($expiry) > time()) {
            $sub_status = 'active';
            $upd = $conn->prepare("UPDATE dealers SET subscription_status = 'active' WHERE user_id = ?");
            $upd->execute([$user_id]);
        }
    } else if ($sub_status === 'active' && !empty($expiry)) {
        if ($expiry !== '0000-00-00 00:00:00' && strtotime($expiry) < time()) {
            $sub_status = 'expired';
            $upd = $conn->prepare("UPDATE dealers SET subscription_status = 'expired' WHERE user_id = ?");
            $upd->execute([$user_id]);
        }
    }
}

// Check identity verification state
$identity_status = 'unverified';
$identity_message = 'Please upload your ID to verify your account.';

if ($user['identity_verified'] == 1) {
    $identity_status = 'verified';
    $identity_message = 'Your identity is verified.';
} elseif ($user['identity_verified'] == 2) {
    $identity_status = 'rejected';
    $identity_message = 'Your identity verification was rejected. Please re-upload your document.';
} elseif ($user['identity_verified'] == 0 && !empty($user['verification_doc'])) {
    // If they have uploaded a doc but it's 0, it means it's pending admin review
    $identity_status = 'pending';
    $identity_message = 'Your identity document is pending admin approval.';
}

// Lock the app if they haven't paid OR if they are rejected/unverified
$is_payment_locked = ($sub_status !== 'active');
$is_identity_locked = ($identity_status === 'unverified' || $identity_status === 'rejected');

// General lock (true if either payment is bad OR identity is not verified/pending)
$is_locked = ($is_payment_locked || $is_identity_locked);

$lock_message = '';
if ($is_payment_locked) {
    $lock_message = 'Your subscription has expired or is inactive. Please make a payment to continue using the app.';
} elseif ($is_identity_locked) {
    $lock_message = $identity_message;
}

// Ensure recent_payments is available when returning the data, as the dashboard needs it!
$recent_payments = [];
try {
    $stmtPayments = $conn->prepare("
        SELECT id, reference, amount, currency, status, payment_method, message as description, created_at, updated_at
        FROM transactions
        WHERE user_id = ?
        ORDER BY created_at DESC
        LIMIT 5
    ");
    $stmtPayments->execute([$user_id]);
    $recent_payments = $stmtPayments->fetchAll(PDO::FETCH_ASSOC);
    if (!$recent_payments) {
        $recent_payments = [];
    }
} catch (PDOException $e) {
    $recent_payments = [];
}

// Fetch total active tenants and views in one round-trip
$active_tenants = 0;
$total_views = 0;
try {
    $stmtStats = $conn->prepare("
        SELECT
          (SELECT COUNT(*) FROM rentals WHERE dealer_id = ? AND status = 'active') AS active_tenants,
          (SELECT COALESCE(SUM(views), 0) FROM properties WHERE dealer_id = ?) AS total_views
    ");
    $stmtStats->execute([$user_id, $user_id]);
    $statsRow = $stmtStats->fetch(PDO::FETCH_ASSOC) ?: [];
    $active_tenants = $statsRow['active_tenants'] ?? 0;
    $total_views = $statsRow['total_views'] ?? 0;
} catch (PDOException $e) {}

$plan_name = ($sub_status === 'active') ? 'Dealer Pro' : 'Free Trial';

$payload = json_encode([
    'status' => 'success',
    'is_dealer' => true,
    'name' => $user['name'],
    'plan_name' => $plan_name,
    'subscription_status' => $sub_status,
    'subscription_expiry' => $expiry,
    'identity_status' => $identity_status,
    'identity_message' => $identity_message,
    'is_payment_locked' => $is_payment_locked,
    'is_identity_locked' => $is_identity_locked,
    'is_locked' => $is_locked,
    'lock_message' => $lock_message,
    'recent_payments' => $recent_payments,
    'active_tenants' => $active_tenants,
    'total_views' => $total_views
]);
$wrap = hr_api_cache_put('dealer_sub', $subCacheKey, $payload, 20);
hr_api_cache_send($wrap, false, true);
exit;
?>

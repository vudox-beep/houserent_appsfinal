<?php 
 header('Content-Type: application/json; charset=UTF-8'); 
 header('Access-Control-Allow-Methods: POST, OPTIONS'); 
 header('Access-Control-Allow-Headers: Content-Type, Authorization, X-App-Timestamp, X-App-Signature'); 
 header('Cache-Control: no-store, no-cache, must-revalidate, private');
 header('X-Content-Type-Options: nosniff');
 if (is_file(__DIR__ . '/../php_backend/api/includes/hr_cors.php')) {
     require_once __DIR__ . '/../php_backend/api/includes/hr_cors.php';
     if (function_exists('hr_apply_cors')) {
         hr_apply_cors('POST, OPTIONS');
     }
 } 
 
 // Adjusted paths to reach php_backend/config
 require_once '../php_backend/config/config.php'; 
 require_once '../php_backend/config/db.php'; 

// --- Rate Limiting Start ---
$limiterPath = __DIR__ . '/../php_backend/api/includes/RateLimiter.php';
if (file_exists($limiterPath)) {
    require_once $limiterPath;
    $limiter = new RateLimiter(30, 60); // 30 requests per 60 seconds
    $ip = $_SERVER['REMOTE_ADDR'] ?? 'unknown';
    if (!$limiter->check($ip . '_referral')) {
        http_response_code(429);
        echo json_encode([
            'status' => 'error', 
            'message' => 'Too many requests. Please try again later.'
        ]);
        exit();
    }
}
// --- Rate Limiting End ---

 if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') { 
     http_response_code(200); 
     exit(); 
 }

 // SECURITY: POST-only + App HMAC-SHA256 signature + Verified Bearer JWT (blocks browsers/curl/scrapers)
 if (strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? 'GET')) !== 'POST') {
     http_response_code(403);
     echo json_encode(['status' => 'error', 'message' => 'Forbidden']);
     exit;
 }

 $tsRaw = trim((string) ($_SERVER['HTTP_X_APP_TIMESTAMP'] ?? ''));
 $sigRaw = strtolower(trim((string) ($_SERVER['HTTP_X_APP_SIGNATURE'] ?? '')));
 if (($tsRaw === '' || $sigRaw === '') && function_exists('getallheaders')) {
     foreach (getallheaders() as $hName => $hVal) {
         if (strcasecmp((string) $hName, 'X-App-Timestamp') === 0 && $tsRaw === '') {
             $tsRaw = trim((string) $hVal);
         } elseif (strcasecmp((string) $hName, 'X-App-Signature') === 0 && $sigRaw === '') {
             $sigRaw = strtolower(trim((string) $hVal));
         }
     }
 }
 $appSecret = defined('APP_REQUEST_SECRET') && trim((string) APP_REQUEST_SECRET) !== ''
     ? (string) APP_REQUEST_SECRET
     : 'HR_Afr1ca_AppSig_2026_v1_9xK4mP8qW2';
 $sigOk = false;
 if ($tsRaw !== '' && $sigRaw !== '' && ctype_digit($tsRaw) && abs(time() - (int) $tsRaw) <= 600) {
     $expectedSig = hash_hmac('sha256', $tsRaw . ':POST:/api/referral.php', $appSecret);
     $sigOk = hash_equals($expectedSig, $sigRaw);
 }
 if (!$sigOk) {
     http_response_code(403);
     echo json_encode(['status' => 'error', 'message' => 'Forbidden']);
     exit;
 } 
 
 $data = json_decode(file_get_contents('php://input'), true); 
 if (empty($data)) $data = $_POST; 
 if (empty($data)) $data = $_GET; 
 
 $action = strtolower(trim((string)($data['action'] ?? 'dashboard'))); 

 // SECURITY: Always verify Bearer JWT cryptographically — never trust client-supplied user_id or unsigned base64 JWTs!
 require_once __DIR__ . '/../php_backend/api/auth.php';
 $authUser = verifyToken();
 if (!$authUser || empty($authUser['id'])) {
     http_response_code(401);
     echo json_encode([
         'status' => 'error',
         'message' => 'Unauthorized'
     ]);
     exit;
 }
 $user_id = (int) $authUser['id']; 
 
 try { 
     $db = new Database(); 
     $conn = $db->connect(); 
 
     // Fetch User Info
     $stmtUser = $conn->prepare("SELECT id, name, email, role, referral_code FROM users WHERE id = ? LIMIT 1"); 
     $stmtUser->execute([(int)$user_id]); 
     $user = $stmtUser->fetch(PDO::FETCH_ASSOC); 
 
     if (!$user) { 
         echo json_encode([ 
             'status' => 'error', 
             'message' => 'User not found' 
         ]); 
         exit; 
     } 
 
     if (strtolower((string)$user['role']) !== 'dealer') { 
         echo json_encode([ 
             'status' => 'error', 
             'message' => 'Only dealer accounts can access referrals' 
         ]); 
         exit; 
     } 
 
     // Fetch Stats
     $stmtStats = $conn->prepare("
         SELECT 
             (SELECT COUNT(*) FROM users WHERE referred_by_user_id = ?) as total_referrals,
             (SELECT COUNT(*) FROM users WHERE referred_by_user_id = ? AND referral_registered_at IS NOT NULL) as successful_referrals,
             (SELECT COUNT(*) FROM users WHERE referred_by_user_id = ? AND referral_registered_at IS NULL) as pending_referrals,
             (SELECT IFNULL(SUM(amount), 0) FROM referral_rewards WHERE referrer_user_id = ?) as total_earnings,
             (SELECT COUNT(*) FROM referral_rewards WHERE referrer_user_id = ? AND reward_type = 'milestone_bonus') as milestone_awarded
     ");
     $stmtStats->execute([(int)$user_id, (int)$user_id, (int)$user_id, (int)$user_id, (int)$user_id]);
     $stats = $stmtStats->fetch(PDO::FETCH_ASSOC);
 
     // Fetch Referrals List
     $stmtRefs = $conn->prepare("
         SELECT id, name, email, created_at, referral_registered_at 
         FROM users 
         WHERE referred_by_user_id = ? 
         ORDER BY created_at DESC LIMIT 50
     ");
     $stmtRefs->execute([(int)$user_id]);
     $referrals = $stmtRefs->fetchAll(PDO::FETCH_ASSOC);
 
     // Fetch Rewards History
     $stmtRewards = $conn->prepare("
         SELECT r.*, u.name as referred_name, u.email as referred_email 
         FROM referral_rewards r
         LEFT JOIN users u ON r.referred_user_id = u.id
         WHERE r.referrer_user_id = ?
         ORDER BY r.created_at DESC LIMIT 50
     ");
     $stmtRewards->execute([(int)$user_id]);
     $rewards = $stmtRewards->fetchAll(PDO::FETCH_ASSOC);
 
     $referralLink = rtrim(SITE_URL, '/') . '/register.php?ref=' . urlencode((string)($user['referral_code'] ?? '')); 
     $shareMessage = "Grow your real estate business with HouseRent Africa! 🏠 Register as a dealer today to unlock unlimited listings, featured properties, and advanced analytics. Join the leading property platform in Zambia. Sign up here: " . $referralLink; 
 
     $mappedReferrals = array_map(function ($row) { 
         $isVerified = !empty($row['referral_registered_at']); 
         return [ 
             'id' => (int)$row['id'], 
             'name' => $row['name'], 
             'email' => $row['email'], 
             'joined_at' => $row['created_at'], 
             'verified_at' => $row['referral_registered_at'], 
             'status' => $isVerified ? 'verified' : 'pending' 
         ]; 
     }, $referrals); 
 
     $mappedRewards = array_map(function ($row) { 
         return [ 
             'id' => (int)$row['id'], 
             'reward_type' => $row['reward_type'], 
             'amount' => (float)$row['amount'], 
             'notes' => $row['notes'], 
             'referred_name' => $row['referred_name'] ?? null, 
             'referred_email' => $row['referred_email'] ?? null, 
             'created_at' => $row['created_at'] 
         ]; 
     }, $rewards); 
 
     echo json_encode([ 
         'status' => 'success', 
         'message' => 'Referral dashboard data fetched successfully', 
         'data' => [ 
             'dealer' => [ 
                 'id' => (int)$user['id'], 
                 'name' => $user['name'], 
                 'email' => $user['email'] 
             ], 
             'settings' => [ 
                 'currency' => defined('CURRENCY') ? CURRENCY : 'K', 
                 'subscription_commission_percent' => defined('REFERRAL_SUBSCRIPTION_COMMISSION_PERCENT') ? (float)REFERRAL_SUBSCRIPTION_COMMISSION_PERCENT : 10.0, 
                 'withdrawal_instructions' => 'To withdraw your referral earnings, please contact the administrator directly for processing.' 
             ], 
             'summary' => [ 
                 'referral_code' => $user['referral_code'] ?? '', 
                 'referral_link' => $referralLink, 
                 'share_message' => $shareMessage, 
                 'successful_referrals' => (int)$stats['successful_referrals'], 
                 'pending_referrals' => (int)$stats['pending_referrals'], 
                 'total_earnings' => (float)$stats['total_earnings'], 
                 'milestone_awarded' => (int)$stats['milestone_awarded'] >= 1 
             ], 
             'referrals' => $mappedReferrals, 
             'rewards' => $mappedRewards 
         ] 
     ]); 
 } catch (Exception $e) { 
     echo json_encode([ 
         'status' => 'error', 
         'message' => 'System error: ' . $e->getMessage() 
     ]); 
 } 
 ?>

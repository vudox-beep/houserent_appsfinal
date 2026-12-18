<?php
require_once __DIR__ . '/../../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json'); 
 header('Access-Control-Allow-Methods: POST, OPTIONS'); 
 header('Access-Control-Allow-Headers: Content-Type, Authorization'); 
 
 require_once '../../db.php'; 
require_once '../../auth.php';
require_once '../../includes/LencoAPI.php';
require_once __DIR__ . '/../../includes/hr_payment_security.php';
foreach ([__DIR__ . '/../../../../house/config/config.php', __DIR__ . '/../../../config/config.php'] as $cfgP) {
    if (is_file($cfgP) && !defined('LIPILA_API_KEY')) { require_once $cfgP; break; }
}
foreach ([__DIR__ . '/../../../../house/includes/BusinessPaymentGateway.php', __DIR__ . '/../../../includes/BusinessPaymentGateway.php'] as $gwP) {
    if (is_file($gwP)) { require_once $gwP; break; }
} 

// --- Rate Limiting Start ---
$limiterPath = __DIR__ . '/../../includes/RateLimiter.php';
if (file_exists($limiterPath)) {
    require_once $limiterPath;
    $limiter = new RateLimiter(10, 60); // 10 payment requests per 60 seconds
    
    // Get Real IP to support Cloudflare/Proxies
    $ip = $_SERVER['REMOTE_ADDR'] ?? 'unknown';
    if (!empty($_SERVER['HTTP_CF_CONNECTING_IP'])) {
        $ip = $_SERVER['HTTP_CF_CONNECTING_IP'];
    } elseif (!empty($_SERVER['HTTP_X_FORWARDED_FOR'])) {
        $ips = explode(',', $_SERVER['HTTP_X_FORWARDED_FOR']);
        $ip = trim($ips[0]);
    }

    if (!$limiter->check($ip . '_dealer_payment')) {
        http_response_code(429);
        echo json_encode([
            'status' => 'error', 
            'message' => 'Too many requests. Please try again later.'
        ]);
        exit();
    }
}
// --- Rate Limiting End ---

// Handle preflight OPTIONS request for CORS
 if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
     http_response_code(200);
     exit();
 }
 
 if ($_SERVER['REQUEST_METHOD'] !== 'POST') { 
     echo json_encode(['status' => 'error', 'message' => 'Invalid request method. Must be POST']); 
     exit; 
 } 
 
 $data = json_decode(file_get_contents("php://input"), true); 
 if (!$data) $data = $_POST; 
 
 $claimed_user_id = $data['user_id'] ?? ''; 
 $action = $data['action'] ?? 'initiate'; // 'initiate' or 'verify' 
 // Initiate/history require a logged-in token. Verify binds via payment reference owner.
 $user_id = ($action === 'verify')
     ? (int) $claimed_user_id
     : hr_sec_require_user_id($claimed_user_id, true);
 
 $lenco = class_exists('BusinessPaymentGateway') ? new BusinessPaymentGateway() : new LencoAPI(); 
 
 if ($action === 'initiate') { 
     // --- INITIATE PAYMENT (Mobile Money Example) --- 
     $phone = $data['phone'] ?? ''; 
     $operator = $data['operator'] ?? 'mtn'; // mtn, airtel, zamtel 
     $country = $data['country'] ?? 'zm'; 
     
     // First get the user to pull their info (email, name) for Lenco 
     $stmtUser = $conn->prepare("SELECT name, email, phone FROM users WHERE id = ?"); 
     $stmtUser->execute([$user_id]); 
     $user = $stmtUser->fetch(PDO::FETCH_ASSOC); 
 
     if (!$user) { 
         echo json_encode(['status' => 'error', 'message' => 'User not found']); 
         exit; 
     } 
 
     if (empty($phone)) { 
         // Fallback to user profile phone if not provided in request 
         $phone = $user['phone'] ?? ''; 
         if (empty($phone)) { 
             echo json_encode(['status' => 'error', 'message' => 'Phone number is required for mobile money']); 
             exit; 
         } 
     } 
     
     $amount = 300; // SUBSCRIPTION_FEE — landlords K300 after free trial
     $currency = 'ZMW'; // CURRENCY 
     
     // Use the getPaid method equivalent from backend by initiating a transaction 
     // LencoAPI.php has initiateMobileMoney which creates a backend collection request. 
     $response = ($lenco instanceof BusinessPaymentGateway)
         ? $lenco->initiateMobileMoney($amount, $currency, $phone, $operator, $country, 'LPL-SUB', 'HouseRent Dealer Subscription', (string) ($user['email'] ?? ''))
         : $lenco->initiateMobileMoney($amount, $currency, $phone, $operator, $country); 
     
     if (isset($response['status']) && $response['status'] === true) { 
         // The reference is nested differently sometimes depending on Lenco API version. 
         // Usually it's in data -> reference or data -> id 
         $reference = $response['data']['reference'] ?? $response['data']['id'] ?? ('SUB-' . uniqid() . '-' . time()); 
         
         // Save pending transaction to DB 
         try { 
             $stmt = $conn->prepare("INSERT INTO transactions (user_id, reference, amount, currency, status, payment_method) VALUES (?, ?, ?, ?, 'pending', 'mobile-money')"); 
             $stmt->execute([$user_id, $reference, $amount, $currency]); 
         } catch (PDOException $e) {} 
         
         echo json_encode([ 
             'status' => 'success', 
             'message' => 'Payment initiated. Please check your phone for the prompt.', 
             'reference' => $reference, 
             'lenco_response' => $response['data'] 
         ]); 
     } else { 
         echo json_encode([ 
             'status' => 'error', 
             'message' => $response['message'] ?? 'Failed to initiate payment' 
         ]); 
     } 
 
 } elseif ($action === 'verify') { 
     // --- VERIFY PAYMENT (reference owner is source of truth) --- 
     $reference = trim((string) ($data['reference'] ?? '')); 
     $user_id = hr_sec_bind_payment_user($conn, $reference, $claimed_user_id);
     
     $result = $lenco->verifyTransaction($reference); 
     
     if (isset($result['status']) && $result['status'] === true) { 
         $resData = $result['data']; 
         $status = strtolower((string) ($resData['status'] ?? '')); 
         $message = "Payment status: " . ucfirst($status); 
         
         // Update DB only for this reference (owner already bound)
         try { 
             $stmt = $conn->prepare("UPDATE transactions SET status = ?, message = ?, updated_at = NOW() WHERE reference = ? AND user_id = ?"); 
             $stmt->execute([$status, $message, $reference, $user_id]); 
         } catch (PDOException $e) {} 
         
         if ($status === 'successful' || $status === 'success' || $status === 'completed' || $status === 'paid') { 
             $expiry = date('Y-m-d H:i:s', strtotime('+30 days')); 
             try {
                 $upd = $conn->prepare("UPDATE dealers SET subscription_status = 'active', subscription_expiry = ? WHERE user_id = ?");
                 $upd->execute([$expiry, $user_id]);
             } catch(Exception $e){}
             
             try { 
                 $updProp = $conn->prepare("UPDATE properties SET is_featured = 1 WHERE dealer_id = ?");
                 $updProp->execute([$user_id]);
             } catch (Exception $e) {} 
             
             echo json_encode([ 
                 'status' => 'success', 
                 'message' => 'Payment successful and subscription activated.', 
                 'payment_status' => 'successful' 
             ]); 
         } else { 
             echo json_encode([ 
                 'status' => 'pending', 
                 'message' => 'Payment is still ' . $status, 
                 'payment_status' => $status 
             ]); 
         } 
     } else { 
         echo json_encode(['status' => 'error', 'message' => 'Unable to verify transaction']); 
     } 
 } elseif ($action === 'history') { 
     // --- FETCH DEALER PAYMENT HISTORY --- 
     try { 
         $stmt = $conn->prepare("SELECT id, reference, amount, currency, status, payment_method, message, created_at, updated_at 
                                FROM transactions 
                                WHERE user_id = ? 
                                ORDER BY created_at DESC"); 
         $stmt->execute([$user_id]); 
         $transactions = $stmt->fetchAll(PDO::FETCH_ASSOC); 
         
         // Ensure we always return an array, even if empty
         if (!$transactions) {
             $transactions = [];
         }
         
         echo json_encode([ 
             'status' => 'success', 
             'transactions' => $transactions 
         ]); 
     } catch (PDOException $e) { 
         echo json_encode(['status' => 'error', 'message' => 'Failed to fetch history: ' . $e->getMessage()]); 
     } 
 } else { 
     echo json_encode(['status' => 'error', 'message' => 'Invalid action']); 
 } 
?>
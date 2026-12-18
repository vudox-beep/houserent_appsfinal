<?php
require_once __DIR__ . '/../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json'); 
header('Access-Control-Allow-Methods: GET, POST, OPTIONS'); 
header('Access-Control-Allow-Headers: Content-Type, Authorization'); 
header('X-Content-Type-Options: nosniff'); 
 
// FIXED PATHS: These are relative to php_backend/api/dealer/check_status.php
// api/db.php creates $conn (PDO). Do not call new Database() — that class is not in this file.
require_once '../db.php';
require_once '../auth.php';
$apiCache = __DIR__ . '/../includes/api_cache.php';
if (is_file($apiCache)) {
    require_once $apiCache;
}

if (!isset($conn) || !($conn instanceof PDO)) {
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Database connection failed']);
    exit;
}

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit();
} 
 
$contentType = strtolower((string) ($_SERVER['CONTENT_TYPE'] ?? $_SERVER['HTTP_CONTENT_TYPE'] ?? ''));
$isMultipart = (strpos($contentType, 'multipart/form-data') !== false);
$data = array();
if (!$isMultipart) {
    $raw = file_get_contents('php://input');
    $decoded = json_decode($raw, true);
    if (is_array($decoded)) {
        $data = $decoded;
    }
}
if (empty($data)) {
    $data = $_POST;
}
if (empty($data)) {
    $data = $_GET;
} 
 
$action = $data['action'] ?? $_POST['action'] ?? $_GET['action'] ?? ''; 
$user_id = $data['user_id'] ?? $_POST['user_id'] ?? $_GET['user_id'] ?? ''; 

$tokenUser = null;
try {
    if (function_exists('verifyToken')) {
        $tokenUser = verifyToken();
    }
} catch (Throwable $e) {
    $tokenUser = null;
}
if (!is_array($tokenUser) || empty($tokenUser['id'])) {
    http_response_code(401);
    echo json_encode(['status' => 'error', 'message' => 'Unauthorized', 'is_locked' => true]);
    exit;
}
$user_id = (int) $tokenUser['id'];
$postedId = $data['user_id'] ?? $_POST['user_id'] ?? $_GET['user_id'] ?? '';
if ($postedId !== '' && (string) $postedId !== (string) $user_id) {
    http_response_code(403);
    echo json_encode(['status' => 'error', 'message' => 'Not authorized']);
    exit;
}

if ($action !== 'upload_verification' && empty($user_id)) { 
    echo json_encode(['status' => 'error', 'message' => 'User ID required', 'is_locked' => true]); 
    exit; 
} 
 
try { 
    // ==========================================  
    // ACTION: CHECK IF USER IS VERIFIED (EMAIL)  
    // ==========================================  
    if ($action === 'check_email_verification') {  
        $stmt = $conn->prepare("SELECT verification_token FROM users WHERE id = ?");  
        $stmt->execute([$user_id]);  
        $user = $stmt->fetch(PDO::FETCH_ASSOC);  
 
        if ($user) {  
            // In your DB, NULL verification_token means verified
            $is_verified = empty($user['verification_token']);
            echo json_encode([  
                'status' => 'success',  
                'is_verified' => $is_verified
            ]);  
        } else {  
            echo json_encode(['status' => 'error', 'message' => 'User not found']);  
        }  
        exit; 
    }  
 
    // ==========================================  
    // ACTION: CHECK IF DEALER IS IDENTITY VERIFIED  
    // ==========================================  
    elseif ($action === 'check_dealer_verification') {  
        $stmt = $conn->prepare("SELECT identity_verified FROM users WHERE id = ? AND role = 'dealer'");  
        $stmt->execute([$user_id]);  
        $dealer = $stmt->fetch(PDO::FETCH_ASSOC);  
 
        if ($dealer) {  
            echo json_encode([  
                'status' => 'success',  
                'identity_verified' => (bool)$dealer['identity_verified']  
            ]);  
        } else {  
            echo json_encode(['status' => 'error', 'message' => 'Dealer not found or user is not a dealer']);  
        }  
        exit; 
    }  
  
    // ==========================================  
    // ACTION: UPLOAD DEALER VERIFICATION DOCUMENTS  
    // ==========================================  
    elseif ($action === 'upload_verification') {  
        // Token already required — never trust a different posted user_id.
        if (empty($user_id)) {  
            echo json_encode(['status' => 'error', 'message' => 'User ID is required']);  
            exit;  
        }

        if (!isset($_FILES['document']) || $_FILES['document']['error'] !== UPLOAD_ERR_OK) { 
            $err = $_FILES['document']['error'] ?? 'NO_FILE';
            echo json_encode(['status' => 'error', 'message' => "Please upload a valid document. Error code: $err"]); 
            exit; 
        } 

        $documentRoot = rtrim((string) ($_SERVER['DOCUMENT_ROOT'] ?? ''), '/\\');
        $uploadCandidates = array(
            $documentRoot . '/assets/images/dealer_docs/',
            __DIR__ . '/../../../assets/images/dealer_docs/',
            __DIR__ . '/../../../../assets/images/dealer_docs/',
            __DIR__ . '/../../../house/assets/images/dealer_docs/',
        );
        $uploadDir = '';
        foreach ($uploadCandidates as $candidate) {
            $dir = rtrim(str_replace('\\', '/', $candidate), '/') . '/';
            if (is_dir($dir) || @mkdir($dir, 0755, true)) {
                if (is_dir($dir) && is_writable($dir)) {
                    $uploadDir = $dir;
                    break;
                }
            }
        }
        if ($uploadDir === '') {
            echo json_encode(['status' => 'error', 'message' => 'Failed to create upload directory.']);
            exit;
        } 

        $fileExtension = strtolower(pathinfo($_FILES['document']['name'], PATHINFO_EXTENSION)); 
        $allowedExtensions = ['jpg', 'jpeg', 'png', 'pdf']; 

        if (!in_array($fileExtension, $allowedExtensions, true)) { 
            echo json_encode(['status' => 'error', 'message' => 'Invalid file format. Only JPG, PNG, and PDF are allowed.']); 
            exit; 
        } 

        $fileName = 'verify_' . $user_id . '_' . time() . '.' . $fileExtension;   
        $absoluteTargetPath = $uploadDir . $fileName; 

        if (move_uploaded_file($_FILES['document']['tmp_name'], $absoluteTargetPath)) {   
            chmod($absoluteTargetPath, 0644); // Ensure file is readable by the web server
            // PATH FOR DATABASE: Starts from assets/ so the website can see it
            $dbPath = 'assets/images/dealer_docs/' . $fileName;   
               
            // Update BOTH columns just in case, and set status to pending (0)
            $stmt = $conn->prepare("UPDATE users SET verification_doc = ?, identity_verified = 0 WHERE id = ?");
               
            if ($stmt->execute([$dbPath, $user_id]) && $stmt->rowCount() >= 0) {
                if (function_exists('hr_api_cache_clear')) {
                    hr_api_cache_clear('dealer_status');
                }
                echo json_encode([   
                    'status' => 'success',   
                    'message' => 'Verification document uploaded successfully. Please wait for admin approval.',   
                    'document_url' => 'https://houseforrent.site/' . $dbPath   
                ]);   
            } else {   
                echo json_encode(['status' => 'error', 'message' => 'Failed to update database record']);   
            }   
        } else {   
            echo json_encode(['status' => 'error', 'message' => "Failed to save file. Ensure folder permissions are correct."]);   
        }   
        exit;  
    } 
  
    // Default: Return full dashboard status 
    $statusCacheKey = 'u' . (int) $user_id;
    $cachedStatus = function_exists('hr_api_cache_get') ? hr_api_cache_get('dealer_status', $statusCacheKey) : null;
    if (is_array($cachedStatus)) {
        hr_api_cache_send($cachedStatus, true, true);
        exit;
    }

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
          
        // Fix: If status is inactive/empty but expiry is in the future, mark as active
        if ($sub_status !== 'active' && !empty($expiry)) {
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
  
    // Advanced identity status
    $identity_status = 'unverified';
    $identity_message = 'Please upload your ID to verify your account.';

    if ($user['identity_verified'] == 1) {
        $identity_status = 'verified';
        $identity_message = 'Your identity is verified.';
    } elseif ($user['identity_verified'] == 2) {
        $identity_status = 'rejected';
        $identity_message = 'Your identity verification was rejected. Please re-upload your document.';
    } elseif ($user['identity_verified'] == 0 && !empty($user['verification_doc'])) {
        $identity_status = 'pending';
        $identity_message = 'Your identity document is pending admin approval.';
    }

    $is_payment_locked = ($sub_status !== 'active');
    $is_identity_locked = ($identity_status === 'unverified' || $identity_status === 'rejected');
    
    // In check_status.php we don't necessarily lock the whole app like we do in check_subscription
    // But we need to supply these so Flutter knows the exact state
    $is_locked = $is_payment_locked;
    $lock_message = ''; 
    if ($sub_status === 'expired') { 
        $lock_message = 'Your subscription has expired. Please make a payment to continue using the app.'; 
    } elseif ($is_locked) { 
        $lock_message = 'Your subscription is inactive. Please make a payment to continue using the app.'; 
    }
    
    $plan_name = ($sub_status === 'active') ? 'Dealer Pro' : 'Free Trial';
  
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

    $payload = json_encode([ 
        'status' => 'success', 
        'is_dealer' => true, 
        'name' => $user['name'], 
        'plan_name' => $plan_name,
        'subscription_status' => $sub_status, 
        'subscription_expiry' => $expiry, 
        'subscription_fee' => 300,
        'identity_verified' => $user['identity_verified'], 
        'verification_document' => $user['verification_doc'], 
        'identity_status' => $identity_status, 
        'identity_message' => $identity_message,
        'is_payment_locked' => $is_payment_locked,
        'is_identity_locked' => $is_identity_locked,
        'active_tenants' => $active_tenants,
        'total_views' => $total_views,
        'recent_payments' => $recent_payments,
        'is_locked' => $is_locked, 
        'lock_message' => $lock_message 
    ]);
    if (function_exists('hr_api_cache_put') && function_exists('hr_api_cache_send')) {
        $wrap = hr_api_cache_put('dealer_status', $statusCacheKey, $payload, 20);
        hr_api_cache_send($wrap, false, true);
        exit;
    }
    echo $payload;
    exit; 
  
} catch (PDOException $e) {  
    echo json_encode(['status' => 'error', 'message' => 'Database error: ' . $e->getMessage()]);  
} 
?>

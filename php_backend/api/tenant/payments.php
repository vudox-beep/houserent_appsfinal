<?php
require_once __DIR__ . '/../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: POST');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('Cache-Control: no-store, no-cache, must-revalidate, private');
header('X-Content-Type-Options: nosniff');

require_once '../db.php';
require_once '../auth.php';

// Optionally load signed proof URL helper so returned URLs are time-limited & authenticated.
foreach ([
    __DIR__ . '/../../../house/includes/hr_verify_doc.php',
    __DIR__ . '/../../../includes/hr_verify_doc.php',
] as $__docHelper) {
    if (is_file($__docHelper)) {
        require_once $__docHelper;
        break;
    }
}

function hr_tenant_proof_url(?string $dbPath): ?string
{
    if ($dbPath === null || trim($dbPath) === '') {
        return null;
    }
    $clean = ltrim(str_replace('\\', '/', trim($dbPath)), '/');
    $file = basename($clean);
    if (function_exists('hr_verify_doc_url')) {
        $signed = hr_verify_doc_url($clean);
        if ($signed !== '') {
            return strpos($signed, 'http') === 0 ? $signed : ('https://houseforrent.site/' . ltrim($signed, '/'));
        }
    }
    return 'https://houseforrent.site/serve_verify_doc.php?dir=proofs&f=' . rawurlencode($file);
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    http_response_code(405);
    echo json_encode(['status' => 'error', 'message' => 'Invalid request method. Must be POST']);
    exit;
}

$user = verifyToken();
if (!$user || !isset($user['id'])) {
    http_response_code(401);
    echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
    exit;
}
$tenant_id = (int) $user['id'];

$action = $_POST['action'] ?? 'upload_proof';

if ($action === 'get_history') {
    try {
        // Fetch tenant's active rental details
        $sql_rental = "SELECT r.*, p.title as property_title, p.location, d.company_name as dealer_company,
                       u.phone as dealer_phone, d.bank_name, d.bank_account
                       FROM rentals r
                       JOIN properties p ON r.property_id = p.id
                       JOIN dealers d ON r.dealer_id = d.user_id
                       JOIN users u ON d.user_id = u.id
                       WHERE r.tenant_id = :tid AND r.status = 'active'
                       ORDER BY r.created_at DESC LIMIT 1";
        $stmt_rental = $conn->prepare($sql_rental);
        $stmt_rental->execute([':tid' => $tenant_id]);
        $rental_info = $stmt_rental->fetch(PDO::FETCH_ASSOC);

        // Fetch payment history for this tenant
        $sql_history = "SELECT rp.*, p.title as property_title
                        FROM rent_payments rp
                        JOIN rentals r ON rp.rental_id = r.id
                        JOIN properties p ON r.property_id = p.id
                        WHERE rp.tenant_id = :tid
                        ORDER BY rp.created_at DESC";
        $stmt_history = $conn->prepare($sql_history);
        $stmt_history->execute([':tid' => $tenant_id]);
        $history_payments = $stmt_history->fetchAll(PDO::FETCH_ASSOC);

        foreach ($history_payments as &$payment) {
            if (!empty($payment['proof_file'])) {
                $payment['proof_file'] = hr_tenant_proof_url((string) $payment['proof_file']);
            }
        }
        unset($payment);

        echo json_encode([
            'status' => 'success',
            'rental_info' => $rental_info,
            'payment_history' => $history_payments,
        ]);
    } catch (PDOException $e) {
        error_log('Tenant payments get_history error: ' . $e->getMessage());
        http_response_code(500);
        echo json_encode(['status' => 'error', 'message' => 'Could not load payment history.']);
    }
    exit;
}

// Default action: upload_proof
$rental_id = (int) ($_POST['rental_id'] ?? 0);
$month_year = trim((string) ($_POST['month_year'] ?? '')); // e.g. "April 2024"
$amount = (float) ($_POST['amount'] ?? 0);
$payment_method = trim((string) ($_POST['payment_method'] ?? 'bank_transfer'));

if ($rental_id <= 0 || $month_year === '' || $amount <= 0) {
    http_response_code(422);
    echo json_encode(['status' => 'error', 'message' => 'Valid Rental ID, Month/Year, and Amount are required']);
    exit;
}

// SECURITY: Verify that the authenticated tenant actually owns this rental before accepting payment or proof!
try {
    $ownStmt = $conn->prepare('SELECT id FROM rentals WHERE id = :rid AND tenant_id = :tid LIMIT 1');
    $ownStmt->execute([':rid' => $rental_id, ':tid' => $tenant_id]);
    if (!$ownStmt->fetch(PDO::FETCH_ASSOC)) {
        http_response_code(403);
        echo json_encode(['status' => 'error', 'message' => 'Forbidden: rental does not belong to your account.']);
        exit;
    }
} catch (PDOException $e) {
    error_log('Tenant payments ownership check error: ' . $e->getMessage());
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Could not verify rental ownership.']);
    exit;
}

$dbPath = null;
$fullUrl = null;

if (strcasecmp($payment_method, 'Cash') !== 0) {
    if (!isset($_FILES['proof_image']) || $_FILES['proof_image']['error'] !== UPLOAD_ERR_OK) {
        http_response_code(422);
        echo json_encode(['status' => 'error', 'message' => 'Please upload a proof of payment image']);
        exit;
    }

    // Limit file size to 10 MB
    if ((int) ($_FILES['proof_image']['size'] ?? 0) > 10 * 1024 * 1024) {
        http_response_code(422);
        echo json_encode(['status' => 'error', 'message' => 'Proof file is too large. Maximum size is 10MB.']);
        exit;
    }

    $tmpPath = (string) $_FILES['proof_image']['tmp_name'];
    $fileExtension = strtolower(pathinfo((string) $_FILES['proof_image']['name'], PATHINFO_EXTENSION));
    $allowedExtensions = ['jpg', 'jpeg', 'png', 'pdf'];
    if (!in_array($fileExtension, $allowedExtensions, true)) {
        http_response_code(422);
        echo json_encode(['status' => 'error', 'message' => 'Invalid file format. Only JPG, PNG, and PDF are allowed.']);
        exit;
    }

    // Validate actual file MIME type via finfo (prevents renamed PHP/script uploads)
    if (function_exists('finfo_open')) {
        $finfo = finfo_open(FILEINFO_MIME_TYPE);
        $detectedMime = $finfo ? (string) finfo_file($finfo, $tmpPath) : '';
        if ($finfo) {
            finfo_close($finfo);
        }
        $allowedMimes = ['image/jpeg', 'image/png', 'application/pdf'];
        if ($detectedMime !== '' && !in_array($detectedMime, $allowedMimes, true)) {
            http_response_code(422);
            echo json_encode(['status' => 'error', 'message' => 'Invalid proof file content. Only JPG, PNG, and PDF are allowed.']);
            exit;
        }
    }

    $uploadDir = '../../../assets/images/proofs/';
    if (!is_dir($uploadDir)) {
        mkdir($uploadDir, 0750, true);
    }

    // Cryptographically unpredictable filename (no tenant_id or timestamp leakage)
    $fileName = 'proof_' . bin2hex(random_bytes(16)) . '.' . $fileExtension;
    $targetPath = $uploadDir . $fileName;

    if (move_uploaded_file($tmpPath, $targetPath)) {
        @chmod($targetPath, 0640);
        $dbPath = 'assets/images/proofs/' . $fileName;
        $fullUrl = hr_tenant_proof_url($dbPath);
    } else {
        http_response_code(500);
        echo json_encode(['status' => 'error', 'message' => 'Failed to save uploaded file on server']);
        exit;
    }
}

try {
    $sql = "INSERT INTO rent_payments (rental_id, tenant_id, month_year, amount, currency, status, payment_method, proof_file, months_paid)
            VALUES (:rid, :tid, :my, :amt, 'ZMW', 'pending', :method, :proof, 1)";
    $stmt = $conn->prepare($sql);
    if ($stmt->execute([
        ':rid' => $rental_id,
        ':tid' => $tenant_id,
        ':my' => $month_year,
        ':amt' => $amount,
        ':method' => $payment_method,
        ':proof' => $dbPath,
    ])) {
        echo json_encode([
            'status' => 'success',
            'message' => 'Payment submitted successfully. Waiting for dealer approval.',
            'proof_url' => $fullUrl,
        ]);
    } else {
        http_response_code(500);
        echo json_encode(['status' => 'error', 'message' => 'Could not save payment.']);
    }
} catch (PDOException $e) {
    error_log('Tenant payments insert error: ' . $e->getMessage());
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Could not save payment right now.']);
}

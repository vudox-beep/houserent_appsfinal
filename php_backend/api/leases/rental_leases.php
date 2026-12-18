<?php
require_once __DIR__ . '/../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
/**
 * Digital rental leases API
 * Upload to: php_backend/api/leases/rental_leases.php
 *
 * Actions:
 *  GET  ?action=list
 *  GET  ?action=get&lease_id=
 *  POST action=create  { rental_id, deposit_amount?, send? }
 *  POST action=sign    { lease_id, signed_name, signature_data }
 *  POST action=cancel  { lease_id } (dealer only)
 */
header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(204);
    exit;
}

require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../auth.php';
$leaseHelpersPath = __DIR__ . '/../includes/rental_lease_helpers.php';
if (!is_file($leaseHelpersPath)) {
    $leaseHelpersPath = __DIR__ . '/../../../house/includes/rental_lease_helpers.php';
}
if (is_file($leaseHelpersPath)) {
    require_once $leaseHelpersPath;
}
if (!isset($conn) || !($conn instanceof PDO)) {
    $conn = (new Database())->connect();
}

function lease_json($payload, int $code = 200): void
{
    http_response_code($code);
    echo json_encode($payload);
    exit;
}

function lease_json_and_continue($payload, int $code = 200): void
{
    $body = (string) json_encode($payload);
    ignore_user_abort(true);
    http_response_code($code);
    header('Connection: close');
    header('Content-Length: ' . strlen($body));
    echo $body;
    while (ob_get_level() > 0) {
        @ob_end_flush();
    }
    @flush();
    if (function_exists('fastcgi_finish_request')) {
        @fastcgi_finish_request();
    }
}

function lease_public_row(?array $lease, ?PDO $conn = null): ?array
{
    if (!$lease) {
        return null;
    }
    if ($conn instanceof PDO) {
        try {
            $uStmt = $conn->prepare('SELECT email, phone FROM users WHERE id = ? LIMIT 1');
            if (!empty($lease['dealer_id']) && empty($lease['dealer_email'])) {
                $uStmt->execute([(int) $lease['dealer_id']]);
                if ($r = $uStmt->fetch(PDO::FETCH_ASSOC)) {
                    $lease['dealer_email'] = (string) ($r['email'] ?? '');
                    $lease['dealer_phone'] = (string) ($r['phone'] ?? '');
                }
            }
            if (!empty($lease['tenant_id']) && empty($lease['tenant_email'])) {
                $uStmt->execute([(int) $lease['tenant_id']]);
                if ($r = $uStmt->fetch(PDO::FETCH_ASSOC)) {
                    $lease['tenant_email'] = (string) ($r['email'] ?? '');
                    $lease['tenant_phone'] = (string) ($r['phone'] ?? '');
                }
            }
        } catch (Throwable $e) {
            // Non-fatal
        }
    }
    // Tamper-evident SHA-256 integrity seal over terms, parties, and signature timestamps.
    $canonical = implode('|', [
        (string) ($lease['id'] ?? ''),
        (string) ($lease['rental_id'] ?? ''),
        (string) ($lease['dealer_id'] ?? ''),
        (string) ($lease['tenant_id'] ?? ''),
        (string) ($lease['property_title'] ?? ''),
        (string) ($lease['rent_amount'] ?? ''),
        (string) ($lease['currency'] ?? ''),
        (string) ($lease['terms_body'] ?? ''),
        (string) ($lease['dealer_signed_name'] ?? ''),
        (string) ($lease['dealer_signed_at'] ?? ''),
        (string) ($lease['tenant_signed_name'] ?? ''),
        (string) ($lease['tenant_signed_at'] ?? ''),
        (string) ($lease['status'] ?? ''),
    ]);
    $lease['document_hash'] = hash('sha256', $canonical);
    $lease['verification_code'] = strtoupper(substr($lease['document_hash'], 0, 12));
    $lease['is_immutable'] = strtolower((string) ($lease['status'] ?? '')) === 'signed';
    return $lease;
}

try {
    $user = authorize(['dealer', 'agent', 'company', 'user', 'tenant']);
} catch (Throwable $e) {
    // authorize already exits on failure
    exit;
}

$userId = (int) $user['id'];
$role = strtolower((string) $user['role']);
if ($role === 'tenant') {
    $role = 'user';
} elseif (in_array($role, ['agent', 'company'], true)) {
    $role = 'dealer';
}

$input = [];
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $raw = file_get_contents('php://input');
    $decoded = json_decode((string) $raw, true);
    $input = is_array($decoded) ? $decoded : $_POST;
}

$action = trim((string) ($input['action'] ?? $_GET['action'] ?? 'list'));

try {
    // Ensure table exists automatically (idempotent).
    $conn->query('SELECT 1 FROM rental_leases LIMIT 1');
} catch (Throwable $e) {
    try {
        $conn->exec("
            CREATE TABLE IF NOT EXISTS `rental_leases` (
              `id` int(11) unsigned NOT NULL AUTO_INCREMENT,
              `rental_id` int(11) unsigned NOT NULL,
              `property_id` int(11) unsigned NOT NULL,
              `dealer_id` int(11) unsigned NOT NULL,
              `tenant_id` int(11) unsigned NOT NULL,
              `property_title` varchar(255) NOT NULL,
              `property_location` varchar(255) DEFAULT NULL,
              `dealer_name` varchar(150) NOT NULL,
              `tenant_name` varchar(150) NOT NULL,
              `room_number` varchar(50) DEFAULT NULL,
              `rent_amount` decimal(10,2) NOT NULL,
              `deposit_amount` decimal(10,2) NOT NULL DEFAULT 0.00,
              `currency` varchar(3) NOT NULL DEFAULT 'ZMW',
              `start_date` date NOT NULL,
              `end_date` date DEFAULT NULL,
              `due_day` tinyint unsigned NOT NULL DEFAULT 1,
              `terms_body` mediumtext NOT NULL,
              `status` enum('draft','pending_tenant','pending_dealer','signed','cancelled') NOT NULL DEFAULT 'draft',
              `dealer_signed_name` varchar(150) DEFAULT NULL,
              `dealer_signature_data` mediumtext DEFAULT NULL,
              `dealer_signed_at` datetime DEFAULT NULL,
              `tenant_signed_name` varchar(150) DEFAULT NULL,
              `tenant_signature_data` mediumtext DEFAULT NULL,
              `tenant_signed_at` datetime DEFAULT NULL,
              `created_by` int(11) unsigned DEFAULT NULL,
              `created_at` timestamp NOT NULL DEFAULT current_timestamp(),
              `updated_at` timestamp NOT NULL DEFAULT current_timestamp() ON UPDATE current_timestamp(),
              PRIMARY KEY (`id`),
              KEY `idx_lease_rental` (`rental_id`,`status`),
              KEY `idx_lease_dealer_status` (`dealer_id`,`status`,`updated_at`),
              KEY `idx_lease_tenant_status` (`tenant_id`,`status`,`updated_at`),
              KEY `idx_lease_property` (`property_id`)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
        ");
    } catch (Throwable $createErr) {
        lease_json([
            'status' => 'error',
            'message' => 'Could not initialize rental_leases table: ' . $createErr->getMessage(),
        ], 500);
    }
}

if ($action === 'list') {
    if ($role === 'dealer') {
        $stmt = $conn->prepare(
            "SELECT id, rental_id, property_title, property_location, tenant_name, rent_amount, currency,
                    start_date, end_date, status, dealer_signed_at, tenant_signed_at, created_at, updated_at
             FROM rental_leases
             WHERE dealer_id = :uid
             ORDER BY updated_at DESC
             LIMIT 100"
        );
        $stmt->execute([':uid' => $userId]);
    } else {
        $stmt = $conn->prepare(
            "SELECT id, rental_id, property_title, property_location, dealer_name, rent_amount, currency,
                    start_date, end_date, status, dealer_signed_at, tenant_signed_at, created_at, updated_at
             FROM rental_leases
             WHERE tenant_id = :uid
             ORDER BY updated_at DESC
             LIMIT 100"
        );
        $stmt->execute([':uid' => $userId]);
    }
    lease_json(['status' => 'success', 'data' => $stmt->fetchAll(PDO::FETCH_ASSOC)]);
}

if ($action === 'get') {
    $leaseId = (int) ($input['lease_id'] ?? $_GET['lease_id'] ?? 0);
    $lease = hr_lease_get($conn, $leaseId);
    if (!$lease) {
        lease_json(['status' => 'error', 'message' => 'Lease not found'], 404);
    }
    $allowed = ($role === 'dealer' && (int) $lease['dealer_id'] === $userId)
        || ($role === 'user' && (int) $lease['tenant_id'] === $userId);
    if (!$allowed) {
        lease_json(['status' => 'error', 'message' => 'Not authorized'], 403);
    }
    lease_json(['status' => 'success', 'data' => lease_public_row($lease, $conn)]);
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
    lease_json(['status' => 'error', 'message' => 'Invalid action'], 422);
}

// Rate limit write operations (create / sign / cancel) to prevent abuse and notification spam.
$rlPath = __DIR__ . '/../includes/RateLimiter.php';
if (is_file($rlPath)) {
    require_once $rlPath;
    if (class_exists('RateLimiter')) {
        $limiter = new RateLimiter(20, 300);
        if (!$limiter->check('lease_write_u' . $userId)) {
            lease_json(['status' => 'error', 'message' => 'Too many lease actions. Please wait a few minutes.'], 429);
        }
    }
}

if ($action === 'create') {
    if ($role !== 'dealer') {
        lease_json(['status' => 'error', 'message' => 'Only landlords/dealers can create leases'], 403);
    }
    $rentalId = (int) ($input['rental_id'] ?? 0);
    $tenantEmail = strtolower(trim((string) ($input['tenant_email'] ?? '')));
    $deposit = max(0.0, (float) ($input['deposit_amount'] ?? 0));
    $send = !isset($input['send']) || (bool) $input['send'];
    $terms = isset($input['terms_body']) ? trim(strip_tags((string) $input['terms_body'])) : null;
    if ($terms !== null && strlen($terms) > 20000) {
        lease_json(['status' => 'error', 'message' => 'Agreement terms exceed maximum length (20,000 chars).'], 422);
    }

    if ($rentalId <= 0 && $tenantEmail !== '') {
        if (!filter_var($tenantEmail, FILTER_VALIDATE_EMAIL)) {
            lease_json(['status' => 'error', 'message' => 'Please enter a valid tenant email address.'], 422);
        }
        $lookup = $conn->prepare(
            "SELECT r.id
               FROM rentals r
               JOIN users u ON u.id = r.tenant_id
              WHERE r.dealer_id = :did
                AND LOWER(TRIM(u.email)) = :email
              ORDER BY (r.status = 'active') DESC, r.id DESC
              LIMIT 1"
        );
        $lookup->execute([':did' => $userId, ':email' => $tenantEmail]);
        $rentalId = (int) ($lookup->fetchColumn() ?: 0);
        if ($rentalId <= 0) {
            lease_json([
                'status' => 'error',
                'message' => 'No rental found for that tenant email under your account. Add the tenant to a property first.',
            ], 404);
        }
    }

    $check = $conn->prepare('SELECT id FROM rentals WHERE id = :id AND dealer_id = :did LIMIT 1');
    $check->execute([':id' => $rentalId, ':did' => $userId]);
    if (!$check->fetchColumn()) {
        lease_json(['status' => 'error', 'message' => 'Rental not found for this landlord/dealer'], 404);
    }

    $result = hr_lease_create_from_rental($conn, $rentalId, $userId, $deposit, $terms, $send);
    if (!$result['ok']) {
        lease_json(['status' => 'error', 'message' => $result['message'] ?? 'Could not create lease'], 422);
    }

    $lease = $result['lease'];
    $publicLease = lease_public_row($lease, $conn);
    lease_json_and_continue([
        'status' => 'success',
        'message' => $send ? 'Lease created and sent to tenant' : 'Lease draft created',
        'lease_id' => $result['lease_id'],
        'data' => $publicLease,
    ], 201);

    if ($send && $lease) {
        try {
            hr_lease_notify_party(
                $conn,
                $lease,
                'Rental lease ready to sign',
                'Your landlord sent a digital lease for ' . ($lease['property_title'] ?? 'your rental') . '. Open the app to review and sign.',
                'user'
            );
        } catch (Throwable $e) {
            error_log('Lease create notify error: ' . $e->getMessage());
        }
    }
    exit;
}

if ($action === 'sign') {
    $leaseId = (int) ($input['lease_id'] ?? 0);
    $signedName = trim(strip_tags((string) ($input['signed_name'] ?? '')));
    $signatureData = trim((string) ($input['signature_data'] ?? ''));

    if ($signedName === '' || mb_strlen($signedName) > 120) {
        lease_json(['status' => 'error', 'message' => 'Please enter a valid full name (max 120 characters).'], 422);
    }
    if ($signatureData !== '') {
        $isStroke = (bool) preg_match('/^stroke:v1:[0-9.,;|\-\s]+$/', $signatureData);
        $isPng = (bool) preg_match('#^data:image/png;base64,[A-Za-z0-9+/=\s]+$#', $signatureData);
        if (strlen($signatureData) > 350000 || (!$isStroke && !$isPng)) {
            lease_json(['status' => 'error', 'message' => 'Invalid signature format.'], 422);
        }
        if ($isPng) {
            $rawPng = base64_decode(substr($signatureData, strlen('data:image/png;base64,')), true);
            if ($rawPng === false || strlen($rawPng) < 32 || substr($rawPng, 0, 8) !== "\x89PNG\r\n\x1a\n") {
                lease_json(['status' => 'error', 'message' => 'Signature image failed PNG integrity verification.'], 422);
            }
        }
    }

    $result = hr_lease_sign($conn, $leaseId, $userId, $role, $signedName, $signatureData);
    if (!$result['ok']) {
        lease_json(['status' => 'error', 'message' => $result['message'] ?? 'Sign failed'], 422);
    }
    $lease = $result['lease'];
    $publicLease = lease_public_row($lease, $conn);
    lease_json_and_continue([
        'status' => 'success',
        'message' => 'Signature saved',
        'data' => $publicLease,
    ]);

    try {
        if ($lease && ($lease['status'] ?? '') === 'signed') {
            $other = $role === 'dealer' ? 'user' : 'dealer';
            hr_lease_notify_party(
                $conn,
                $lease,
                'Lease fully signed',
                'The rental lease for ' . ($lease['property_title'] ?? 'your property') . ' is now fully signed.',
                $other
            );
        } elseif ($lease && $role === 'dealer') {
            hr_lease_notify_party(
                $conn,
                $lease,
                'Landlord signed your lease',
                'Please open HouseRent Africa and sign your rental lease.',
                'user'
            );
        } elseif ($lease && $role === 'user') {
            hr_lease_notify_party(
                $conn,
                $lease,
                'Tenant signed the lease',
                ($lease['tenant_name'] ?? 'Tenant') . ' signed the lease for ' . ($lease['property_title'] ?? 'your property') . '.',
                'dealer'
            );
        }
    } catch (Throwable $e) {
        error_log('Lease sign notify error: ' . $e->getMessage());
    }
    exit;
}

if ($action === 'cancel') {
    if ($role !== 'dealer') {
        lease_json(['status' => 'error', 'message' => 'Only dealers can cancel'], 403);
    }
    $leaseId = (int) ($input['lease_id'] ?? 0);
    $lease = hr_lease_get($conn, $leaseId);
    if (!$lease || (int) $lease['dealer_id'] !== $userId) {
        lease_json(['status' => 'error', 'message' => 'Lease not found'], 404);
    }
    if (($lease['status'] ?? '') === 'signed') {
        lease_json(['status' => 'error', 'message' => 'Signed leases cannot be cancelled'], 422);
    }
    $upd = $conn->prepare("UPDATE rental_leases SET status = 'cancelled' WHERE id = :id");
    $upd->execute([':id' => $leaseId]);
    lease_json(['status' => 'success', 'message' => 'Lease cancelled']);
}

lease_json(['status' => 'error', 'message' => 'Invalid action'], 422);

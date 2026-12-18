<?php
if (is_file(__DIR__ . '/../../includes/hr_cors.php')) {
    require_once __DIR__ . '/../../includes/hr_cors.php';
}
if (function_exists('hr_apply_cors')) {
    hr_apply_cors();
} else {
    header('Access-Control-Allow-Origin: *');
}
if (is_file(__DIR__ . '/../../includes/listings_cache.php')) {
    require_once __DIR__ . '/../../includes/listings_cache.php';
}
header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

require_once '../../db.php';
require_once '../../auth.php';

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit;
}

$user = verifyToken();
if (!$user || !isset($user['id'])) {
    http_response_code(401);
    echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
    exit;
}
// Same as landlords: agent and private company manage their own listings.
$role = strtolower(trim((string) ($user['role'] ?? '')));
if (!in_array($role, ['dealer', 'agent', 'company', 'admin'], true)) {
    http_response_code(403);
    echo json_encode(['status' => 'error', 'message' => 'User role not authorized']);
    exit;
}
$dealer_id = (int) $user['id'];

$data = json_decode((string) file_get_contents('php://input'), true);
if (!is_array($data) || empty($data)) {
    $data = $_POST;
}

$property_id = (int) ($data['property_id'] ?? 0);
$rawStatus = strtolower(trim((string) ($data['status'] ?? '')));

if ($property_id <= 0 || $rawStatus === '') {
    echo json_encode(['status' => 'error', 'message' => 'Property ID and status are required.']);
    exit;
}

if (!in_array($rawStatus, ['available', 'taken', 'rented', 'sold'], true)) {
    echo json_encode(['status' => 'error', 'message' => 'Invalid status.']);
    exit;
}

try {
    // Verify dealer owns this property (admins may update any property)
    if ($role === 'admin') {
        $verifyStmt = $conn->prepare('SELECT id, dealer_id FROM properties WHERE id = ? LIMIT 1');
        $verifyStmt->execute([$property_id]);
    } else {
        $verifyStmt = $conn->prepare('SELECT id, dealer_id FROM properties WHERE id = ? AND dealer_id = ? LIMIT 1');
        $verifyStmt->execute([$property_id, $dealer_id]);
    }
    $prop = $verifyStmt->fetch(PDO::FETCH_ASSOC);
    if (!$prop) {
        echo json_encode(['status' => 'error', 'message' => 'Unauthorized to modify this property.']);
        exit;
    }

    // Match the live database ENUM ('rented' vs 'taken') so marking rented never fails.
    $dbStatus = ($rawStatus === 'taken') ? 'rented' : $rawStatus;
    try {
        $col = $conn->query("SHOW COLUMNS FROM properties LIKE 'status'")->fetch(PDO::FETCH_ASSOC);
        $colType = strtolower((string) ($col['Type'] ?? ''));
        if (strpos($colType, 'enum(') === 0) {
            $hasRented = strpos($colType, "'rented'") !== false;
            $hasTaken = strpos($colType, "'taken'") !== false;
            if ($dbStatus === 'rented' && !$hasRented && $hasTaken) {
                $dbStatus = 'taken';
            } elseif ($dbStatus === 'sold' && strpos($colType, "'sold'") === false) {
                $dbStatus = $hasRented ? 'rented' : ($hasTaken ? 'taken' : 'available');
            }
        }
    } catch (Throwable $e) {
        // Proceed with canonical value.
    }

    $stmt = $conn->prepare('UPDATE properties SET status = ? WHERE id = ?');
    $stmt->execute([$dbStatus, $property_id]);

    if (function_exists('listings_cache_clear')) {
        listings_cache_clear();
    }

    echo json_encode([
        'status' => 'success',
        'new_status' => $dbStatus,
        'message' => 'Property status updated successfully.',
    ]);
} catch (PDOException $e) {
    error_log('Property update_status error: ' . $e->getMessage());
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Could not update property status.']);
}

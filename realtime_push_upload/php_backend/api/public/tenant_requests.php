<?php
require_once __DIR__ . '/../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
ob_start();
ini_set('display_errors', 0);
error_reporting(E_ALL);

function json_response(array $payload, int $code = 200): void {
    while (ob_get_level() > 0) {
        ob_end_clean();
    }
    http_response_code($code);
    echo json_encode($payload);
    exit;
}

header('Content-Type: application/json');
header('Access-Control-Allow-Methods: GET, POST');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

require_once '../db.php';
require_once '../auth.php';
require_once '../includes/api_cache.php';

if (!function_exists('houserentSendHouseHuntPush')) {
    function houserentSendHouseHuntPush(
        PDO $conn,
        array $ensureUserIds,
        string $title,
        string $body,
        array $data = []
    ): array {
        if (function_exists('sendFirebaseNotificationEnsuringUsers')) {
            return sendFirebaseNotificationEnsuringUsers(
                $conn,
                'all',
                $ensureUserIds,
                $title,
                $body,
                $data
            );
        }

        return sendFirebaseNotificationToRole($conn, 'all', $title, $body, $data);
    }
}

$method = $_SERVER['REQUEST_METHOD'];
$action = $_POST['action'] ?? ($_GET['action'] ?? '');

// If receiving raw JSON
$rawInput = file_get_contents("php://input");
if (!empty($rawInput)) {
    $decoded = json_decode($rawInput, true);
    if (is_array($decoded)) {
        if (isset($decoded['action'])) {
            $action = $decoded['action'];
        }
        $_POST = array_merge($_POST, $decoded);
    }
}

if ($action === 'get_requests') {
    try {
        $cached = hr_api_cache_get('treq', 'list');
        if (is_array($cached)) {
            while (ob_get_level() > 0) {
                ob_end_clean();
            }
            hr_api_cache_send($cached, true);
            exit;
        }

        // Fetch all requests, joining with the users table to get the name, and subquery for comment count
        $stmt = $conn->prepare("
            SELECT tr.*, u.name, u.role
            FROM tenant_requests tr
            JOIN users u ON tr.user_id = u.id
            ORDER BY tr.created_at ASC
            LIMIT 100
        ");
        $stmt->execute();
        $requests = $stmt->fetchAll(PDO::FETCH_ASSOC);

        // Fetch all comments for these requests
        if (!empty($requests)) {
            $request_ids = array_column($requests, 'id');
            $in_clause = implode(',', array_fill(0, count($request_ids), '?'));
            $comment_stmt = $conn->prepare("
                SELECT c.*, u.name, u.role 
                FROM tenant_request_comments c
                JOIN users u ON c.user_id = u.id
                WHERE c.request_id IN ($in_clause)
                ORDER BY c.created_at ASC
            ");
            $comment_stmt->execute($request_ids);
            $all_comments = $comment_stmt->fetchAll(PDO::FETCH_ASSOC);

            $comments_by_request = [];
            foreach ($all_comments as $comment) {
                $comments_by_request[$comment['request_id']][] = $comment;
            }

            foreach ($requests as &$req) {
                $req['comments'] = $comments_by_request[$req['id']] ?? [];
                $req['comment_count'] = count($req['comments']);
            }
            unset($req);
        } else {
            foreach ($requests as &$req) {
                $req['comments'] = [];
                $req['comment_count'] = 0;
            }
            unset($req);
        }

        $payload = ['status' => 'success', 'data' => $requests];
        $json = json_encode($payload);
        $wrap = hr_api_cache_put('treq', 'list', $json, 45);
        while (ob_get_level() > 0) {
            ob_end_clean();
        }
        hr_api_cache_send($wrap, false);
        exit;
    } catch (Exception $e) {
        // Fallback if comment table doesn't exist yet
        if (strpos($e->getMessage(), 'Base table or view not found') !== false) {
            $stmt = $conn->prepare("
                SELECT tr.*, u.name, u.role, 0 as comment_count
                FROM tenant_requests tr
                JOIN users u ON tr.user_id = u.id
                ORDER BY tr.created_at ASC
                LIMIT 100
            ");
            $stmt->execute();
            $requests = $stmt->fetchAll(PDO::FETCH_ASSOC);
            json_response(['status' => 'success', 'data' => $requests]);
        }
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} elseif ($action === 'get_requests_count') {
    try {
        $cachedCount = hr_api_cache_get('treq', 'count');
        if (is_array($cachedCount)) {
            while (ob_get_level() > 0) {
                ob_end_clean();
            }
            hr_api_cache_send($cachedCount, true);
            exit;
        }
        $stmt = $conn->prepare("SELECT COUNT(*) as total FROM tenant_requests");
        $stmt->execute();
        $result = $stmt->fetch(PDO::FETCH_ASSOC);
        $payload = ['status' => 'success', 'data' => ['total' => (int)$result['total']]];
        $wrap = hr_api_cache_put('treq', 'count', json_encode($payload), 45);
        while (ob_get_level() > 0) {
            ob_end_clean();
        }
        hr_api_cache_send($wrap, false);
        exit;
    } catch (Exception $e) {
        json_response(['status' => 'success', 'data' => ['total' => 0]]); // Fallback
    }
} elseif ($action === 'add_request') {
    $user = verifyToken();
    if (!$user || !isset($user['id'])) {
        json_response(['status' => 'error', 'message' => 'Unauthorized'], 401);
    }

    $user_id = $user['id'];
    $message = $_POST['message'] ?? '';
    $property_type = $_POST['property_type'] ?? 'Any';
    $location = $_POST['location'] ?? 'Any';
    $budget = !empty($_POST['budget']) ? floatval($_POST['budget']) : null;

    if (empty(trim($message))) {
        json_response(['status' => 'error', 'message' => 'Message is required.']);
    }

    try {
        // Use the same paid tenant access managed by tenant_contact_payment.php.
        // That API remains the single source of truth for payment status.
        $accessStmt = $conn->prepare("
            SELECT id
            FROM premium_contacts
            WHERE user_id = ? AND status = 'active'
            LIMIT 1
        ");
        $accessStmt->execute([$user_id]);
        if (!$accessStmt->fetch(PDO::FETCH_ASSOC)) {
            json_response([
                'status' => 'error',
                'code' => 'TENANT_PAYMENT_REQUIRED',
                'message' => 'A one-time K10 tenant access payment is required to post a house request.'
            ]);
        }

        $stmt = $conn->prepare("
            INSERT INTO tenant_requests (user_id, message, property_type, location, budget) 
            VALUES (?, ?, ?, ?, ?)
        ");
        $stmt->execute([$user_id, $message, $property_type, $location, $budget]);
        $new_id = $conn->lastInsertId();

        // Fetch the newly created record to send back to Flutter/Supabase Broadcast
        $fetchStmt = $conn->prepare("
            SELECT tr.*, u.name, u.role 
            FROM tenant_requests tr 
            JOIN users u ON tr.user_id = u.id 
            WHERE tr.id = ?
        ");
        $fetchStmt->execute([$new_id]);
        $new_request = $fetchStmt->fetch(PDO::FETCH_ASSOC);
        $new_request['comments'] = [];
        $new_request['comment_count'] = 0;

        // Real-time push for House Hunt posts — notify all registered app users.
        $posterName = trim((string)($new_request['name'] ?? 'A tenant'));
        $snippet = trim((string)$message);
        if (strlen($snippet) > 110) {
            $snippet = substr($snippet, 0, 107) . '...';
        }
        $pushTitle = 'New House Request';
        $pushBody = $posterName . ': ' . $snippet;
        if ($location !== '' && strtolower($location) !== 'any') {
            $pushBody .= ' · ' . $location;
        }
        $budgetVal = $new_request['budget'] ?? $budget ?? null;
        $budgetLabel = '';
        if ($budgetVal !== null && $budgetVal !== '' && (float) $budgetVal > 0) {
            $budgetLabel = 'K' . number_format((float) $budgetVal, 2);
            $pushBody .= ' · ' . $budgetLabel;
        }

        try {
            try {
                $conn->exec("ALTER TABLE notifications ADD COLUMN price VARCHAR(100) NULL DEFAULT NULL");
            } catch (Throwable $e) {
            }
            try {
                $conn->exec("ALTER TABLE notifications ADD COLUMN location VARCHAR(255) NULL DEFAULT NULL");
            } catch (Throwable $e) {
            }
            try {
                $conn->exec("ALTER TABLE notifications ADD COLUMN request_id INT NULL DEFAULT NULL");
            } catch (Throwable $e) {
            }

            $locStore = ($location !== '' && strtolower($location) !== 'any') ? $location : null;
            $notifStmt = $conn->prepare("
                INSERT INTO notifications (title, message, type, target_role, is_active, created_by, price, location, request_id)
                VALUES (?, ?, 'info', 'all', 1, ?, ?, ?, ?)
            ");
            $notifStmt->execute([
                $pushTitle,
                $pushBody,
                $user_id,
                $budgetLabel !== '' ? $budgetLabel : null,
                $locStore,
                (int) $new_id,
            ]);
            $notificationId = (int)$conn->lastInsertId();

            $firebasePushFile = dirname(__DIR__) . '/notifications/firebase_push.php';
            if (is_file($firebasePushFile)) {
                require_once $firebasePushFile;
                houserentSendHouseHuntPush($conn, [$user_id], $pushTitle, $pushBody, [
                    'id' => (string)$notificationId,
                    'notification_id' => (string)$notificationId,
                    'type' => 'house_hunt',
                    'request_id' => (string)$new_id,
                    'target_role' => 'all',
                    'price' => $budgetLabel,
                    'location' => (string) ($locStore ?? ''),
                    'click_action' => 'FLUTTER_NOTIFICATION_CLICK',
                    'route' => '/tenant-requests',
                ]);
            }
        } catch (Throwable $pushError) {
            error_log('House hunt FCM push failed: ' . $pushError->getMessage());
        }

        hr_api_cache_clear('treq');
        json_response(['status' => 'success', 'data' => $new_request]);
    } catch (Exception $e) {
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} elseif ($action === 'get_comments') {
    $request_id = $_POST['request_id'] ?? ($_GET['request_id'] ?? null);
    if (!$request_id) {
        json_response(['status' => 'error', 'message' => 'Request ID required']);
    }

    try {
        $stmt = $conn->prepare("
            SELECT c.*, u.name, u.role 
            FROM tenant_request_comments c
            JOIN users u ON c.user_id = u.id
            WHERE c.request_id = ?
            ORDER BY c.created_at ASC
        ");
        $stmt->execute([$request_id]);
        $comments = $stmt->fetchAll(PDO::FETCH_ASSOC);

        json_response(['status' => 'success', 'data' => $comments]);
    } catch (Exception $e) {
        // Fallback if table doesn't exist yet so it doesn't crash
        if (strpos($e->getMessage(), 'Base table or view not found') !== false) {
            json_response(['status' => 'success', 'data' => []]);
        }
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} elseif ($action === 'add_comment') {
    $user = verifyToken();
    if (!$user || !isset($user['id'])) {
        json_response(['status' => 'error', 'message' => 'Unauthorized'], 401);
    }

    $request_id = $_POST['request_id'] ?? null;
    $comment = $_POST['comment'] ?? '';

    if (!$request_id || empty(trim($comment))) {
        json_response(['status' => 'error', 'message' => 'Request ID and comment are required']);
    }

    try {
        $stmt = $conn->prepare("INSERT INTO tenant_request_comments (request_id, user_id, comment) VALUES (?, ?, ?)");
        $stmt->execute([$request_id, $user['id'], $comment]);
        $new_id = $conn->lastInsertId();

        $fetchStmt = $conn->prepare("
            SELECT c.*, u.name, u.role 
            FROM tenant_request_comments c 
            JOIN users u ON c.user_id = u.id 
            WHERE c.id = ?
        ");
        $fetchStmt->execute([$new_id]);
        $new_comment = $fetchStmt->fetch(PDO::FETCH_ASSOC);

        // Notify all users when someone responds on House Hunt.
        try {
            $reqStmt = $conn->prepare("
                SELECT tr.user_id AS poster_user_id, tr.message, tr.location, tr.budget, u.name AS poster_name
                FROM tenant_requests tr
                JOIN users u ON tr.user_id = u.id
                WHERE tr.id = ?
                LIMIT 1
            ");
            $reqStmt->execute([$request_id]);
            $requestRow = $reqStmt->fetch(PDO::FETCH_ASSOC) ?: [];
            $posterUserId = (int)($requestRow['poster_user_id'] ?? 0);

            $responderName = trim((string)($new_comment['name'] ?? 'Someone'));
            $responderRole = trim((string)($new_comment['role'] ?? ''));
            if ($responderRole === 'dealer') {
                $responderName .= ' (Dealer)';
            }

            $snippet = trim((string)$comment);
            if (strlen($snippet) > 100) {
                $snippet = substr($snippet, 0, 97) . '...';
            }

            $requestSnippet = trim((string)($requestRow['message'] ?? ''));
            if (strlen($requestSnippet) > 60) {
                $requestSnippet = substr($requestSnippet, 0, 57) . '...';
            }

            $loc = trim((string)($requestRow['location'] ?? ''));
            $budgetLabel = '';
            if (isset($requestRow['budget']) && (float)$requestRow['budget'] > 0) {
                $budgetLabel = 'K' . number_format((float)$requestRow['budget'], 2);
            }

            $pushTitle = 'New Reply on House Request';
            $pushBody = $responderName . ': ' . $snippet;
            if ($requestSnippet !== '') {
                $pushBody .= ' · re: ' . $requestSnippet;
            }
            if ($loc !== '' && strtolower($loc) !== 'any') {
                $pushBody .= ' · ' . $loc;
            }
            if ($budgetLabel !== '') {
                $pushBody .= ' · ' . $budgetLabel;
            }

            try { $conn->exec("ALTER TABLE notifications ADD COLUMN price VARCHAR(100) NULL DEFAULT NULL"); } catch (Throwable $e) {}
            try { $conn->exec("ALTER TABLE notifications ADD COLUMN location VARCHAR(255) NULL DEFAULT NULL"); } catch (Throwable $e) {}
            try { $conn->exec("ALTER TABLE notifications ADD COLUMN request_id INT NULL DEFAULT NULL"); } catch (Throwable $e) {}

            $notifStmt = $conn->prepare("
                INSERT INTO notifications (title, message, type, target_role, is_active, created_by, price, location, request_id)
                VALUES (?, ?, 'info', 'all', 1, ?, ?, ?, ?)
            ");
            $notifStmt->execute([
                $pushTitle,
                $pushBody,
                $user['id'],
                $budgetLabel !== '' ? $budgetLabel : null,
                ($loc !== '' && strtolower($loc) !== 'any') ? $loc : null,
                (int) $request_id,
            ]);
            $notificationId = (int)$conn->lastInsertId();

            $firebasePushFile = dirname(__DIR__) . '/notifications/firebase_push.php';
            if (is_file($firebasePushFile)) {
                require_once $firebasePushFile;
                $ensureUserIds = array_values(array_unique(array_filter(
                    [$posterUserId, (int)$user['id']],
                    static fn(int $id): bool => $id > 0
                )));
                houserentSendHouseHuntPush($conn, $ensureUserIds, $pushTitle, $pushBody, [
                    'id' => (string)$notificationId,
                    'notification_id' => (string)$notificationId,
                    'type' => 'house_hunt_reply',
                    'request_id' => (string)$request_id,
                    'comment_id' => (string)$new_id,
                    'poster_user_id' => (string)$posterUserId,
                    'price' => $budgetLabel,
                    'location' => $loc,
                    'target_role' => 'all',
                    'click_action' => 'FLUTTER_NOTIFICATION_CLICK',
                    'route' => '/tenant-requests',
                ]);
            }
        } catch (Throwable $pushError) {
            error_log('House hunt reply FCM push failed: ' . $pushError->getMessage());
        }

        hr_api_cache_clear('treq');
        json_response(['status' => 'success', 'data' => $new_comment]);
    } catch (Exception $e) {
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} else {
    json_response(['status' => 'error', 'message' => 'Invalid action']);
}

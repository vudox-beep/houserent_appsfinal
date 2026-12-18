<?php
// Soft-load CORS helper so missing deploy of hr_cors.php never blank-500s this feed.
$hrCors = __DIR__ . '/../includes/hr_cors.php';
if (is_file($hrCors)) {
    require_once $hrCors;
}
if (function_exists('hr_apply_cors')) {
    hr_apply_cors();
} else {
    header('Access-Control-Allow-Origin: *');
    header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
    header('Access-Control-Allow-Headers: Content-Type, Authorization');
    if (strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? '')) === 'OPTIONS') {
        http_response_code(204);
        exit;
    }
}
ob_start();
ini_set('display_errors', 0);
error_reporting(E_ALL);

function json_response(array $payload, int $code = 200) {
    while (ob_get_level() > 0) {
        ob_end_clean();
    }
    http_response_code($code);
    header('Content-Type: application/json; charset=UTF-8');
    echo json_encode($payload);
    exit;
}

header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: GET, POST');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

require_once __DIR__ . '/../db.php';

// Soft-load cache only. Auth is loaded later for write actions so a broken
// auth.php can never blank-500 the public House Request feed.
$hrCache = __DIR__ . '/../includes/api_cache.php';
if (is_file($hrCache)) {
    require_once $hrCache;
}
if (!function_exists('hr_api_cache_get')) {
    function hr_api_cache_get($namespace, $key) { return null; }
}
if (!function_exists('hr_api_cache_put')) {
    function hr_api_cache_put($namespace, $key, $payloadJson, $ttl = 45) {
        return [
            'etag' => '"' . md5((string) $payloadJson) . '"',
            'expires' => time() + max(5, (int) $ttl),
            'json' => $payloadJson,
        ];
    }
}
if (!function_exists('hr_api_cache_send')) {
    function hr_api_cache_send($wrap, $hit = false, $private = false) {
        header('Content-Type: application/json; charset=UTF-8');
        echo is_array($wrap) ? ($wrap['json'] ?? '{}') : '{}';
    }
}
if (!function_exists('hr_api_cache_clear')) {
    function hr_api_cache_clear($namespace) {}
}

function hr_treq_require_auth() {
    static $loaded = false;
    if (!$loaded) {
        $hrAuth = __DIR__ . '/../auth.php';
        if (is_file($hrAuth)) {
            require_once $hrAuth;
        }
        $loaded = true;
    }
    if (!function_exists('verifyToken')) {
        json_response(['status' => 'error', 'message' => 'Auth unavailable'], 500);
    }
    return verifyToken();
}

if (!function_exists('houserentSendHouseHuntPush')) {
    function houserentSendHouseHuntPush(
        $conn,
        $ensureUserIds,
        $title,
        $body,
        $data = []
    ) {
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
        if (function_exists('sendFirebaseNotificationToRole')) {
            return sendFirebaseNotificationToRole($conn, 'all', $title, $body, $data);
        }
        return ['sent' => 0, 'failed' => 0];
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
        // Newest first so LIMIT keeps the live feed, not only old posts.
        $stmt = $conn->prepare("
            SELECT tr.*, u.name, u.role
            FROM tenant_requests tr
            JOIN users u ON tr.user_id = u.id
            ORDER BY tr.created_at DESC
            LIMIT 100
        ");
        $stmt->execute();
        $requests = $stmt->fetchAll(PDO::FETCH_ASSOC);

        // Attach comments without ever failing the feed.
        if (!empty($requests)) {
            $all_comments = [];
            try {
                $request_ids = array_column($requests, 'id');
                $in_clause = implode(',', array_fill(0, count($request_ids), '?'));
                $comment_stmt = $conn->prepare("
                    SELECT c.id, c.request_id, c.user_id, c.comment, c.created_at, u.name, u.role
                    FROM tenant_request_comments c
                    JOIN users u ON c.user_id = u.id
                    WHERE c.request_id IN ($in_clause)
                    ORDER BY c.created_at DESC, c.id DESC
                ");
                $comment_stmt->execute($request_ids);
                $all_comments = $comment_stmt->fetchAll(PDO::FETCH_ASSOC);
            } catch (Throwable $e) {
                $all_comments = [];
            }

            $comments_by_request = [];
            foreach ($all_comments as $comment) {
                $comments_by_request[$comment['request_id']][] = $comment;
            }

            foreach ($requests as &$req) {
                $req['comments'] = $comments_by_request[$req['id']] ?? [];
                $req['comment_count'] = count($req['comments']);
            }
            unset($req);
        }

        $payload = ['status' => 'success', 'data' => $requests];
        $json = json_encode($payload);
        if ($json === false) {
            // Strip non-UTF8 without requiring mbstring.
            array_walk_recursive($payload, function (&$value) {
                if (is_string($value)) {
                    $value = preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F]/', '', $value);
                    if (function_exists('iconv')) {
                        $converted = @iconv('UTF-8', 'UTF-8//IGNORE', $value);
                        if ($converted !== false) {
                            $value = $converted;
                        }
                    }
                }
            });
            $json = json_encode($payload);
        }
        if ($json === false) {
            json_response(['status' => 'success', 'data' => []]);
        }

        try {
            $wrap = hr_api_cache_put('treq', 'list_desc_v2', $json, 45);
            while (ob_get_level() > 0) {
                ob_end_clean();
            }
            if (is_array($wrap) && !empty($wrap['json'])) {
                hr_api_cache_send($wrap, false);
                exit;
            }
        } catch (Throwable $e) {
            // Ignore cache failures.
        }

        json_response(['status' => 'success', 'data' => $requests]);
    } catch (Throwable $e) {
        // Last-resort plain list with no comments.
        try {
            $stmt = $conn->prepare("
                SELECT tr.*, u.name, u.role
                FROM tenant_requests tr
                JOIN users u ON tr.user_id = u.id
                ORDER BY tr.id DESC
                LIMIT 100
            ");
            $stmt->execute();
            $requests = $stmt->fetchAll(PDO::FETCH_ASSOC);
            foreach ($requests as &$req) {
                $req['comments'] = [];
                $req['comment_count'] = 0;
            }
            unset($req);
            json_response(['status' => 'success', 'data' => $requests]);
        } catch (Throwable $e2) {
            json_response([
                'status' => 'error',
                'message' => 'Could not load requests: ' . $e2->getMessage(),
            ], 500);
        }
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
    $user = hr_treq_require_auth();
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
        // Contact unlock is a 1-month subscription (expires_at).
        $hasAccess = false;
        try {
            $helper = __DIR__ . '/../../../api/includes/hr_tenant_pro.php';
            if (!is_file($helper)) {
                $helper = __DIR__ . '/../../../../api/includes/hr_tenant_pro.php';
            }
            if (is_file($helper)) {
                require_once $helper;
                $hasAccess = hr_tenant_pro_has_access($conn, (int) $user_id);
            } else {
                $accessStmt = $conn->prepare("
                    SELECT id
                    FROM premium_contacts
                    WHERE user_id = ?
                      AND status = 'active'
                      AND expires_at IS NOT NULL
                      AND expires_at > NOW()
                    LIMIT 1
                ");
                $accessStmt->execute([$user_id]);
                $hasAccess = (bool) $accessStmt->fetch(PDO::FETCH_ASSOC);
            }
        } catch (Throwable $e) {
            $hasAccess = false;
        }
        if (!$hasAccess) {
            json_response([
                'status' => 'error',
                'code' => 'TENANT_PAYMENT_REQUIRED',
                'message' => 'An active Tenant Pro monthly subscription is required to post a house request.'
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
        try {
            $conn->exec("ALTER TABLE tenant_request_comments ADD COLUMN parent_id INT NULL DEFAULT NULL");
        } catch (Throwable $e) {
        }

        try {
            $stmt = $conn->prepare("
                SELECT c.*, u.name, u.role,
                       pu.name AS reply_to_name
                FROM tenant_request_comments c
                JOIN users u ON c.user_id = u.id
                LEFT JOIN tenant_request_comments pc ON pc.id = c.parent_id
                LEFT JOIN users pu ON pu.id = pc.user_id
                WHERE c.request_id = ?
                ORDER BY c.created_at DESC, c.id DESC
            ");
            $stmt->execute([$request_id]);
            $comments = $stmt->fetchAll(PDO::FETCH_ASSOC);
        } catch (Throwable $e) {
            $stmt = $conn->prepare("
                SELECT c.*, u.name, u.role
                FROM tenant_request_comments c
                JOIN users u ON c.user_id = u.id
                WHERE c.request_id = ?
                ORDER BY c.created_at DESC, c.id DESC
            ");
            $stmt->execute([$request_id]);
            $comments = $stmt->fetchAll(PDO::FETCH_ASSOC);
        }

        json_response(['status' => 'success', 'data' => $comments]);
    } catch (Exception $e) {
        // Fallback if table doesn't exist yet so it doesn't crash
        if (strpos($e->getMessage(), 'Base table or view not found') !== false) {
            json_response(['status' => 'success', 'data' => []]);
        }
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} elseif ($action === 'add_comment') {
    $user = hr_treq_require_auth();
    if (!$user || !isset($user['id'])) {
        json_response(['status' => 'error', 'message' => 'Unauthorized'], 401);
    }

    $request_id = $_POST['request_id'] ?? null;
    $comment = trim((string) ($_POST['comment'] ?? ''));
    $parent_id = (int) ($_POST['parent_id'] ?? 0);

    if (!$request_id || $comment === '') {
        json_response(['status' => 'error', 'message' => 'Request ID and comment are required']);
    }

    try {
        try {
            $conn->exec("ALTER TABLE tenant_request_comments ADD COLUMN parent_id INT NULL DEFAULT NULL");
        } catch (Throwable $e) {
        }

        if ($parent_id > 0) {
            try {
                $parentCheck = $conn->prepare("SELECT id FROM tenant_request_comments WHERE id = ? AND request_id = ? LIMIT 1");
                $parentCheck->execute([$parent_id, $request_id]);
                if (!$parentCheck->fetchColumn()) {
                    $parent_id = 0;
                }
            } catch (Throwable $e) {
                $parent_id = 0;
            }
        }

        $insertedWithParent = false;
        try {
            $stmt = $conn->prepare("INSERT INTO tenant_request_comments (request_id, user_id, comment, parent_id) VALUES (?, ?, ?, ?)");
            $stmt->execute([$request_id, $user['id'], $comment, $parent_id > 0 ? $parent_id : null]);
            $insertedWithParent = true;
        } catch (Throwable $e) {
            $stmt = $conn->prepare("INSERT INTO tenant_request_comments (request_id, user_id, comment) VALUES (?, ?, ?)");
            $stmt->execute([$request_id, $user['id'], $comment]);
            $parent_id = 0;
        }
        $new_id = (int) $conn->lastInsertId();
        if ($new_id < 1) {
            json_response(['status' => 'error', 'message' => 'Failed to save comment'], 500);
        }

        $new_comment = null;
        try {
            if ($insertedWithParent) {
                $fetchStmt = $conn->prepare("
                    SELECT c.*, u.name, u.role,
                           pu.name AS reply_to_name
                    FROM tenant_request_comments c 
                    JOIN users u ON c.user_id = u.id
                    LEFT JOIN tenant_request_comments pc ON pc.id = c.parent_id
                    LEFT JOIN users pu ON pu.id = pc.user_id
                    WHERE c.id = ?
                ");
            } else {
                $fetchStmt = $conn->prepare("
                    SELECT c.*, u.name, u.role
                    FROM tenant_request_comments c 
                    JOIN users u ON c.user_id = u.id 
                    WHERE c.id = ?
                ");
            }
            $fetchStmt->execute([$new_id]);
            $new_comment = $fetchStmt->fetch(PDO::FETCH_ASSOC);
        } catch (Throwable $e) {
            try {
                $fetchStmt = $conn->prepare("
                    SELECT c.*, u.name, u.role
                    FROM tenant_request_comments c 
                    JOIN users u ON c.user_id = u.id 
                    WHERE c.id = ?
                ");
                $fetchStmt->execute([$new_id]);
                $new_comment = $fetchStmt->fetch(PDO::FETCH_ASSOC);
            } catch (Throwable $e2) {
                $new_comment = null;
            }
        }

        if (!is_array($new_comment)) {
            $new_comment = [
                'id' => $new_id,
                'request_id' => $request_id,
                'user_id' => $user['id'],
                'comment' => $comment,
                'parent_id' => $parent_id > 0 ? $parent_id : null,
                'created_at' => date('Y-m-d H:i:s'),
                'name' => 'You',
                'role' => $user['role'] ?? 'user',
            ];
        }
        if ($parent_id > 0 && empty($new_comment['parent_id'])) {
            $new_comment['parent_id'] = $parent_id;
        }

        // Same path as admin notifications (DB row + role FCM) so the app pop fires.
        try {
            $reqStmt = $conn->prepare("
                SELECT tr.user_id AS poster_user_id
                FROM tenant_requests tr
                WHERE tr.id = ?
                LIMIT 1
            ");
            $reqStmt->execute([$request_id]);
            $posterUserId = (int) ($reqStmt->fetchColumn() ?: 0);

            $notifyUserIds = [];
            if ($parent_id > 0) {
                try {
                    $parentOwner = $conn->prepare("SELECT user_id FROM tenant_request_comments WHERE id = ? LIMIT 1");
                    $parentOwner->execute([$parent_id]);
                    $parentUid = (int) ($parentOwner->fetchColumn() ?: 0);
                    if ($parentUid > 0) {
                        $notifyUserIds[] = $parentUid;
                    }
                } catch (Throwable $e) {
                }
            }
            if ($posterUserId > 0) {
                $notifyUserIds[] = $posterUserId;
            }

            $selfId = (int) $user['id'];
            $notifyUserIds = array_values(array_unique(array_filter(
                $notifyUserIds,
                function ($id) use ($selfId) {
                    return (int) $id > 0 && (int) $id !== $selfId;
                }
            )));

            $responderName = trim((string) ($new_comment['name'] ?? 'Someone'));
            $responderRole = trim((string) ($new_comment['role'] ?? ''));
            if ($responderRole === 'dealer') {
                $responderName .= ' (Dealer)';
            }
            if ($responderName === '') {
                $responderName = 'Someone';
            }

            $snippet = trim((string) $comment);
            if (strlen($snippet) > 80) {
                $snippet = substr($snippet, 0, 77) . '...';
            }

            // WhatsApp-style copy in the same notification shape admin uses.
            $pushTitle = $responderName;
            if ($parent_id > 0) {
                $pushBody = 'replied to your message';
            } else {
                $pushBody = 'commented on a house request';
            }
            if ($snippet !== '') {
                $pushBody .= ': ' . $snippet;
            }

            $pushResult = ['sent' => 0, 'failed' => 0, 'tokens' => 0];
            $notificationId = 0;

            try {
                $conn->exec("ALTER TABLE notifications ADD COLUMN request_id INT NULL DEFAULT NULL");
            } catch (Throwable $e) {
            }
            try {
                $conn->exec("ALTER TABLE notifications ADD COLUMN target_user_id INT NULL DEFAULT NULL");
            } catch (Throwable $e) {
            }

            // Mirror admin create: public notification row (target_role=all, no private lock)
            // so Flutter's existing poll + FCM path shows the pop.
            try {
                $notifStmt = $conn->prepare("
                    INSERT INTO notifications (title, message, type, target_role, is_active, created_by, request_id)
                    VALUES (?, ?, 'info', 'all', 1, ?, ?)
                ");
                $notifStmt->execute([
                    $pushTitle,
                    $pushBody,
                    $user['id'],
                    (int) $request_id,
                ]);
                $notificationId = (int) $conn->lastInsertId();
            } catch (Throwable $e) {
                try {
                    $notifStmt = $conn->prepare("
                        INSERT INTO notifications (title, message, type, target_role, is_active, created_by)
                        VALUES (?, ?, 'info', 'all', 1, ?)
                    ");
                    $notifStmt->execute([
                        $pushTitle,
                        $pushBody,
                        $user['id'],
                    ]);
                    $notificationId = (int) $conn->lastInsertId();
                } catch (Throwable $e2) {
                    error_log('House hunt reply notification insert failed: ' . $e2->getMessage());
                }
            }

            @set_time_limit(120);
            @ignore_user_abort(true);

            $firebasePushFile = dirname(__DIR__) . '/notifications/firebase_push.php';
            if (is_file($firebasePushFile)) {
                require_once $firebasePushFile;

                // Exact same payload keys admin uses (plus house-request extras).
                $pushPayload = [
                    'id' => (string) $notificationId,
                    'notification_id' => (string) $notificationId,
                    'title' => $pushTitle,
                    'body' => $pushBody,
                    'message' => $pushBody,
                    'type' => 'info',
                    'target_role' => 'all',
                    'source' => 'house_hunt_reply',
                    'request_id' => (string) $request_id,
                    'comment_id' => (string) $new_id,
                    'parent_comment_id' => (string) ($parent_id > 0 ? $parent_id : ''),
                    'poster_user_id' => (string) $posterUserId,
                    'click_action' => 'FLUTTER_NOTIFICATION_CLICK',
                    'route' => '/tenant-requests',
                ];

                // Prefer targeted push to parent/owner (like admin private reply),
                // then fall back to role broadcast (like admin broadcast) so the pop still fires.
                if ($notifyUserIds !== [] && function_exists('sendFirebaseNotificationToUserIds')) {
                    $pushResult = sendFirebaseNotificationToUserIds(
                        $conn,
                        $notifyUserIds,
                        $pushTitle,
                        $pushBody,
                        $pushPayload
                    );
                }

                $sent = (int) ($pushResult['sent'] ?? 0);
                if ($sent < 1 && function_exists('sendFirebaseNotificationToRole')) {
                    $pushResult = sendFirebaseNotificationToRole(
                        $conn,
                        'all',
                        $pushTitle,
                        $pushBody,
                        $pushPayload
                    );
                } elseif ($sent < 1 && function_exists('sendFirebaseNotificationEnsuringUsers')) {
                    $pushResult = sendFirebaseNotificationEnsuringUsers(
                        $conn,
                        'all',
                        $notifyUserIds,
                        $pushTitle,
                        $pushBody,
                        $pushPayload
                    );
                } elseif ($sent < 1 && function_exists('houserentSendHouseHuntPush')) {
                    $pushResult = houserentSendHouseHuntPush(
                        $conn,
                        $notifyUserIds,
                        $pushTitle,
                        $pushBody,
                        $pushPayload
                    );
                }
            } else {
                error_log('House hunt reply: firebase_push.php missing');
            }

            $new_comment['notify_user_ids'] = $notifyUserIds;
            $new_comment['notification_id'] = $notificationId;
            $new_comment['push'] = $pushResult;
            $new_comment['request_owner_id'] = $posterUserId;
        } catch (Throwable $pushError) {
            error_log('House hunt reply FCM push failed: ' . $pushError->getMessage());
        }

        try {
            hr_api_cache_clear('treq');
        } catch (Throwable $e) {
        }

        json_response(['status' => 'success', 'data' => $new_comment]);
    } catch (Throwable $e) {
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} elseif ($action === 'edit_comment') {
    $user = hr_treq_require_auth();
    $comment_id = (int) ($_POST['comment_id'] ?? 0);
    $comment = trim((string) ($_POST['comment'] ?? ''));

    if ($comment_id < 1 || $comment === '') {
        json_response(['status' => 'error', 'message' => 'comment_id and comment are required'], 400);
    }
    if (strlen($comment) > 2000) {
        json_response(['status' => 'error', 'message' => 'Comment is too long'], 400);
    }

    try {
        $own = $conn->prepare("SELECT id, user_id, request_id, parent_id FROM tenant_request_comments WHERE id = ? LIMIT 1");
        $own->execute([$comment_id]);
        $row = $own->fetch(PDO::FETCH_ASSOC);
        if (!$row) {
            json_response(['status' => 'error', 'message' => 'Comment not found'], 404);
        }
        if ((int) $row['user_id'] !== (int) $user['id']) {
            json_response(['status' => 'error', 'message' => 'You can only edit your own comment'], 403);
        }

        try {
            $conn->exec("ALTER TABLE tenant_request_comments ADD COLUMN updated_at TIMESTAMP NULL DEFAULT NULL");
        } catch (Throwable $e) {
        }

        try {
            $upd = $conn->prepare("UPDATE tenant_request_comments SET comment = ?, updated_at = NOW() WHERE id = ? AND user_id = ?");
            $upd->execute([$comment, $comment_id, $user['id']]);
        } catch (Throwable $e) {
            $upd = $conn->prepare("UPDATE tenant_request_comments SET comment = ? WHERE id = ? AND user_id = ?");
            $upd->execute([$comment, $comment_id, $user['id']]);
        }

        $fetch = $conn->prepare("
            SELECT c.*, u.name, u.role
            FROM tenant_request_comments c
            JOIN users u ON c.user_id = u.id
            WHERE c.id = ?
            LIMIT 1
        ");
        $fetch->execute([$comment_id]);
        $updated = $fetch->fetch(PDO::FETCH_ASSOC);
        if (!is_array($updated)) {
            $updated = [
                'id' => $comment_id,
                'user_id' => $user['id'],
                'request_id' => $row['request_id'],
                'parent_id' => $row['parent_id'],
                'comment' => $comment,
                'name' => 'You',
                'role' => $user['role'] ?? 'user',
            ];
        }

        try {
            hr_api_cache_clear('treq');
        } catch (Throwable $e) {
        }

        json_response(['status' => 'success', 'data' => $updated]);
    } catch (Throwable $e) {
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} elseif ($action === 'delete_comment') {
    $user = hr_treq_require_auth();
    $comment_id = (int) ($_POST['comment_id'] ?? 0);
    if ($comment_id < 1) {
        json_response(['status' => 'error', 'message' => 'comment_id is required'], 400);
    }

    try {
        $own = $conn->prepare("SELECT id, user_id, request_id FROM tenant_request_comments WHERE id = ? LIMIT 1");
        $own->execute([$comment_id]);
        $row = $own->fetch(PDO::FETCH_ASSOC);
        if (!$row) {
            json_response(['status' => 'error', 'message' => 'Comment not found'], 404);
        }
        if ((int) $row['user_id'] !== (int) $user['id']) {
            json_response(['status' => 'error', 'message' => 'You can only delete your own comment'], 403);
        }

        // Delete nested replies first (best-effort if parent_id exists).
        try {
            $delKids = $conn->prepare("DELETE FROM tenant_request_comments WHERE parent_id = ?");
            $delKids->execute([$comment_id]);
        } catch (Throwable $e) {
        }

        $del = $conn->prepare("DELETE FROM tenant_request_comments WHERE id = ? AND user_id = ?");
        $del->execute([$comment_id, $user['id']]);

        try {
            hr_api_cache_clear('treq');
        } catch (Throwable $e) {
        }

        json_response([
            'status' => 'success',
            'message' => 'Comment deleted',
            'data' => [
                'id' => $comment_id,
                'request_id' => (int) $row['request_id'],
            ],
        ]);
    } catch (Throwable $e) {
        json_response(['status' => 'error', 'message' => $e->getMessage()], 500);
    }
} else {
    json_response(['status' => 'error', 'message' => 'Invalid action']);
}

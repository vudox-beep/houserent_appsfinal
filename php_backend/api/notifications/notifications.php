<?php
// Soft-load CORS so a missing helper never blank-500s notifications.
$hrCors = __DIR__ . '/../includes/hr_cors.php';
if (is_file($hrCors)) {
    require_once $hrCors;
}
if (function_exists('hr_apply_cors')) {
    hr_apply_cors();
} else {
    header('Access-Control-Allow-Origin: *');
    header('Access-Control-Allow-Methods: POST, GET, OPTIONS');
    header('Access-Control-Allow-Headers: Content-Type, Authorization');
    if (strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? '')) === 'OPTIONS') {
        http_response_code(204);
        exit();
    }
}
// notifications.php - Upload to: php_backend/api/notifications/notifications.php
header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: POST, GET, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit();
}
require_once '../db.php';

$input = json_decode(file_get_contents('php://input'), true) ?? [];
// Also support form data
if (empty($input)) {
    $input = $_POST;
}
$action = $input['action'] ?? $_GET['action'] ?? '';
$user_id = intval($input['user_id'] ?? 0);
$role    = $input['role'] ?? 'user';

try {
    // Website/admin API: keep database notifications and also send Firebase.
    // Protected: only verified admins (JWT role=admin) or trusted server secret may broadcast notifications.
    if (
        in_array($action, ['send_notification', 'create_notification', 'notify'], true) ||
        ($action === '' && (!empty($input['message']) || !empty($input['body'])))
    ) {
        $authorizedAdmin = false;
        if (is_file(__DIR__ . '/../auth.php')) {
            require_once __DIR__ . '/../auth.php';
            if (function_exists('verifyToken')) {
                $authUser = verifyToken();
                if (is_array($authUser) && strtolower((string) ($authUser['role'] ?? '')) === 'admin') {
                    $authorizedAdmin = true;
                    $user_id = (int) ($authUser['id'] ?? 0);
                }
            }
        }
        if (!$authorizedAdmin && defined('NOTIFICATION_API_SECRET') && trim((string) NOTIFICATION_API_SECRET) !== '') {
            $hdrSecret = trim((string) ($_SERVER['HTTP_X_INTERNAL_SECRET'] ?? ''));
            if ($hdrSecret !== '' && hash_equals((string) NOTIFICATION_API_SECRET, $hdrSecret)) {
                $authorizedAdmin = true;
            }
        }
        if (!$authorizedAdmin) {
            http_response_code(403);
            echo json_encode(['status' => 'error', 'message' => 'Admin authorization required']);
            exit();
        }
        $title = trim((string)($input['title'] ?? 'HouseRent notification'));
        $message = trim((string)($input['message'] ?? $input['body'] ?? ''));
        $type = strtolower(trim((string)($input['type'] ?? 'info')));
        $targetRole = strtolower(trim((string)($input['target_role'] ?? 'all')));
        $createdBy = intval($input['created_by'] ?? $user_id);

        if ($message === '') {
            echo json_encode(['status' => 'error', 'message' => 'message is required']);
            exit();
        }
        if ($title === '') {
            $title = 'HouseRent notification';
        }
        if (!in_array($type, ['info', 'warning', 'danger', 'success'], true)) {
            $type = 'info';
        }
        if (!in_array($targetRole, ['all', 'dealer', 'user'], true)) {
            $targetRole = 'all';
        }

        $stmt = $conn->prepare("
            INSERT INTO notifications (title, message, type, target_role, is_active, created_by)
            VALUES (?, ?, ?, ?, 1, ?)
        ");
        $stmt->execute([
            $title,
            $message,
            $type,
            $targetRole,
            $createdBy > 0 ? $createdBy : null,
        ]);
        $notificationId = intval($conn->lastInsertId());

        $push = ['sent' => 0, 'failed' => 0, 'error' => null];
        try {
            $firebasePushFile = __DIR__ . '/firebase_push.php';
            if (!is_file($firebasePushFile)) {
                throw new RuntimeException('Firebase push helper is missing.');
            }
            require_once $firebasePushFile;

            $push = sendFirebaseNotificationToRole($conn, $targetRole, $title, $message, [
                'id' => (string)$notificationId,
                'notification_id' => (string)$notificationId,
                'title' => $title,
                'body' => $message,
                'message' => $message,
                'type' => $type,
                'target_role' => $targetRole,
            ]);
        } catch (Throwable $pushError) {
            $push['error'] = $pushError->getMessage();
            error_log('Firebase push setup failed: ' . $pushError->getMessage());
        }

        echo json_encode([
            'status' => 'success',
            'message' => 'Notification created',
            'notification_id' => $notificationId,
            'push' => $push,
        ]);
        exit();
    }

    // Flutter mobile app: save/update the Firebase token for this installation.
    if ($action === 'register_device') {
        if (!$user_id || empty($role)) {
            echo json_encode(['status' => 'error', 'message' => 'user_id and role are required']);
            exit();
        }

        $fcm_token = trim((string)($input['fcm_token'] ?? ''));
        $platform = strtolower(trim((string)($input['platform'] ?? 'android')));

        if ($fcm_token === '') {
            echo json_encode(['status' => 'error', 'message' => 'fcm_token required']);
            exit();
        }

        if (!in_array($platform, ['android', 'ios', 'web'], true)) {
            $platform = 'android';
        }

        $stmt = $conn->prepare("
            INSERT INTO user_device_tokens (user_id, fcm_token, platform, updated_at)
            VALUES (?, ?, ?, NOW())
            ON DUPLICATE KEY UPDATE
                user_id = VALUES(user_id),
                platform = VALUES(platform),
                updated_at = NOW()
        ");
        $stmt->execute([$user_id, $fcm_token, $platform]);
        echo json_encode(['status' => 'success', 'message' => 'Device registered']);

    // Flutter mobile app: stop pushes to this installation after logout.
    } elseif ($action === 'unregister_device') {
        if (!$user_id || empty($role)) {
            echo json_encode(['status' => 'error', 'message' => 'user_id and role are required']);
            exit();
        }

        $fcm_token = trim((string)($input['fcm_token'] ?? ''));

        if ($fcm_token === '') {
            echo json_encode(['status' => 'error', 'message' => 'fcm_token required']);
            exit();
        }

        $stmt = $conn->prepare("
            DELETE FROM user_device_tokens
            WHERE user_id = ? AND fcm_token = ?
        ");
        $stmt->execute([$user_id, $fcm_token]);
        echo json_encode(['status' => 'success', 'message' => 'Device removed']);

    // Get notifications for this role (all + role-specific), that are active
    } elseif ($action === 'get_notifications') {
        if (empty($role)) {
            echo json_encode(['status' => 'error', 'message' => 'role is required']);
            exit();
        }

        // Private (per-user) notifications support
        try {
            $conn->exec("ALTER TABLE notifications ADD COLUMN target_user_id INT NULL DEFAULT NULL");
        } catch (Throwable $e) {
        }
        try {
            $conn->exec(
                "CREATE TABLE IF NOT EXISTS notification_comments (
                    id INT AUTO_INCREMENT PRIMARY KEY,
                    notification_id INT NOT NULL,
                    user_id INT NOT NULL,
                    parent_id INT NULL DEFAULT NULL,
                    comment TEXT NOT NULL,
                    is_admin TINYINT(1) NOT NULL DEFAULT 0,
                    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    INDEX idx_nc_notification (notification_id, created_at),
                    INDEX idx_nc_parent (parent_id)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4"
            );
        } catch (Throwable $e) {
        }

        $roleNorm = strtolower(trim((string) $role));
        if ($roleNorm === 'tenant') {
            $roleNorm = 'user';
        }

        $notifications = [];
        try {
            // target_user_id set → only that user sees it
            // target_user_id NULL → broadcast by role as before
            $stmt = $conn->prepare("
                SELECT
                    n.id,
                    n.title,
                    n.message,
                    n.type,
                    n.target_role,
                    n.created_at,
                    CASE WHEN nr.id IS NOT NULL THEN 1 ELSE 0 END AS is_read,
                    (
                        SELECT COUNT(*)
                        FROM notification_comments nc
                        WHERE nc.notification_id = n.id
                    ) AS comment_count
                FROM notifications n
                LEFT JOIN notification_reads nr ON nr.notification_id = n.id AND nr.user_id = ?
                WHERE n.is_active = 1
                  AND (
                        n.target_user_id = ?
                     OR (
                            n.target_user_id IS NULL
                        AND (n.target_role = 'all' OR n.target_role = ?)
                     )
                  )
                ORDER BY n.created_at DESC
                LIMIT 200
            ");
            $stmt->execute([$user_id, $user_id, $roleNorm]);
            $notifications = $stmt->fetchAll(PDO::FETCH_ASSOC);
        } catch (Throwable $e) {
            try {
                // Fallback if comments / target_user_id columns are missing.
                $stmt = $conn->prepare("
                    SELECT
                        n.id,
                        n.title,
                        n.message,
                        n.type,
                        n.target_role,
                        n.created_at,
                        CASE WHEN nr.id IS NOT NULL THEN 1 ELSE 0 END AS is_read,
                        0 AS comment_count
                    FROM notifications n
                    LEFT JOIN notification_reads nr ON nr.notification_id = n.id AND nr.user_id = ?
                    WHERE n.is_active = 1
                      AND (n.target_role = 'all' OR n.target_role = ?)
                    ORDER BY n.created_at DESC
                    LIMIT 200
                ");
                $stmt->execute([$user_id, $roleNorm]);
                $notifications = $stmt->fetchAll(PDO::FETCH_ASSOC);
            } catch (Throwable $e2) {
                $notifications = [];
            }
        }
        $unreadCount = 0;
        foreach ($notifications as $n) {
            if ((int) ($n['is_read'] ?? 0) === 0) {
                $unreadCount++;
            }
        }
        echo json_encode([
            'status' => 'success',
            'data'   => $notifications,
            'unread_count' => $unreadCount,
        ]);
    } elseif ($action === 'mark_read') {
        if (!$user_id || empty($role)) {
            echo json_encode(['status' => 'error', 'message' => 'user_id and role are required']);
            exit();
        }

        $notification_id = intval($input['notification_id'] ?? 0);
        if (!$notification_id) {
            echo json_encode(['status' => 'error', 'message' => 'notification_id required']);
            exit();
        }
        // Insert ignore to avoid duplicate
        $stmt = $conn->prepare("
            INSERT IGNORE INTO notification_reads (notification_id, user_id)
            VALUES (?, ?)
        ");
        $stmt->execute([$notification_id, $user_id]);
        echo json_encode(['status' => 'success', 'message' => 'Marked as read']);
    } elseif ($action === 'mark_all_read') {
        if (!$user_id || empty($role)) {
            echo json_encode(['status' => 'error', 'message' => 'user_id and role are required']);
            exit();
        }

        // Get all unread notification IDs for this user/role
        try {
            $conn->exec("ALTER TABLE notifications ADD COLUMN target_user_id INT NULL DEFAULT NULL");
        } catch (Throwable $e) {
        }
        $roleNorm = strtolower(trim((string) $role));
        if ($roleNorm === 'tenant') {
            $roleNorm = 'user';
        }
        $stmt = $conn->prepare("
            SELECT n.id FROM notifications n
            LEFT JOIN notification_reads nr ON nr.notification_id = n.id AND nr.user_id = ?
            WHERE n.is_active = 1
              AND (
                    n.target_user_id = ?
                 OR (
                        n.target_user_id IS NULL
                    AND (n.target_role = 'all' OR n.target_role = ?)
                 )
              )
              AND nr.id IS NULL
        ");
        $stmt->execute([$user_id, $user_id, $roleNorm]);
        $unread = $stmt->fetchAll(PDO::FETCH_ASSOC);
        $insertStmt = $conn->prepare("INSERT IGNORE INTO notification_reads (notification_id, user_id) VALUES (?, ?)");
        foreach ($unread as $notif) {
            $insertStmt->execute([$notif['id'], $user_id]);
        }
        echo json_encode(['status' => 'success', 'message' => 'All marked as read']);
    } elseif ($action === 'get_comments') {
        $notification_id = intval($input['notification_id'] ?? $_GET['notification_id'] ?? 0);
        if ($notification_id <= 0) {
            echo json_encode(['status' => 'error', 'message' => 'notification_id is required']);
            exit();
        }

        try {
            $conn->exec(
                "CREATE TABLE IF NOT EXISTS notification_comments (
                    id INT AUTO_INCREMENT PRIMARY KEY,
                    notification_id INT NOT NULL,
                    user_id INT NOT NULL,
                    parent_id INT NULL DEFAULT NULL,
                    comment TEXT NOT NULL,
                    is_admin TINYINT(1) NOT NULL DEFAULT 0,
                    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    INDEX idx_nc_notification (notification_id, created_at),
                    INDEX idx_nc_parent (parent_id)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4"
            );
        } catch (Throwable $e) {
        }

        $stmt = $conn->prepare("
            SELECT
                c.id,
                c.notification_id,
                c.user_id,
                c.parent_id,
                c.comment,
                c.is_admin,
                c.created_at,
                u.name,
                u.role
            FROM notification_comments c
            LEFT JOIN users u ON u.id = c.user_id
            WHERE c.notification_id = ?
            ORDER BY c.created_at ASC
        ");
        $stmt->execute([$notification_id]);
        $comments = $stmt->fetchAll(PDO::FETCH_ASSOC);
        echo json_encode(['status' => 'success', 'data' => $comments]);
    } elseif ($action === 'add_comment') {
        $notification_id = intval($input['notification_id'] ?? 0);
        $comment = trim((string)($input['comment'] ?? ''));
        $parent_id = intval($input['parent_id'] ?? 0);

        if (!$user_id || $notification_id <= 0 || $comment === '') {
            echo json_encode(['status' => 'error', 'message' => 'user_id, notification_id and comment are required']);
            exit();
        }

        try {
            $conn->exec(
                "CREATE TABLE IF NOT EXISTS notification_comments (
                    id INT AUTO_INCREMENT PRIMARY KEY,
                    notification_id INT NOT NULL,
                    user_id INT NOT NULL,
                    parent_id INT NULL DEFAULT NULL,
                    comment TEXT NOT NULL,
                    is_admin TINYINT(1) NOT NULL DEFAULT 0,
                    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    INDEX idx_nc_notification (notification_id, created_at),
                    INDEX idx_nc_parent (parent_id)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4"
            );
        } catch (Throwable $e) {
        }

        // Ensure notification exists / is visible-ish
        $check = $conn->prepare("SELECT id, title FROM notifications WHERE id = ? AND is_active = 1 LIMIT 1");
        $check->execute([$notification_id]);
        $notif = $check->fetch(PDO::FETCH_ASSOC);
        if (!$notif) {
            echo json_encode(['status' => 'error', 'message' => 'Notification not found']);
            exit();
        }

        $roleNorm = strtolower(trim((string) $role));
        $isAdmin = ($roleNorm === 'admin') ? 1 : 0;

        $stmt = $conn->prepare("
            INSERT INTO notification_comments (notification_id, user_id, parent_id, comment, is_admin)
            VALUES (?, ?, ?, ?, ?)
        ");
        $stmt->execute([
            $notification_id,
            $user_id,
            $parent_id > 0 ? $parent_id : null,
            $comment,
            $isAdmin,
        ]);
        $commentId = (int) $conn->lastInsertId();

        $out = $conn->prepare("
            SELECT c.id, c.notification_id, c.user_id, c.parent_id, c.comment, c.is_admin, c.created_at, u.name, u.role
            FROM notification_comments c
            LEFT JOIN users u ON u.id = c.user_id
            WHERE c.id = ?
            LIMIT 1
        ");
        $out->execute([$commentId]);
        $row = $out->fetch(PDO::FETCH_ASSOC);

        // Push like House Hunt comments: create notification + FCM so others see it in-app.
        $push = ['sent' => 0, 'failed' => 0, 'tokens' => 0, 'error' => null];
        try {
            $commenterName = trim((string) ($row['name'] ?? 'Someone'));
            $snippet = $comment;
            if (strlen($snippet) > 120) {
                $snippet = substr($snippet, 0, 117) . '...';
            }

            $parentTitle = (string) ($notif['title'] ?? 'notification');
            $pushTitle = $isAdmin ? ('Admin comment: ' . $parentTitle) : ('New comment: ' . $parentTitle);
            $pushBody = $commenterName . ': ' . $snippet;

            // Who to notify:
            // - reply to a comment → that user
            // - otherwise → original notification audience / creator
            $notifyUserIds = [];
            if ($parent_id > 0) {
                $p = $conn->prepare('SELECT user_id FROM notification_comments WHERE id = ? LIMIT 1');
                $p->execute([$parent_id]);
                $pid = (int) ($p->fetchColumn() ?: 0);
                if ($pid > 0 && $pid !== $user_id) {
                    $notifyUserIds[] = $pid;
                }
            }

            $meta = $conn->prepare('SELECT created_by, target_role, target_user_id FROM notifications WHERE id = ? LIMIT 1');
            $meta->execute([$notification_id]);
            $metaRow = $meta->fetch(PDO::FETCH_ASSOC) ?: [];
            $createdBy = (int) ($metaRow['created_by'] ?? 0);
            $targetUser = (int) ($metaRow['target_user_id'] ?? 0);
            $targetRole = strtolower((string) ($metaRow['target_role'] ?? 'all'));
            if ($createdBy > 0 && $createdBy !== $user_id) {
                $notifyUserIds[] = $createdBy;
            }
            if ($targetUser > 0 && $targetUser !== $user_id) {
                $notifyUserIds[] = $targetUser;
            }
            $notifyUserIds = array_values(array_unique(array_filter($notifyUserIds)));

            try {
                $conn->exec("ALTER TABLE notifications ADD COLUMN target_user_id INT NULL DEFAULT NULL");
            } catch (Throwable $e) {
            }
            try {
                $conn->exec("ALTER TABLE notifications ADD COLUMN parent_id INT NULL DEFAULT NULL");
            } catch (Throwable $e) {
            }

            $firebasePushFile = __DIR__ . '/firebase_push.php';
            if (is_file($firebasePushFile)) {
                require_once $firebasePushFile;
            }

            if (!empty($notifyUserIds)) {
                foreach ($notifyUserIds as $uid) {
                    $insN = $conn->prepare("
                        INSERT INTO notifications
                            (title, message, type, target_role, is_active, created_by, target_user_id, parent_id)
                        VALUES (?, ?, 'info', 'user', 1, ?, ?, ?)
                    ");
                    $insN->execute([$pushTitle, $pushBody, $user_id, $uid, $notification_id]);
                    $newId = (int) $conn->lastInsertId();
                    if (function_exists('sendFirebaseNotificationToUserIds')) {
                        $one = sendFirebaseNotificationToUserIds($conn, [$uid], $pushTitle, $pushBody, [
                            'id' => (string) $newId,
                            'notification_id' => (string) $newId,
                            'type' => 'info',
                            'source' => 'notification_comment',
                            'parent_notification_id' => (string) $notification_id,
                            'comment' => '1',
                        ]);
                        $push['sent'] += (int) ($one['sent'] ?? 0);
                        $push['failed'] += (int) ($one['failed'] ?? 0);
                        $push['tokens'] += (int) ($one['tokens'] ?? 0);
                        if (!empty($one['error'])) {
                            $push['error'] = $one['error'];
                        }
                    }
                }
            } elseif (function_exists('sendFirebaseNotificationToRole')) {
                // Broadcast to same audience as original notification.
                if (!in_array($targetRole, ['all', 'dealer', 'user', 'agent', 'company'], true)) {
                    $targetRole = 'all';
                }
                $insN = $conn->prepare("
                    INSERT INTO notifications
                        (title, message, type, target_role, is_active, created_by, parent_id)
                    VALUES (?, ?, 'info', ?, 1, ?, ?)
                ");
                $insN->execute([$pushTitle, $pushBody, $targetRole, $user_id, $notification_id]);
                $newId = (int) $conn->lastInsertId();
                $push = sendFirebaseNotificationToRole($conn, $targetRole, $pushTitle, $pushBody, [
                    'id' => (string) $newId,
                    'notification_id' => (string) $newId,
                    'type' => 'info',
                    'source' => 'notification_comment',
                    'parent_notification_id' => (string) $notification_id,
                    'comment' => '1',
                ]);
            }
        } catch (Throwable $pushError) {
            $push['error'] = $pushError->getMessage();
            error_log('notification comment push failed: ' . $pushError->getMessage());
        }

        echo json_encode([
            'status' => 'success',
            'message' => 'Comment added',
            'data' => $row,
            'push' => $push,
        ]);
    } else {
        echo json_encode(['status' => 'error', 'message' => 'Unknown action']);
    }
} catch (Throwable $e) {
    echo json_encode(['status' => 'error', 'message' => $e->getMessage()]);
}
?>

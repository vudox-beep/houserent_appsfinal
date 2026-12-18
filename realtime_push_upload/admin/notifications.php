<?php
require_once '../config/config.php';

if (session_status() === PHP_SESSION_NONE) {
    session_start();
}

if (!isset($_SESSION['user_id']) || ($_SESSION['user_role'] ?? '') !== 'admin') {
    header('Location: ../login.php');
    exit();
}

function h($value): string
{
    return htmlspecialchars((string) $value, ENT_QUOTES, 'UTF-8');
}

function adminNotifAppendMeta(string $message, string $price = '', string $location = ''): string
{
    $bits = [];
    if ($location !== '') {
        $bits[] = 'Location: ' . $location;
    }
    if ($price !== '') {
        $bits[] = 'Price: ' . $price;
    }
    if ($bits === []) {
        return $message;
    }
    return rtrim($message) . "\n\n" . implode("\n", $bits);
}

function adminNotifExtractMeta(array $row): array
{
    $price = trim((string) ($row['price'] ?? ''));
    $location = trim((string) ($row['location'] ?? ''));
    $message = (string) ($row['message'] ?? '');

    if ($location === '' && preg_match('/^\s*Location:\s*(.+)$/mi', $message, $m)) {
        $location = trim($m[1]);
    }
    if ($price === '' && preg_match('/^\s*(?:Price|Budget):\s*(.+)$/mi', $message, $m)) {
        $price = trim($m[1]);
    }
    // House-hunt style: " · Lusaka" / budget fragments already in body.
    if ($location === '' && preg_match('/\s[·•]\s*([A-Za-z][A-Za-z0-9 \-\/,]{2,80})(?:\s[·•]|$)/u', $message, $m)) {
        $maybe = trim($m[1]);
        if (stripos($maybe, 're:') !== 0 && strlen($maybe) < 80) {
            $location = $maybe;
        }
    }

    return ['price' => $price, 'location' => $location];
}

function adminNotifPdo(): PDO
{
    $pdo = new PDO(
        'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
        DB_USER,
        DB_PASS,
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_TIMEOUT => 30,
        ]
    );
    try {
        $pdo->exec('SET SESSION wait_timeout = 600');
        $pdo->exec('SET SESSION interactive_timeout = 600');
    } catch (Throwable $e) {
        // Host may disallow session timeout changes.
    }
    return $pdo;
}

function adminNotifAlive(PDO &$pdo): void
{
    try {
        $pdo->query('SELECT 1');
    } catch (Throwable $e) {
        $pdo = adminNotifPdo();
    }
}

function adminNotifEnsureSchema(PDO $pdo): void
{
    static $done = false;
    if ($done) {
        return;
    }
    $done = true;

    $needed = [
        'target_user_id' => "ALTER TABLE notifications ADD COLUMN target_user_id INT NULL DEFAULT NULL",
        'parent_id' => "ALTER TABLE notifications ADD COLUMN parent_id INT NULL DEFAULT NULL",
        'push_sent' => "ALTER TABLE notifications ADD COLUMN push_sent INT NOT NULL DEFAULT 0",
        'push_failed' => "ALTER TABLE notifications ADD COLUMN push_failed INT NOT NULL DEFAULT 0",
        'push_tokens' => "ALTER TABLE notifications ADD COLUMN push_tokens INT NOT NULL DEFAULT 0",
        'push_error' => "ALTER TABLE notifications ADD COLUMN push_error VARCHAR(500) NULL DEFAULT NULL",
        'price' => "ALTER TABLE notifications ADD COLUMN price VARCHAR(100) NULL DEFAULT NULL",
        'location' => "ALTER TABLE notifications ADD COLUMN location VARCHAR(255) NULL DEFAULT NULL",
        'request_id' => "ALTER TABLE notifications ADD COLUMN request_id INT NULL DEFAULT NULL",
    ];

    try {
        $cols = $pdo->query('SHOW COLUMNS FROM notifications')->fetchAll(PDO::FETCH_COLUMN, 0);
        $have = array_flip(array_map('strtolower', $cols ?: []));
        foreach ($needed as $col => $sql) {
            if (!isset($have[strtolower($col)])) {
                try {
                    $pdo->exec($sql);
                } catch (Throwable $e) {
                    // Race / already added.
                }
            }
        }
        try {
            $pdo->exec("ALTER TABLE notifications MODIFY COLUMN target_role ENUM('all','dealer','user','agent','company') DEFAULT 'all'");
        } catch (Throwable $e) {
            // Enum already extended.
        }
    } catch (Throwable $e) {
        // Ignore schema probe failures; page can still run with base columns.
    }

    try {
        $pdo->exec(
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
        // Table creation may be restricted on some hosts.
    }
}

function adminNotifPush(PDO &$pdo, string $target, string $title, string $message, array $extra, ?int $targetUserId = null): array
{
    $push = ['sent' => 0, 'failed' => 0, 'tokens' => 0, 'error' => null];
    $siteRoot = dirname(__DIR__);
    $candidates = [
        $siteRoot . '/php_backend/api/notifications/firebase_push.php',
        dirname($siteRoot) . '/php_backend/api/notifications/firebase_push.php',
        __DIR__ . '/../../php_backend/api/notifications/firebase_push.php',
        $siteRoot . '/api/notifications/firebase_push.php',
    ];
    $firebasePush = '';
    foreach ($candidates as $candidate) {
        if (is_file($candidate)) {
            $firebasePush = $candidate;
            break;
        }
    }
    if ($firebasePush === '') {
        $push['error'] = 'Firebase push helper was not found on this server.';
        return $push;
    }

    require_once $firebasePush;

    // Avoid PHP killing the request mid-broadcast on shared hosting.
    @set_time_limit(180);
    @ignore_user_abort(true);

    try {
        adminNotifAlive($pdo);
        if ($targetUserId && function_exists('sendFirebaseNotificationToUserIds')) {
            $push = sendFirebaseNotificationToUserIds(
                $pdo,
                [$targetUserId],
                $title,
                $message,
                $extra
            );
        } elseif (function_exists('sendFirebaseNotificationToRole')) {
            $push = sendFirebaseNotificationToRole($pdo, $target, $title, $message, $extra);
        } else {
            $push['error'] = 'Push send function missing.';
        }
    } catch (Throwable $e) {
        $push['error'] = $e->getMessage();
    }

    // Firebase can take long enough that MySQL closes the idle connection.
    adminNotifAlive($pdo);
    return is_array($push) ? $push : ['sent' => 0, 'failed' => 0, 'tokens' => 0, 'error' => 'Unexpected push result'];
}

function adminNotifSavePushResult(PDO &$pdo, int $id, array $push): void
{
    $params = [
        (int) ($push['sent'] ?? 0),
        (int) ($push['failed'] ?? 0),
        (int) ($push['tokens'] ?? 0),
        !empty($push['error']) ? substr((string) $push['error'], 0, 500) : null,
        $id,
    ];
    $sql = 'UPDATE notifications
               SET push_sent = ?, push_failed = ?, push_tokens = ?, push_error = ?
             WHERE id = ?';

    for ($attempt = 1; $attempt <= 2; $attempt++) {
        try {
            adminNotifAlive($pdo);
            $stmt = $pdo->prepare($sql);
            $stmt->execute($params);
            return;
        } catch (Throwable $e) {
            $msg = strtolower($e->getMessage());
            $gone = (strpos($msg, 'server has gone away') !== false)
                || (strpos($msg, '2006') !== false)
                || (strpos($msg, '2013') !== false)
                || (strpos($msg, 'lost connection') !== false);
            if ($gone && $attempt === 1) {
                $pdo = adminNotifPdo();
                continue;
            }
            // Notification already saved; do not hard-fail the page on result update.
            error_log('adminNotifSavePushResult: ' . $e->getMessage());
            return;
        }
    }
}

$pdo = adminNotifPdo();
adminNotifEnsureSchema($pdo);

$success = '';
$error = '';
$viewId = (int) ($_GET['view'] ?? 0);

if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['action'])) {
    $action = (string) $_POST['action'];

    if ($action === 'create' || $action === 'reply') {
        $title = trim((string) ($_POST['title'] ?? ''));
        $message = trim((string) ($_POST['message'] ?? ''));
        $type = strtolower(trim((string) ($_POST['type'] ?? 'info')));
        $target = strtolower(trim((string) ($_POST['target_role'] ?? 'all')));
        $parentId = (int) ($_POST['parent_id'] ?? 0);
        $targetUserId = (int) ($_POST['target_user_id'] ?? 0);
        $replyEmail = trim((string) ($_POST['reply_email'] ?? ''));
        $price = trim((string) ($_POST['price'] ?? ''));
        $location = trim((string) ($_POST['location'] ?? ''));

        if (!in_array($type, ['info', 'success', 'warning', 'danger'], true)) {
            $type = 'info';
        }
        if (!in_array($target, ['all', 'dealer', 'user', 'agent', 'company'], true)) {
            $target = 'all';
        }

        if ($action === 'reply' && $parentId > 0) {
            $parentStmt = $pdo->prepare('SELECT * FROM notifications WHERE id = ? LIMIT 1');
            $parentStmt->execute([$parentId]);
            $parent = $parentStmt->fetch(PDO::FETCH_ASSOC);
            if (!$parent) {
                $error = 'Original notification not found.';
            } else {
                if ($title === '') {
                    $title = 'Re: ' . $parent['title'];
                } elseif (stripos($title, 're:') !== 0) {
                    $title = 'Re: ' . $title;
                }
                if ($targetUserId <= 0 && !empty($parent['target_user_id'])) {
                    $targetUserId = (int) $parent['target_user_id'];
                }
                if ($target === 'all' || $target === '') {
                    $target = (string) ($parent['target_role'] ?: 'all');
                }
                if ($price === '' && !empty($parent['price'])) {
                    $price = (string) $parent['price'];
                }
                if ($location === '' && !empty($parent['location'])) {
                    $location = (string) $parent['location'];
                }
            }
        }

        if ($replyEmail !== '' && $targetUserId <= 0) {
            $userLookup = $pdo->prepare('SELECT id, role FROM users WHERE email = ? LIMIT 1');
            $userLookup->execute([$replyEmail]);
            $found = $userLookup->fetch(PDO::FETCH_ASSOC);
            if ($found) {
                $targetUserId = (int) $found['id'];
                $role = strtolower((string) ($found['role'] ?? 'user'));
                if ($role === 'tenant') {
                    $role = 'user';
                }
                if (in_array($role, ['dealer', 'user', 'agent', 'company'], true)) {
                    $target = $role;
                }
            } else {
                $error = 'No user found with that email for a private reply.';
            }
        }

        if ($error === '' && $title !== '' && $message !== '') {
            $storeMessage = adminNotifAppendMeta($message, $price, $location);
            $stmt = $pdo->prepare(
                'INSERT INTO notifications
                    (title, message, type, target_role, created_by, target_user_id, parent_id, is_active, price, location)
                 VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?, ?)'
            );
            $stmt->execute([
                $title,
                $storeMessage,
                $type,
                $target,
                (int) $_SESSION['user_id'],
                $targetUserId > 0 ? $targetUserId : null,
                $parentId > 0 ? $parentId : null,
                $price !== '' ? $price : null,
                $location !== '' ? $location : null,
            ]);
            $notificationId = (int) $pdo->lastInsertId();

            $extra = [
                'id' => (string) $notificationId,
                'notification_id' => (string) $notificationId,
                'type' => $type,
                'target_role' => $target,
                'source' => 'website_admin',
                'parent_id' => $parentId > 0 ? (string) $parentId : '',
                'price' => $price,
                'location' => $location,
            ];
            if ($targetUserId > 0) {
                $extra['target_user_id'] = (string) $targetUserId;
            }

            // Keep MySQL warm, then push (push can take long on many devices).
            adminNotifAlive($pdo);
            $push = adminNotifPush(
                $pdo,
                $target,
                $title,
                $storeMessage,
                $extra,
                $targetUserId > 0 ? $targetUserId : null
            );
            adminNotifAlive($pdo);
            adminNotifSavePushResult($pdo, $notificationId, $push);

            $pushNote = '';
            if (!empty($push['error'])) {
                $pushNote = ' (App push: ' . h($push['error']) . ')';
            } elseif (($push['sent'] ?? 0) > 0) {
                $pushNote = ' Â· Delivered to ' . (int) $push['sent'] . ' app device(s)';
                if (($push['failed'] ?? 0) > 0) {
                    $pushNote .= ', ' . (int) $push['failed'] . ' failed';
                }
            } elseif (($push['tokens'] ?? 0) === 0) {
                $pushNote = ' Â· Saved, but no app devices registered yet';
            }

            $success = ($action === 'reply' ? 'Reply sent successfully!' : 'Notification sent successfully!') . $pushNote;
            if ($action === 'reply') {
                $viewId = $parentId > 0 ? $parentId : $notificationId;
            }
        } elseif ($error === '') {
            $error = 'Title and message are required.';
        }
    }

    if ($action === 'reply_comment') {
        $notificationId = (int) ($_POST['notification_id'] ?? 0);
        $commentId = (int) ($_POST['comment_id'] ?? 0);
        $commentText = trim((string) ($_POST['comment'] ?? ''));
        $viewId = $notificationId > 0 ? $notificationId : $viewId;

        if ($notificationId <= 0 || $commentText === '') {
            $error = 'Comment reply text is required.';
        } else {
            $parentUserId = 0;
            if ($commentId > 0) {
                $cStmt = $pdo->prepare('SELECT user_id, notification_id FROM notification_comments WHERE id = ? LIMIT 1');
                $cStmt->execute([$commentId]);
                $parentComment = $cStmt->fetch(PDO::FETCH_ASSOC);
                if ($parentComment) {
                    $parentUserId = (int) $parentComment['user_id'];
                    $notificationId = (int) $parentComment['notification_id'];
                    $viewId = $notificationId;
                }
            }

            $nStmt = $pdo->prepare('SELECT id, title, target_role, target_user_id FROM notifications WHERE id = ? LIMIT 1');
            $nStmt->execute([$notificationId]);
            $nRow = $nStmt->fetch(PDO::FETCH_ASSOC);
            if (!$nRow) {
                $error = 'Notification not found.';
            } else {
                $ins = $pdo->prepare(
                    'INSERT INTO notification_comments (notification_id, user_id, parent_id, comment, is_admin)
                     VALUES (?, ?, ?, ?, 1)'
                );
                $ins->execute([
                    $notificationId,
                    (int) $_SESSION['user_id'],
                    $commentId > 0 ? $commentId : null,
                    $commentText,
                ]);

                // Mirror app behavior: create a real notification + push so users see it in-app.
                $snippet = $commentText;
                $replyTitle = $parentUserId > 0
                    ? ('Admin replied: ' . $nRow['title'])
                    : ('Admin comment: ' . $nRow['title']);

                $targetRole = strtolower((string) ($nRow['target_role'] ?: 'all'));
                if (!in_array($targetRole, ['all', 'dealer', 'user', 'agent', 'company'], true)) {
                    $targetRole = 'all';
                }
                $audienceUserId = $parentUserId > 0
                    ? $parentUserId
                    : (int) ($nRow['target_user_id'] ?? 0);

                $stmt = $pdo->prepare(
                    'INSERT INTO notifications
                        (title, message, type, target_role, created_by, target_user_id, parent_id, is_active)
                     VALUES (?, ?, ?, ?, ?, ?, ?, 1)'
                );
                $stmt->execute([
                    $replyTitle,
                    $snippet,
                    'info',
                    $audienceUserId > 0 ? 'user' : $targetRole,
                    (int) $_SESSION['user_id'],
                    $audienceUserId > 0 ? $audienceUserId : null,
                    $notificationId,
                ]);
                $newNotifId = (int) $pdo->lastInsertId();

                adminNotifAlive($pdo);
                $push = adminNotifPush(
                    $pdo,
                    $audienceUserId > 0 ? 'user' : $targetRole,
                    $replyTitle,
                    $snippet,
                    [
                        'id' => (string) $newNotifId,
                        'notification_id' => (string) $newNotifId,
                        'type' => 'info',
                        'source' => 'admin_comment',
                        'parent_notification_id' => (string) $notificationId,
                        'comment' => '1',
                    ],
                    $audienceUserId > 0 ? $audienceUserId : null
                );
                adminNotifAlive($pdo);
                adminNotifSavePushResult($pdo, $newNotifId, $push);

                $pushNote = '';
                if (!empty($push['error'])) {
                    $pushNote = ' (App push: ' . h($push['error']) . ')';
                } elseif (($push['sent'] ?? 0) > 0) {
                    $pushNote = ' · Delivered to ' . (int) $push['sent'] . ' app device(s)';
                } elseif (($push['tokens'] ?? 0) === 0) {
                    $pushNote = ' · Saved, but no app devices registered yet';
                }

                $success = 'Comment posted and sent to the app.' . $pushNote;
            }
        }
    }
}

if (isset($_GET['delete'])) {
    $id = (int) $_GET['delete'];
    if ($id > 0) {
        $pdo->prepare('DELETE FROM notifications WHERE id = ? OR parent_id = ?')->execute([$id, $id]);
    }
    header('Location: notifications.php');
    exit();
}

$notifications = [];
try {
    $notifications = $pdo->query(
        "SELECT n.*,
                u.name AS target_user_name,
                u.email AS target_user_email,
                (SELECT COUNT(*) FROM notification_reads nr WHERE nr.notification_id = n.id) AS read_count,
                (SELECT COUNT(*) FROM notifications r WHERE r.parent_id = n.id) AS reply_count,
                (SELECT COUNT(*) FROM notification_comments nc WHERE nc.notification_id = n.id) AS comment_count
           FROM notifications n
           LEFT JOIN users u ON u.id = n.target_user_id
          WHERE n.parent_id IS NULL
          ORDER BY n.created_at DESC
          LIMIT 100"
    )->fetchAll(PDO::FETCH_ASSOC);
} catch (Throwable $e) {
    $notifications = $pdo->query(
        "SELECT n.*,
                u.name AS target_user_name,
                u.email AS target_user_email,
                (SELECT COUNT(*) FROM notification_reads nr WHERE nr.notification_id = n.id) AS read_count,
                0 AS reply_count,
                0 AS comment_count
           FROM notifications n
           LEFT JOIN users u ON u.id = n.target_user_id
          ORDER BY n.created_at DESC
          LIMIT 100"
    )->fetchAll(PDO::FETCH_ASSOC);
}

$viewNotif = null;
$viewReplies = [];
$viewComments = [];
$viewReaders = [];
$viewRequest = null;
$recentRequests = [];

try {
    $recentRequests = $pdo->query(
        "SELECT tr.id, tr.user_id, tr.message, tr.property_type, tr.location, tr.budget, tr.created_at,
                u.name AS user_name,
                (SELECT COUNT(*) FROM tenant_request_comments c WHERE c.request_id = tr.id) AS comment_count
           FROM tenant_requests tr
           LEFT JOIN users u ON u.id = tr.user_id
          ORDER BY tr.created_at DESC
          LIMIT 40"
    )->fetchAll(PDO::FETCH_ASSOC);
} catch (Throwable $e) {
    $recentRequests = [];
}

if ($viewId > 0) {
    $stmt = $pdo->prepare(
        "SELECT n.*,
                u.name AS target_user_name,
                u.email AS target_user_email,
                (SELECT COUNT(*) FROM notification_reads nr WHERE nr.notification_id = n.id) AS read_count
           FROM notifications n
           LEFT JOIN users u ON u.id = n.target_user_id
          WHERE n.id = ?
          LIMIT 1"
    );
    $stmt->execute([$viewId]);
    $viewNotif = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    if ($viewNotif) {
        $rootId = !empty($viewNotif['parent_id']) ? (int) $viewNotif['parent_id'] : (int) $viewNotif['id'];
        if (!empty($viewNotif['parent_id'])) {
            $stmt->execute([$rootId]);
            $viewNotif = $stmt->fetch(PDO::FETCH_ASSOC) ?: $viewNotif;
        }
        $rep = $pdo->prepare(
            "SELECT n.*,
                    u.name AS target_user_name,
                    u.email AS target_user_email,
                    (SELECT COUNT(*) FROM notification_reads nr WHERE nr.notification_id = n.id) AS read_count
               FROM notifications n
               LEFT JOIN users u ON u.id = n.target_user_id
              WHERE n.parent_id = ?
              ORDER BY n.created_at ASC"
        );
        $rep->execute([(int) $viewNotif['id']]);
        $viewReplies = $rep->fetchAll(PDO::FETCH_ASSOC);

        try {
            $cStmt = $pdo->prepare(
                "SELECT c.*,
                        u.name AS user_name,
                        u.email AS user_email,
                        u.role AS user_role,
                        p.comment AS parent_comment,
                        pu.name AS parent_user_name,
                        pu.email AS parent_user_email
                   FROM notification_comments c
                   LEFT JOIN users u ON u.id = c.user_id
                   LEFT JOIN notification_comments p ON p.id = c.parent_id
                   LEFT JOIN users pu ON pu.id = p.user_id
                  WHERE c.notification_id = ?
                  ORDER BY c.created_at ASC"
            );
            $cStmt->execute([(int) $viewNotif['id']]);
            $viewComments = $cStmt->fetchAll(PDO::FETCH_ASSOC);
        } catch (Throwable $e) {
            $viewComments = [];
        }

        try {
            $rStmt = $pdo->prepare(
                "SELECT nr.read_at,
                        u.id AS user_id,
                        u.name AS user_name,
                        u.email AS user_email,
                        u.role AS user_role
                   FROM notification_reads nr
                   LEFT JOIN users u ON u.id = nr.user_id
                  WHERE nr.notification_id = ?
                  ORDER BY nr.read_at DESC
                  LIMIT 100"
            );
            $rStmt->execute([(int) $viewNotif['id']]);
            $viewReaders = $rStmt->fetchAll(PDO::FETCH_ASSOC);
        } catch (Throwable $e) {
            $viewReaders = [];
        }

        $viewMeta = adminNotifExtractMeta($viewNotif);

        // Load linked house-hunt request (price/budget + location).
        $requestId = (int) ($viewNotif['request_id'] ?? 0);
        if ($requestId <= 0 && !empty($viewNotif['title']) && stripos((string) $viewNotif['title'], 'house request') !== false) {
            // Fallback: newest request from same creator around this notification time.
            try {
                $fb = $pdo->prepare(
                    "SELECT id FROM tenant_requests
                      WHERE user_id = ?
                        AND created_at BETWEEN DATE_SUB(?, INTERVAL 2 DAY) AND DATE_ADD(?, INTERVAL 1 DAY)
                      ORDER BY created_at DESC
                      LIMIT 1"
                );
                $fb->execute([
                    (int) ($viewNotif['created_by'] ?? 0),
                    $viewNotif['created_at'],
                    $viewNotif['created_at'],
                ]);
                $requestId = (int) ($fb->fetchColumn() ?: 0);
            } catch (Throwable $e) {
                $requestId = 0;
            }
        }
        if ($requestId > 0) {
            try {
                $rq = $pdo->prepare(
                    "SELECT tr.*, u.name AS user_name, u.email AS user_email
                       FROM tenant_requests tr
                       LEFT JOIN users u ON u.id = tr.user_id
                      WHERE tr.id = ?
                      LIMIT 1"
                );
                $rq->execute([$requestId]);
                $viewRequest = $rq->fetch(PDO::FETCH_ASSOC) ?: null;
                if ($viewRequest) {
                    if (empty($viewMeta['location']) && !empty($viewRequest['location'])) {
                        $viewMeta['location'] = (string) $viewRequest['location'];
                    }
                    if (empty($viewMeta['price']) && isset($viewRequest['budget']) && (float) $viewRequest['budget'] > 0) {
                        $viewMeta['price'] = 'K' . number_format((float) $viewRequest['budget'], 2);
                    }
                }
            } catch (Throwable $e) {
                $viewRequest = null;
            }
        }
    }
}
?>
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Manage Notifications - Admin</title>
    <link href="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/css/bootstrap.min.css" rel="stylesheet">
    <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/bootstrap-icons@1.10.0/font/bootstrap-icons.css">
    <link rel="stylesheet" href="../assets/css/style.css">
    <link rel="stylesheet" href="../assets/css/admin.css">
    <style>
        .admin-main { margin-left: 250px; padding: 28px; background: #f4f6f8; min-height: 100vh; }
        .notif-hero {
            background: linear-gradient(135deg, #1e293b 0%, #334155 100%);
            color: #fff;
            border-radius: 18px;
            padding: 22px 24px;
            margin-bottom: 20px;
        }
        .notif-card {
            background: #fff;
            border: 0;
            border-radius: 16px;
            box-shadow: 0 8px 24px rgba(15, 23, 42, 0.06);
        }
        .notif-toolbar {
            display: flex;
            gap: 10px;
            flex-wrap: wrap;
            align-items: center;
        }
        .notif-toolbar .form-control,
        .notif-toolbar .form-select {
            border-radius: 12px;
            max-width: 280px;
        }
        .notif-table thead th {
            font-size: 0.75rem;
            text-transform: uppercase;
            letter-spacing: .04em;
            color: #64748b;
            border-bottom-width: 1px;
        }
        .notif-table tbody tr { cursor: pointer; transition: background .15s ease; }
        .notif-table tbody tr:hover { background: #f8fafc; }
        .notif-table tbody tr.is-active { background: #eff6ff; }
        .stat-chip {
            display: inline-flex;
            align-items: center;
            gap: 6px;
            border-radius: 999px;
            padding: 4px 10px;
            font-size: .75rem;
            background: #f1f5f9;
            color: #334155;
            margin: 2px;
        }
        .stat-chip.ok { background: #dcfce7; color: #166534; }
        .stat-chip.warn { background: #fef3c7; color: #92400e; }
        .stat-chip.bad { background: #fee2e2; color: #991b1b; }
        .thread-bubble {
            border-radius: 14px;
            padding: 14px 16px;
            background: #fff;
            border: 1px solid #e2e8f0;
        }
        .thread-bubble.reply { border-left: 4px solid #3b82f6; background: #f8fbff; }
        .thread-bubble.comment { border-left: 4px solid #f59e0b; background: #fffbeb; }
        .thread-bubble.comment.admin { border-left: 4px solid #16a34a; background: #f0fdf4; }
        .full-message {
            white-space: pre-wrap;
            word-break: break-word;
            overflow-wrap: anywhere;
            overflow: visible;
            max-height: none;
            text-overflow: clip;
            display: block;
            line-height: 1.55;
            color: #0f172a;
            font-size: 1rem;
        }
        .original-message-box {
            background: #f8fafc;
            border: 1px solid #e2e8f0;
            border-radius: 14px;
            padding: 16px 18px;
            margin-bottom: 16px;
        }
        .original-message-box .label {
            font-size: .72rem;
            text-transform: uppercase;
            letter-spacing: .04em;
            color: #64748b;
            margin-bottom: 8px;
            font-weight: 700;
        }
        .nav-pills .nav-link {
            border-radius: 999px;
            color: #475569;
            font-weight: 600;
            padding: .45rem 1rem;
        }
        .nav-pills .nav-link.active { background: #0f172a; }
        .comment-reply-box { display: none; margin-top: 10px; }
        .comment-reply-box.open { display: block; }
        .toast-stack {
            position: fixed;
            right: 18px;
            bottom: 18px;
            z-index: 1080;
            display: flex;
            flex-direction: column;
            gap: 8px;
            max-width: 360px;
        }
        .char-count { font-size: .75rem; color: #94a3b8; }
        .empty-state {
            text-align: center;
            padding: 28px 16px;
            color: #94a3b8;
        }
        @media (max-width: 991px) {
            .admin-main { margin-left: 0; padding: 16px; }
        }
    </style>
</head>
<body>

<?php include 'includes/sidebar.php'; ?>

<div class="admin-main">
    <div class="notif-hero d-flex justify-content-between align-items-center flex-wrap gap-3">
        <div>
            <h2 class="mb-1 h3"><i class="bi bi-bell-fill me-2"></i>Notifications</h2>
            <div class="opacity-75 small">Send updates, review comments, and check delivery results.</div>
        </div>
        <button class="btn btn-light fw-semibold" data-bs-toggle="modal" data-bs-target="#addModal">
            <i class="bi bi-plus-lg me-1"></i> New notification
        </button>
    </div>

    <?php if ($success !== ''): ?>
        <div class="alert alert-success alert-dismissible fade show shadow-sm" role="alert" data-auto-dismiss="5000">
            <?php echo $success; ?>
            <button type="button" class="btn-close" data-bs-dismiss="alert"></button>
        </div>
    <?php endif; ?>
    <?php if ($error !== ''): ?>
        <div class="alert alert-danger alert-dismissible fade show shadow-sm" role="alert" data-auto-dismiss="8000">
            <?php echo h($error); ?>
            <button type="button" class="btn-close" data-bs-dismiss="alert"></button>
        </div>
    <?php endif; ?>

    <?php if ($viewNotif): ?>
        <div class="notif-card mb-4" id="notifDetail">
            <div class="card-body p-4">
                <div class="d-flex justify-content-between align-items-start flex-wrap gap-2 mb-3">
                    <div>
                        <div class="text-muted small mb-1">Notification #<?php echo (int) $viewNotif['id']; ?></div>
                        <h4 class="mb-1"><?php echo h($viewNotif['title']); ?></h4>
                        <div class="small text-muted"><?php echo h(date('M d, Y H:i', strtotime($viewNotif['created_at']))); ?></div>
                    </div>
                    <a href="notifications.php" class="btn btn-outline-secondary btn-sm"><i class="bi bi-arrow-left me-1"></i>Back</a>
                </div>

                <div class="original-message-box">
                    <div class="label">Full message</div>
                    <div class="full-message"><?php echo h($viewNotif['message']); ?></div>
                    <?php if (!empty($viewMeta['location']) || !empty($viewMeta['price'])): ?>
                        <div class="mt-3 d-flex flex-wrap gap-2">
                            <?php if (!empty($viewMeta['location'])): ?>
                                <span class="stat-chip"><i class="bi bi-geo-alt"></i><?php echo h($viewMeta['location']); ?></span>
                            <?php endif; ?>
                            <?php if (!empty($viewMeta['price'])): ?>
                                <span class="stat-chip ok"><i class="bi bi-cash-coin"></i><?php echo h($viewMeta['price']); ?></span>
                            <?php endif; ?>
                        </div>
                    <?php endif; ?>
                    <?php if ($viewRequest): ?>
                        <div class="mt-3 p-3 rounded-3 border bg-white">
                            <div class="small text-uppercase text-muted fw-bold mb-2">From house request #<?php echo (int) $viewRequest['id']; ?></div>
                            <div class="full-message mb-2"><?php echo h($viewRequest['message'] ?? ''); ?></div>
                            <div class="d-flex flex-wrap gap-2">
                                <span class="stat-chip"><i class="bi bi-person"></i><?php echo h($viewRequest['user_name'] ?: ('User #' . $viewRequest['user_id'])); ?></span>
                                <span class="stat-chip"><i class="bi bi-house"></i><?php echo h($viewRequest['property_type'] ?: 'Any'); ?></span>
                                <span class="stat-chip"><i class="bi bi-geo-alt"></i><?php echo h($viewRequest['location'] ?: 'Any'); ?></span>
                                <span class="stat-chip ok"><i class="bi bi-cash-coin"></i><?php
                                    echo isset($viewRequest['budget']) && (float) $viewRequest['budget'] > 0
                                        ? ('K' . number_format((float) $viewRequest['budget'], 2))
                                        : 'No budget set';
                                ?></span>
                            </div>
                        </div>
                    <?php endif; ?>
                    <div class="mt-3 d-flex flex-wrap">
                        <span class="stat-chip"><i class="bi bi-people"></i><?php echo h(ucfirst((string) $viewNotif['target_role'])); ?></span>
                        <span class="stat-chip"><?php echo h(ucfirst((string) $viewNotif['type'])); ?></span>
                        <?php if (!empty($viewNotif['target_user_name'])): ?>
                            <span class="stat-chip"><i class="bi bi-person"></i><?php echo h($viewNotif['target_user_name']); ?></span>
                        <?php endif; ?>
                        <span class="stat-chip"><i class="bi bi-eye"></i><?php echo (int) ($viewNotif['read_count'] ?? 0); ?> reads</span>
                        <span class="stat-chip ok"><i class="bi bi-send-check"></i><?php echo (int) ($viewNotif['push_sent'] ?? 0); ?> sent</span>
                        <span class="stat-chip warn"><i class="bi bi-exclamation-triangle"></i><?php echo (int) ($viewNotif['push_failed'] ?? 0); ?> failed</span>
                        <span class="stat-chip"><i class="bi bi-phone"></i><?php echo (int) ($viewNotif['push_tokens'] ?? 0); ?> devices</span>
                    </div>
                    <?php if (!empty($viewNotif['push_error'])): ?>
                        <div class="alert alert-warning py-2 px-3 mt-3 mb-0 small"><?php echo h($viewNotif['push_error']); ?></div>
                    <?php endif; ?>
                </div>

                <ul class="nav nav-pills gap-2 mb-3" id="detailTabs" role="tablist">
                    <li class="nav-item" role="presentation">
                        <button class="nav-link active" data-bs-toggle="pill" data-bs-target="#tabComments" type="button">
                            Comments <span class="badge text-bg-light text-dark ms-1"><?php echo count($viewComments); ?></span>
                        </button>
                    </li>
                    <li class="nav-item" role="presentation">
                        <button class="nav-link" data-bs-toggle="pill" data-bs-target="#tabReplies" type="button">
                            Broadcast replies <span class="badge text-bg-light text-dark ms-1"><?php echo count($viewReplies); ?></span>
                        </button>
                    </li>
                    <li class="nav-item" role="presentation">
                        <button class="nav-link" data-bs-toggle="pill" data-bs-target="#tabReaders" type="button">
                            Opened by <span class="badge text-bg-light text-dark ms-1"><?php echo count($viewReaders); ?></span>
                        </button>
                    </li>
                    <li class="nav-item" role="presentation">
                        <button class="nav-link" data-bs-toggle="pill" data-bs-target="#tabCompose" type="button">Compose</button>
                    </li>
                </ul>

                <div class="tab-content">
                    <div class="tab-pane fade show active" id="tabComments">
                        <?php if (empty($viewComments)): ?>
                            <div class="empty-state"><i class="bi bi-chat-dots display-6 d-block mb-2"></i>No comments yet</div>
                        <?php else: ?>
                            <?php foreach ($viewComments as $c):
                                $isAdminComment = (int) ($c['is_admin'] ?? 0) === 1 || strtolower((string) ($c['user_role'] ?? '')) === 'admin';
                            ?>
                                <div class="thread-bubble comment <?php echo $isAdminComment ? 'admin' : ''; ?> mb-3">
                                    <div class="d-flex justify-content-between gap-2 flex-wrap mb-1">
                                        <div class="fw-semibold">
                                            <?php echo h($c['user_name'] ?: ('User #' . $c['user_id'])); ?>
                                            <?php if ($isAdminComment): ?>
                                                <span class="badge text-bg-success ms-1">Admin</span>
                                            <?php else: ?>
                                                <span class="badge text-bg-secondary ms-1"><?php echo h(ucfirst((string) ($c['user_role'] ?: 'user'))); ?></span>
                                            <?php endif; ?>
                                        </div>
                                        <div class="small text-muted"><?php echo h(date('M d, Y H:i', strtotime($c['created_at']))); ?></div>
                                    </div>
                                    <?php if (!empty($c['parent_comment'])): ?>
                                        <div class="small text-muted mb-2 border-start ps-2">
                                            <div class="fw-semibold mb-1">Replying to <?php echo h($c['parent_user_name'] ?: 'comment'); ?>:</div>
                                            <div class="full-message small"><?php echo h($c['parent_comment']); ?></div>
                                        </div>
                                    <?php endif; ?>
                                    <div class="full-message"><?php echo h($c['comment']); ?></div>
                                    <?php if (!$isAdminComment): ?>
                                        <button type="button" class="btn btn-sm btn-link px-0 mt-1 js-toggle-reply" data-target="replyBox<?php echo (int) $c['id']; ?>">
                                            <i class="bi bi-reply"></i> Reply
                                        </button>
                                        <div class="comment-reply-box" id="replyBox<?php echo (int) $c['id']; ?>">
                                            <form method="POST" class="js-busy-form">
                                                <input type="hidden" name="action" value="reply_comment">
                                                <input type="hidden" name="notification_id" value="<?php echo (int) $viewNotif['id']; ?>">
                                                <input type="hidden" name="comment_id" value="<?php echo (int) $c['id']; ?>">
                                                <textarea name="comment" class="form-control mb-2 js-countable" rows="2" required maxlength="2000" placeholder="Write a reply..."></textarea>
                                                <div class="d-flex justify-content-between align-items-center">
                                                    <span class="char-count">0 / 2000</span>
                                                    <button type="submit" class="btn btn-sm btn-primary">Send reply</button>
                                                </div>
                                            </form>
                                        </div>
                                    <?php endif; ?>
                                </div>
                            <?php endforeach; ?>
                        <?php endif; ?>
                    </div>

                    <div class="tab-pane fade" id="tabReplies">
                        <?php if (empty($viewReplies)): ?>
                            <div class="empty-state"><i class="bi bi-reply-all display-6 d-block mb-2"></i>No broadcast replies yet</div>
                        <?php else: ?>
                            <?php foreach ($viewReplies as $reply): ?>
                                <div class="thread-bubble reply mb-3">
                                    <div class="d-flex justify-content-between gap-2 flex-wrap mb-2">
                                        <div class="fw-bold"><?php echo h($reply['title']); ?></div>
                                        <div class="small text-muted"><?php echo h(date('M d, Y H:i', strtotime($reply['created_at']))); ?></div>
                                    </div>
                                    <div class="mb-2 full-message"><?php echo h($reply['message']); ?></div>
                                    <div class="d-flex flex-wrap">
                                        <?php if (!empty($reply['target_user_name'])): ?>
                                            <span class="stat-chip"><i class="bi bi-person"></i><?php echo h($reply['target_user_name']); ?></span>
                                        <?php endif; ?>
                                        <span class="stat-chip"><?php echo (int) ($reply['read_count'] ?? 0); ?> reads</span>
                                        <span class="stat-chip ok"><?php echo (int) ($reply['push_sent'] ?? 0); ?> sent</span>
                                        <span class="stat-chip warn"><?php echo (int) ($reply['push_failed'] ?? 0); ?> failed</span>
                                    </div>
                                </div>
                            <?php endforeach; ?>
                        <?php endif; ?>
                    </div>

                    <div class="tab-pane fade" id="tabReaders">
                        <?php if (empty($viewReaders)): ?>
                            <div class="empty-state"><i class="bi bi-people display-6 d-block mb-2"></i>No read receipts yet</div>
                        <?php else: ?>
                            <div class="table-responsive">
                                <table class="table table-sm align-middle mb-0">
                                    <thead>
                                        <tr>
                                            <th>Name</th>
                                            <th>Role</th>
                                            <th>Read at</th>
                                        </tr>
                                    </thead>
                                    <tbody>
                                        <?php foreach ($viewReaders as $reader): ?>
                                            <tr>
                                                <td><?php echo h($reader['user_name'] ?: ('User #' . ($reader['user_id'] ?? ''))); ?></td>
                                                <td><?php echo h(ucfirst((string) ($reader['user_role'] ?: 'user'))); ?></td>
                                                <td class="small text-muted"><?php echo h(date('M d, Y H:i', strtotime($reader['read_at']))); ?></td>
                                            </tr>
                                        <?php endforeach; ?>
                                    </tbody>
                                </table>
                            </div>
                        <?php endif; ?>
                    </div>

                    <div class="tab-pane fade" id="tabCompose">
                        <div class="original-message-box">
                            <div class="label">Original full message (for your reply)</div>
                            <div class="fw-semibold mb-2"><?php echo h($viewNotif['title']); ?></div>
                            <div class="full-message"><?php echo h($viewNotif['message']); ?></div>
                            <?php if (!empty($viewMeta['location']) || !empty($viewMeta['price'])): ?>
                                <div class="mt-3 d-flex flex-wrap gap-2">
                                    <?php if (!empty($viewMeta['location'])): ?>
                                        <span class="stat-chip"><i class="bi bi-geo-alt"></i><?php echo h($viewMeta['location']); ?></span>
                                    <?php endif; ?>
                                    <?php if (!empty($viewMeta['price'])): ?>
                                        <span class="stat-chip ok"><i class="bi bi-cash-coin"></i><?php echo h($viewMeta['price']); ?></span>
                                    <?php endif; ?>
                                </div>
                            <?php endif; ?>
                        </div>
                        <div class="row g-3">
                            <div class="col-lg-6">
                                <div class="p-3 border rounded-4 h-100 bg-light">
                                    <h6 class="fw-bold mb-3">Admin comment</h6>
                                    <form method="POST" class="js-busy-form">
                                        <input type="hidden" name="action" value="reply_comment">
                                        <input type="hidden" name="notification_id" value="<?php echo (int) $viewNotif['id']; ?>">
                                        <input type="hidden" name="comment_id" value="0">
                                        <textarea name="comment" class="form-control mb-2 js-countable" rows="4" required maxlength="2000" placeholder="Post a public admin comment..."></textarea>
                                        <div class="d-flex justify-content-between align-items-center">
                                            <span class="char-count">0 / 2000</span>
                                            <button type="submit" class="btn btn-success btn-sm"><i class="bi bi-chat-dots me-1"></i>Post</button>
                                        </div>
                                    </form>
                                </div>
                            </div>
                            <div class="col-lg-6">
                                <div class="p-3 border rounded-4 h-100">
                                    <h6 class="fw-bold mb-3">Broadcast reply</h6>
                                    <form method="POST" class="row g-2 js-busy-form">
                                        <input type="hidden" name="action" value="reply">
                                        <input type="hidden" name="parent_id" value="<?php echo (int) $viewNotif['id']; ?>">
                                        <input type="hidden" name="target_role" value="<?php echo h($viewNotif['target_role']); ?>">
                                        <input type="hidden" name="target_user_id" value="<?php echo (int) ($viewNotif['target_user_id'] ?? 0); ?>">
                                        <div class="col-8">
                                            <input type="text" name="title" class="form-control" value="<?php echo h('Re: ' . $viewNotif['title']); ?>" required>
                                        </div>
                                        <div class="col-4">
                                            <select name="type" class="form-select">
                                                <option value="info">Info</option>
                                                <option value="success">Success</option>
                                                <option value="warning">Warning</option>
                                                <option value="danger">Danger</option>
                                            </select>
                                        </div>
                                        <div class="col-12">
                                            <textarea name="message" class="form-control js-countable" rows="4" required maxlength="4000" placeholder="Write your reply..."></textarea>
                                            <div class="char-count mt-1">0 / 4000</div>
                                        </div>
                                        <div class="col-md-6">
                                            <input type="text" name="location" class="form-control" placeholder="Location" value="<?php echo h($viewMeta['location'] ?? ''); ?>">
                                        </div>
                                        <div class="col-md-6">
                                            <input type="text" name="price" class="form-control" placeholder="Price (e.g. K2500)" value="<?php echo h($viewMeta['price'] ?? ''); ?>">
                                        </div>
                                        <div class="col-12">
                                            <input type="email" name="reply_email" class="form-control" placeholder="Optional private user email">
                                        </div>
                                        <div class="col-12">
                                            <button type="submit" class="btn btn-primary btn-sm"><i class="bi bi-send me-1"></i>Send reply</button>
                                        </div>
                                    </form>
                                </div>
                            </div>
                        </div>
                    </div>
                </div>
            </div>
        </div>
    <?php endif; ?>

    <div class="notif-card mb-4">
        <div class="card-body p-4">
            <div class="d-flex justify-content-between align-items-center flex-wrap gap-2 mb-3">
                <h5 class="mb-0 fw-bold"><i class="bi bi-house-heart me-2 text-warning"></i>House requests</h5>
                <div class="small text-muted">Location and budget from tenant requests</div>
            </div>
            <?php if (empty($recentRequests)): ?>
                <div class="empty-state py-4">No house requests yet.</div>
            <?php else: ?>
                <div class="table-responsive">
                    <table class="table align-middle mb-0">
                        <thead>
                            <tr>
                                <th>User</th>
                                <th>Request</th>
                                <th>Type</th>
                                <th>Location</th>
                                <th>Budget / Price</th>
                                <th>Comments</th>
                                <th>Date</th>
                            </tr>
                        </thead>
                        <tbody>
                            <?php foreach ($recentRequests as $req): ?>
                                <tr>
                                    <td class="fw-semibold"><?php echo h($req['user_name'] ?: ('User #' . $req['user_id'])); ?></td>
                                    <td style="max-width:280px">
                                        <div class="full-message small"><?php echo h($req['message'] ?? ''); ?></div>
                                    </td>
                                    <td><span class="badge text-bg-secondary"><?php echo h($req['property_type'] ?: 'Any'); ?></span></td>
                                    <td>
                                        <span class="stat-chip"><i class="bi bi-geo-alt"></i><?php echo h($req['location'] ?: 'Any'); ?></span>
                                    </td>
                                    <td>
                                        <span class="stat-chip ok"><i class="bi bi-cash-coin"></i><?php
                                            echo isset($req['budget']) && (float) $req['budget'] > 0
                                                ? ('K' . number_format((float) $req['budget'], 2))
                                                : '—';
                                        ?></span>
                                    </td>
                                    <td><?php echo (int) ($req['comment_count'] ?? 0); ?></td>
                                    <td class="small text-muted"><?php echo h(date('M d, Y H:i', strtotime($req['created_at']))); ?></td>
                                </tr>
                            <?php endforeach; ?>
                        </tbody>
                    </table>
                </div>
            <?php endif; ?>
        </div>
    </div>

    <div class="notif-card">
        <div class="card-body p-4">
            <div class="d-flex justify-content-between align-items-center flex-wrap gap-3 mb-3">
                <h5 class="mb-0 fw-bold">Sent notifications</h5>
                <div class="notif-toolbar">
                    <input type="search" id="notifSearch" class="form-control" placeholder="Search title or message...">
                    <select id="notifFilterTarget" class="form-select">
                        <option value="">All targets</option>
                        <option value="all">All users</option>
                        <option value="dealer">Dealers</option>
                        <option value="user">Tenants</option>
                        <option value="agent">Agents</option>
                        <option value="company">Companies</option>
                    </select>
                    <select id="notifFilterType" class="form-select">
                        <option value="">All types</option>
                        <option value="info">Info</option>
                        <option value="success">Success</option>
                        <option value="warning">Warning</option>
                        <option value="danger">Danger</option>
                    </select>
                </div>
            </div>

            <div class="table-responsive">
                <table class="table notif-table align-middle mb-0" id="notifTable">
                    <thead>
                        <tr>
                            <th class="ps-2">Title</th>
                            <th>Message</th>
                            <th>Target</th>
                            <th>Results</th>
                            <th>Date</th>
                            <th class="text-end pe-2">Actions</th>
                        </tr>
                    </thead>
                    <tbody>
                        <?php foreach ($notifications as $notif):
                            $badge = match ($notif['type']) {
                                'info' => 'bg-info',
                                'warning' => 'bg-warning',
                                'danger' => 'bg-danger',
                                'success' => 'bg-success',
                                default => 'bg-secondary'
                            };
                            $isActive = $viewNotif && (int) $viewNotif['id'] === (int) $notif['id'];
                        ?>
                            <tr
                                class="<?php echo $isActive ? 'is-active' : ''; ?>"
                                data-title="<?php echo h(strtolower((string) $notif['title'])); ?>"
                                data-message="<?php echo h(strtolower((string) $notif['message'])); ?>"
                                data-target="<?php echo h(strtolower((string) $notif['target_role'])); ?>"
                                data-type="<?php echo h(strtolower((string) $notif['type'])); ?>"
                                data-href="?view=<?php echo (int) $notif['id']; ?>"
                            >
                                <td class="ps-2">
                                    <div class="fw-semibold"><?php echo h($notif['title']); ?></div>
                                    <div class="small text-muted">
                                        <?php if ((int) ($notif['reply_count'] ?? 0) > 0): ?>
                                            <?php echo (int) $notif['reply_count']; ?> replies ·
                                        <?php endif; ?>
                                        <?php echo (int) ($notif['comment_count'] ?? 0); ?> comments
                                    </div>
                                    <?php
                                    $rowMeta = adminNotifExtractMeta($notif);
                                    if (!empty($rowMeta['location']) || !empty($rowMeta['price'])):
                                    ?>
                                        <div class="mt-1 d-flex flex-wrap gap-1">
                                            <?php if (!empty($rowMeta['location'])): ?>
                                                <span class="stat-chip"><i class="bi bi-geo-alt"></i><?php echo h($rowMeta['location']); ?></span>
                                            <?php endif; ?>
                                            <?php if (!empty($rowMeta['price'])): ?>
                                                <span class="stat-chip ok"><i class="bi bi-cash-coin"></i><?php echo h($rowMeta['price']); ?></span>
                                            <?php endif; ?>
                                        </div>
                                    <?php endif; ?>
                                </td>
                                <td class="text-muted"><?php echo h(mb_substr((string) $notif['message'], 0, 70)) . (mb_strlen((string) $notif['message']) > 70 ? '…' : ''); ?></td>
                                <td>
                                    <span class="badge bg-dark"><?php echo h(ucfirst((string) $notif['target_role'])); ?></span>
                                    <div class="mt-1"><span class="badge <?php echo $badge; ?>"><?php echo h(ucfirst((string) $notif['type'])); ?></span></div>
                                    <?php if (!empty($notif['target_user_name'])): ?>
                                        <div class="small text-muted mt-1"><?php echo h($notif['target_user_name']); ?></div>
                                    <?php endif; ?>
                                </td>
                                <td>
                                    <div class="d-flex flex-wrap">
                                        <span class="stat-chip"><?php echo (int) ($notif['read_count'] ?? 0); ?> reads</span>
                                        <span class="stat-chip ok"><?php echo (int) ($notif['push_sent'] ?? 0); ?> sent</span>
                                        <?php if ((int) ($notif['push_failed'] ?? 0) > 0): ?>
                                            <span class="stat-chip warn"><?php echo (int) $notif['push_failed']; ?> failed</span>
                                        <?php endif; ?>
                                        <?php if (!empty($notif['push_error'])): ?>
                                            <span class="stat-chip bad" title="<?php echo h($notif['push_error']); ?>">error</span>
                                        <?php endif; ?>
                                    </div>
                                </td>
                                <td class="small text-muted"><?php echo h(date('M d, Y H:i', strtotime($notif['created_at']))); ?></td>
                                <td class="text-end pe-2" onclick="event.stopPropagation()">
                                    <a href="?view=<?php echo (int) $notif['id']; ?>" class="btn btn-sm btn-outline-primary" title="Open">
                                        <i class="bi bi-box-arrow-up-right"></i>
                                    </a>
                                    <a href="?delete=<?php echo (int) $notif['id']; ?>" class="btn btn-sm btn-outline-danger js-delete" title="Delete">
                                        <i class="bi bi-trash"></i>
                                    </a>
                                </td>
                            </tr>
                        <?php endforeach; ?>
                        <?php if (empty($notifications)): ?>
                            <tr id="notifEmptyDefault"><td colspan="6" class="empty-state">No notifications sent yet.</td></tr>
                        <?php endif; ?>
                        <tr id="notifEmptyFilter" class="d-none"><td colspan="6" class="empty-state">No matches for your search.</td></tr>
                    </tbody>
                </table>
            </div>
        </div>
    </div>
</div>

<div class="modal fade" id="addModal" tabindex="-1">
    <div class="modal-dialog modal-dialog-centered">
        <div class="modal-content border-0 shadow">
            <form method="POST" class="js-busy-form">
                <input type="hidden" name="action" value="create">
                <div class="modal-header border-0 pb-0">
                    <h5 class="modal-title fw-bold">Send notification</h5>
                    <button type="button" class="btn-close" data-bs-dismiss="modal"></button>
                </div>
                <div class="modal-body">
                    <div class="mb-3">
                        <label class="form-label">Title</label>
                        <input type="text" name="title" class="form-control" required maxlength="120" placeholder="Short title">
                    </div>
                    <div class="mb-3">
                        <label class="form-label">Message</label>
                        <textarea name="message" class="form-control js-countable" rows="4" required maxlength="4000" placeholder="Write the notification message..."></textarea>
                        <div class="char-count mt-1">0 / 4000</div>
                    </div>
                    <div class="row g-3 mb-3">
                        <div class="col-md-6">
                            <label class="form-label">Location</label>
                            <input type="text" name="location" class="form-control" placeholder="e.g. Lusaka, Matero">
                        </div>
                        <div class="col-md-6">
                            <label class="form-label">Price</label>
                            <input type="text" name="price" class="form-control" placeholder="e.g. K2,500 / month">
                        </div>
                    </div>
                    <div class="row g-3">
                        <div class="col-md-6">
                            <label class="form-label">Type</label>
                            <select name="type" class="form-select">
                                <option value="info">Info</option>
                                <option value="success">Success</option>
                                <option value="warning">Warning</option>
                                <option value="danger">Danger</option>
                            </select>
                        </div>
                        <div class="col-md-6">
                            <label class="form-label">Audience</label>
                            <select name="target_role" class="form-select">
                                <option value="all">All users</option>
                                <option value="dealer">Dealers</option>
                                <option value="user">Tenants</option>
                                <option value="agent">Agents</option>
                                <option value="company">Companies</option>
                            </select>
                        </div>
                    </div>
                    <div class="mt-3">
                        <label class="form-label">Optional private recipient</label>
                        <input type="email" name="reply_email" class="form-control" placeholder="User email for private send only">
                    </div>
                </div>
                <div class="modal-footer border-0 pt-0">
                    <button type="button" class="btn btn-light" data-bs-dismiss="modal">Cancel</button>
                    <button type="submit" class="btn btn-primary">Send</button>
                </div>
            </form>
        </div>
    </div>
</div>

<div class="toast-stack" id="toastStack" aria-live="polite"></div>

<script src="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/js/bootstrap.bundle.min.js"></script>
<script>
(function () {
    function qs(sel, root) { return (root || document).querySelector(sel); }
    function qsa(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }

    // Auto-dismiss alerts
    qsa('[data-auto-dismiss]').forEach(function (el) {
        var ms = parseInt(el.getAttribute('data-auto-dismiss'), 10) || 5000;
        setTimeout(function () {
            try {
                var alert = bootstrap.Alert.getOrCreateInstance(el);
                alert.close();
            } catch (e) {
                el.remove();
            }
        }, ms);
    });

    // Character counters
    function updateCount(el) {
        var max = el.getAttribute('maxlength');
        var box = el.parentElement && el.parentElement.querySelector('.char-count');
        if (!box && el.nextElementSibling && el.nextElementSibling.classList.contains('char-count')) {
            box = el.nextElementSibling;
        }
        if (!box) {
            var wrap = el.closest('.col-12, .mb-3, form, .p-3');
            if (wrap) box = wrap.querySelector('.char-count');
        }
        if (box && max) box.textContent = (el.value || '').length + ' / ' + max;
    }
    qsa('.js-countable').forEach(function (el) {
        updateCount(el);
        el.addEventListener('input', function () { updateCount(el); });
    });

    // Toggle inline comment reply boxes
    qsa('.js-toggle-reply').forEach(function (btn) {
        btn.addEventListener('click', function () {
            var id = btn.getAttribute('data-target');
            var box = document.getElementById(id);
            if (!box) return;
            var open = box.classList.contains('open');
            qsa('.comment-reply-box.open').forEach(function (b) { b.classList.remove('open'); });
            if (!open) {
                box.classList.add('open');
                var ta = box.querySelector('textarea');
                if (ta) ta.focus();
            }
        });
    });

    // Busy state on submit
    qsa('.js-busy-form').forEach(function (form) {
        form.addEventListener('submit', function () {
            var btn = form.querySelector('[type="submit"]');
            if (!btn) return;
            btn.disabled = true;
            var original = btn.innerHTML;
            btn.setAttribute('data-original', original);
            btn.innerHTML = '<span class="spinner-border spinner-border-sm me-1"></span>Sending...';
        });
    });

    // Confirm delete
    qsa('.js-delete').forEach(function (a) {
        a.addEventListener('click', function (e) {
            if (!confirm('Delete this notification and its replies?')) {
                e.preventDefault();
            }
        });
    });

    // Row click opens detail
    qsa('#notifTable tbody tr[data-href]').forEach(function (row) {
        row.addEventListener('click', function () {
            window.location.href = row.getAttribute('data-href');
        });
    });

    // Search + filters
    var search = qs('#notifSearch');
    var filterTarget = qs('#notifFilterTarget');
    var filterType = qs('#notifFilterType');
    var emptyFilter = qs('#notifEmptyFilter');

    function applyFilters() {
        var q = (search && search.value || '').trim().toLowerCase();
        var target = (filterTarget && filterTarget.value || '').toLowerCase();
        var type = (filterType && filterType.value || '').toLowerCase();
        var rows = qsa('#notifTable tbody tr[data-href]');
        var visible = 0;
        rows.forEach(function (row) {
            var ok = true;
            if (q) {
                var hay = (row.getAttribute('data-title') || '') + ' ' + (row.getAttribute('data-message') || '');
                ok = hay.indexOf(q) !== -1;
            }
            if (ok && target) ok = (row.getAttribute('data-target') || '') === target;
            if (ok && type) ok = (row.getAttribute('data-type') || '') === type;
            row.classList.toggle('d-none', !ok);
            if (ok) visible += 1;
        });
        if (emptyFilter) emptyFilter.classList.toggle('d-none', visible !== 0 || rows.length === 0);
    }

    if (search) search.addEventListener('input', applyFilters);
    if (filterTarget) filterTarget.addEventListener('change', applyFilters);
    if (filterType) filterType.addEventListener('change', applyFilters);

    // Smooth scroll to detail panel
    var detail = qs('#notifDetail');
    if (detail) {
        setTimeout(function () {
            detail.scrollIntoView({ behavior: 'smooth', block: 'start' });
        }, 80);
    }

    // Remember last tab
    qsa('#detailTabs [data-bs-toggle="pill"]').forEach(function (btn) {
        btn.addEventListener('shown.bs.tab', function () {
            try { localStorage.setItem('adminNotifTab', btn.getAttribute('data-bs-target')); } catch (e) {}
        });
    });
    try {
        var saved = localStorage.getItem('adminNotifTab');
        if (saved && qs(saved)) {
            var trigger = qs('#detailTabs [data-bs-target="' + saved + '"]');
            if (trigger) bootstrap.Tab.getOrCreateInstance(trigger).show();
        }
    } catch (e) {}
})();
</script>
</body>
</html>

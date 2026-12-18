<?php
/**
 * Encrypted private House Hunt chat.
 * Path: php_backend/api/agent_company/request_chat.php
 * (Prefer this URL — /house_hunt/ is blocked/empty on some hosts.)
 *
 * actions: list_requests | list_my_threads | get_messages | send_message
 * Auth: Bearer JWT required. Seekers need Tenant Pro.
 * Times: Africa/Lusaka — each message includes created_at, created_at_iso, created_at_unix.
 * Speed: get_messages supports after_id for incremental poll (only new rows).
 */
require_once __DIR__ . '/../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) {
    hr_apply_cors();
}

ob_start();
ini_set('display_errors', '0');
error_reporting(E_ALL);

date_default_timezone_set('Africa/Lusaka');

header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('X-Content-Type-Options: nosniff');
header('Cache-Control: no-store, private');
header('Referrer-Policy: no-referrer');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit;
}
if (($_SERVER['REQUEST_METHOD'] ?? '') !== 'POST') {
    http_response_code(405);
    echo json_encode(['status' => 'error', 'message' => 'POST only']);
    exit;
}

require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../auth.php';
require_once __DIR__ . '/../agent_company/helpers.php';

$proHelper = __DIR__ . '/../../../api/includes/hr_tenant_pro.php';
if (!is_file($proHelper)) {
    $proHelper = __DIR__ . '/../../../../api/includes/hr_tenant_pro.php';
}
if (is_file($proHelper)) {
    require_once $proHelper;
}

$limiterPath = __DIR__ . '/../includes/RateLimiter.php';
if (is_file($limiterPath)) {
    require_once $limiterPath;
}

function hr_chat_json(array $payload, int $code = 200): void
{
    while (ob_get_level() > 0) {
        ob_end_clean();
    }
    http_response_code($code);
    header('Content-Type: application/json; charset=UTF-8');
    header('Cache-Control: no-store, private');
    echo json_encode($payload, JSON_UNESCAPED_UNICODE);
    exit;
}

function hr_chat_ip(): string
{
    if (!empty($_SERVER['HTTP_CF_CONNECTING_IP'])) {
        return (string) $_SERVER['HTTP_CF_CONNECTING_IP'];
    }
    if (!empty($_SERVER['HTTP_X_FORWARDED_FOR'])) {
        return trim(explode(',', (string) $_SERVER['HTTP_X_FORWARDED_FOR'])[0]);
    }
    return (string) ($_SERVER['REMOTE_ADDR'] ?? 'unknown');
}

/** Normalize DB datetime → Lusaka local + ISO + unix for the app. */
function hr_chat_format_time(?string $dbTime): array
{
    if ($dbTime === null || $dbTime === '' || $dbTime === '0000-00-00 00:00:00') {
        $ts = time();
    } else {
        $ts = strtotime($dbTime);
        if ($ts === false) {
            $ts = time();
        }
    }
    $local = date('Y-m-d H:i:s', $ts);
    try {
        $dt = new DateTime('@' . $ts);
        $dt->setTimezone(new DateTimeZone('Africa/Lusaka'));
        $iso = $dt->format('c');
        $local = $dt->format('Y-m-d H:i:s');
    } catch (Throwable $e) {
        $iso = date('c', $ts);
    }
    return [
        'created_at' => $local,
        'created_at_iso' => $iso,
        'created_at_unix' => $ts,
    ];
}

function hr_hunt_chat_key(): string
{
    static $key = null;
    if ($key !== null) {
        return $key;
    }
    foreach ([
        __DIR__ . '/../../../config/jwt.php',
        __DIR__ . '/../../../../config/jwt.php',
        __DIR__ . '/../../../house/config/config.php',
        __DIR__ . '/../../config/config.php',
    ] as $cfg) {
        if (is_file($cfg)) {
            require_once $cfg;
        }
    }
    if (defined('HR_HUNT_CHAT_SECRET') && (string) HR_HUNT_CHAT_SECRET !== '') {
        $raw = (string) HR_HUNT_CHAT_SECRET;
    } elseif (defined('JWT_SECRET') && strlen(trim((string) JWT_SECRET)) >= 16) {
        $raw = (string) JWT_SECRET;
    } elseif (defined('DB_PASS') && (string) DB_PASS !== '') {
        $raw = (string) DB_PASS;
    } else {
        hr_chat_json(['status' => 'error', 'message' => 'Chat encryption is not configured'], 500);
    }
    $key = hash('sha256', 'hr_hunt_chat_v1|' . $raw, true);
    return $key;
}

function hr_hunt_encrypt(string $plain): string
{
    $iv = random_bytes(12);
    $tag = '';
    $ct = openssl_encrypt($plain, 'aes-256-gcm', hr_hunt_chat_key(), OPENSSL_RAW_DATA, $iv, $tag, '', 16);
    if ($ct === false) {
        hr_chat_json(['status' => 'error', 'message' => 'Could not encrypt message'], 500);
    }
    return 'v1:' . base64_encode($iv . $tag . $ct);
}

function hr_hunt_decrypt(string $stored): string
{
    if (strncmp($stored, 'v1:', 3) !== 0) {
        return $stored; // legacy plaintext
    }
    $bin = base64_decode(substr($stored, 3), true);
    if ($bin === false || strlen($bin) < 29) {
        return '';
    }
    $iv = substr($bin, 0, 12);
    $tag = substr($bin, 12, 16);
    $ct = substr($bin, 28);
    $plain = openssl_decrypt($ct, 'aes-256-gcm', hr_hunt_chat_key(), OPENSSL_RAW_DATA, $iv, $tag);
    return $plain === false ? '' : $plain;
}

function hr_chat_is_provider(string $role): bool
{
    return in_array($role, ['agent', 'dealer', 'company', 'admin'], true);
}

function hr_chat_is_seeker(string $role): bool
{
    return in_array($role, ['user', 'tenant'], true);
}

function hr_chat_require_seeker_pro(PDO $conn, int $userId, string $role): void
{
    if (!hr_chat_is_seeker($role)) {
        return;
    }
    static $cache = [];
    if (array_key_exists($userId, $cache)) {
        if (!$cache[$userId]) {
            hr_chat_json([
                'status' => 'error',
                'code' => 'TENANT_PAYMENT_REQUIRED',
                'message' => 'Subscribe to Tenant Pro to open encrypted House Hunt chat.',
            ], 402);
        }
        return;
    }
    $ok = function_exists('hr_tenant_pro_has_access')
        ? hr_tenant_pro_has_access($conn, $userId)
        : false;
    if (!$ok) {
        try {
            $stmt = $conn->prepare(
                "SELECT status, expires_at FROM premium_contacts
                 WHERE user_id = ? AND status = 'active'
                 ORDER BY id DESC LIMIT 1"
            );
            $stmt->execute([$userId]);
            $row = $stmt->fetch(PDO::FETCH_ASSOC);
            $ok = $row
                && !empty($row['expires_at'])
                && strtotime((string) $row['expires_at']) > time();
        } catch (Throwable $e) {
            $ok = false;
        }
    }
    $cache[$userId] = $ok;
    if (!$ok) {
        hr_chat_json([
            'status' => 'error',
            'code' => 'TENANT_PAYMENT_REQUIRED',
            'message' => 'Subscribe to Tenant Pro to open encrypted House Hunt chat. Same plan as posting requests.',
        ], 402);
    }
}

function hr_chat_has_reply_cols(PDO $conn): bool
{
    static $has = null;
    if ($has !== null) {
        return $has;
    }
    try {
        $cols = $conn->query('SHOW COLUMNS FROM request_agent_messages')->fetchAll(PDO::FETCH_COLUMN);
        $set = array_map('strtolower', array_map('strval', $cols ?: []));
        $has = in_array('reply_to_id', $set, true) && in_array('reply_preview', $set, true);
    } catch (Throwable $e) {
        $has = false;
    }
    return $has;
}

function hr_chat_ensure_indexes(PDO $conn): void
{
    static $done = false;
    if ($done) {
        return;
    }
    $done = true;
    try {
        $conn->exec(
            'CREATE INDEX idx_ram_req_parties ON request_agent_messages (request_id, sender_id, receiver_id)'
        );
    } catch (Throwable $e) {
    }
    try {
        $conn->exec(
            'CREATE INDEX idx_ram_receiver_unread ON request_agent_messages (receiver_id, is_read, request_id)'
        );
    } catch (Throwable $e) {
    }
    try {
        $conn->exec(
            'CREATE INDEX idx_ram_created ON request_agent_messages (created_at)'
        );
    } catch (Throwable $e) {
    }
    try {
        $conn->exec('ALTER TABLE request_agent_messages ADD COLUMN reply_to_id INT NULL DEFAULT NULL');
    } catch (Throwable $e) {
    }
    try {
        $conn->exec('ALTER TABLE request_agent_messages ADD COLUMN reply_preview VARCHAR(180) NULL');
    } catch (Throwable $e) {
    }
}

function hr_chat_format_message(array $row): array
{
    $times = hr_chat_format_time(isset($row['created_at']) ? (string) $row['created_at'] : null);
    $replyTo = (int) ($row['reply_to_id'] ?? 0);
    $replyPreview = trim((string) ($row['reply_preview'] ?? ''));
    return [
        'id' => (int) ($row['id'] ?? 0),
        'request_id' => (int) ($row['request_id'] ?? 0),
        'sender_id' => (int) ($row['sender_id'] ?? 0),
        'receiver_id' => (int) ($row['receiver_id'] ?? 0),
        'sender_name' => (string) ($row['sender_name'] ?? ''),
        'message' => hr_hunt_decrypt((string) ($row['message'] ?? '')),
        'is_read' => (int) ($row['is_read'] ?? 0),
        'reply_to_id' => $replyTo > 0 ? $replyTo : null,
        'reply_preview' => $replyPreview !== '' ? $replyPreview : null,
        'created_at' => $times['created_at'],
        'created_at_iso' => $times['created_at_iso'],
        'created_at_unix' => $times['created_at_unix'],
    ];
}

function hr_chat_user_exists(PDO $conn, int $userId): bool
{
    if ($userId < 1) {
        return false;
    }
    $stmt = $conn->prepare('SELECT id FROM users WHERE id = ? LIMIT 1');
    $stmt->execute([$userId]);
    return (bool) $stmt->fetchColumn();
}

global $conn;
if (!isset($conn) || !($conn instanceof PDO)) {
    if (class_exists('Database')) {
        try {
            $conn = (new Database())->connect();
        } catch (Throwable $e) {
            hr_chat_json(['status' => 'error', 'message' => 'Database connection failed'], 500);
        }
    }
}
if (!($conn instanceof PDO)) {
    hr_chat_json(['status' => 'error', 'message' => 'Database connection failed'], 500);
}

try {
    $conn->exec("SET time_zone = '+02:00'"); // Zambia CAT
} catch (Throwable $e) {
}

try {
    hr_ac_ensure_tables($conn);
    hr_chat_ensure_indexes($conn);
} catch (Throwable $e) {
    hr_chat_json([
        'status' => 'error',
        'message' => 'Could not prepare chat tables.',
    ], 500);
}

$ip = hr_chat_ip();
if (class_exists('RateLimiter')) {
    $limiter = new RateLimiter(120, 60);
    if (!$limiter->check($ip . '_house_hunt_chat')) {
        hr_chat_json(['status' => 'error', 'message' => 'Too many requests. Please slow down.'], 429);
    }
}

$authUser = authorize(['agent', 'dealer', 'company', 'user', 'tenant', 'admin']);
$authId = (int) ($authUser['id'] ?? 0);
$authRole = strtolower(trim((string) ($authUser['role'] ?? '')));
if ($authId < 1) {
    hr_chat_json(['status' => 'error', 'message' => 'Unauthorized'], 401);
}
if ($authRole === 'tenant') {
    $authRole = 'user';
}

if (class_exists('RateLimiter')) {
    $userLimiter = new RateLimiter(180, 60);
    if (!$userLimiter->check('hh_chat_user_' . $authId)) {
        hr_chat_json(['status' => 'error', 'message' => 'Too many requests. Please slow down.'], 429);
    }
}

$raw = file_get_contents('php://input');
$data = json_decode($raw ?: '[]', true);
if (!is_array($data)) {
    $data = $_POST;
}
$action = trim((string) ($data['action'] ?? ''));
if ($action === '' || strlen($action) > 40) {
    hr_chat_json(['status' => 'error', 'message' => 'Invalid action']);
}

$serverNow = hr_chat_format_time(date('Y-m-d H:i:s'));

try {
    if ($action === 'list_requests') {
        if (!hr_chat_is_provider($authRole)) {
            hr_chat_json(['status' => 'error', 'message' => 'Landlords, agents, and companies only'], 403);
        }

        $stmt = $conn->prepare(
            "SELECT tr.id,
                    tr.user_id,
                    tr.message,
                    tr.property_type,
                    tr.location,
                    tr.budget,
                    tr.created_at,
                    u.name AS seeker_name,
                    COALESCE(conv.unread, 0) AS unread,
                    COALESCE(conv.reply_count, 0) AS reply_count,
                    conv.last_at,
                    lm.message AS last_message_enc
             FROM tenant_requests tr
             JOIN users u ON u.id = tr.user_id
             LEFT JOIN (
                SELECT request_id,
                       MAX(id) AS last_id,
                       MAX(created_at) AS last_at,
                       COUNT(*) AS reply_count,
                       SUM(CASE WHEN receiver_id = ? AND is_read = 0 THEN 1 ELSE 0 END) AS unread
                FROM request_agent_messages
                WHERE sender_id = ? OR receiver_id = ?
                GROUP BY request_id
             ) conv ON conv.request_id = tr.id
             LEFT JOIN request_agent_messages lm ON lm.id = conv.last_id
             ORDER BY
                (CASE WHEN COALESCE(conv.reply_count, 0) > 0 THEN 1 ELSE 0 END) DESC,
                COALESCE(conv.last_at, tr.created_at) DESC
             LIMIT 50"
        );
        $stmt->execute([$authId, $authId, $authId]);
        $rows = $stmt->fetchAll(PDO::FETCH_ASSOC) ?: [];

        foreach ($rows as &$row) {
            $msg = trim((string) ($row['message'] ?? ''));
            $ptype = trim((string) ($row['property_type'] ?? ''));
            $snippet = $msg !== '' ? mb_substr($msg, 0, 80) : 'House-hunt request';
            if ($ptype !== '' && strtolower($ptype) !== 'any') {
                $snippet = $ptype . ': ' . $snippet;
            }
            $times = hr_chat_format_time((string) ($row['created_at'] ?? ''));
            $lastEnc = (string) ($row['last_message_enc'] ?? '');
            $lastPlain = $lastEnc !== '' ? hr_hunt_decrypt($lastEnc) : '';
            if (strlen($lastPlain) > 80) {
                $lastPlain = substr($lastPlain, 0, 77) . '...';
            }
            $lastRaw = !empty($row['last_at']) ? (string) $row['last_at'] : (string) ($row['created_at'] ?? '');
            $lastTimes = hr_chat_format_time($lastRaw);
            $replyCount = (int) ($row['reply_count'] ?? 0);
            $row['title'] = $snippet;
            $row['description'] = $msg;
            $row['created_at'] = $times['created_at'];
            $row['created_at_iso'] = $times['created_at_iso'];
            $row['created_at_unix'] = $times['created_at_unix'];
            $row['last_message'] = $lastPlain;
            $row['last_at'] = $lastTimes['created_at'];
            $row['last_at_iso'] = $lastTimes['created_at_iso'];
            $row['last_at_unix'] = $lastTimes['created_at_unix'];
            $row['reply_count'] = $replyCount;
            $row['has_replied'] = $replyCount > 0;
            $row['unread'] = (int) ($row['unread'] ?? 0);
            $row['encrypted'] = true;
            unset($row['last_message_enc']);
        }
        unset($row);

        hr_chat_json([
            'status' => 'success',
            'data' => $rows,
            'encrypted' => true,
            'server_time' => $serverNow['created_at'],
            'server_time_iso' => $serverNow['created_at_iso'],
            'server_time_unix' => $serverNow['created_at_unix'],
            'timezone' => 'Africa/Lusaka',
        ]);
    }

    if ($action === 'list_my_threads') {
        hr_chat_require_seeker_pro($conn, $authId, $authRole);
        if (!hr_chat_is_seeker($authRole) && $authRole !== 'admin') {
            hr_chat_json(['status' => 'error', 'message' => 'Clients only'], 403);
        }

        // One pass: latest message per (request, peer) without 3 correlated subqueries.
        $stmt = $conn->prepare(
            "SELECT x.request_id,
                    x.peer_user_id,
                    x.last_id,
                    x.last_at,
                    x.unread,
                    tr.message,
                    tr.property_type,
                    tr.location,
                    tr.budget,
                    tr.created_at AS request_created_at,
                    peer.name AS peer_name,
                    peer.role AS peer_role,
                    lm.message AS last_message_enc
             FROM (
                SELECT request_id,
                       IF(sender_id = ?, receiver_id, sender_id) AS peer_user_id,
                       MAX(id) AS last_id,
                       MAX(created_at) AS last_at,
                       SUM(CASE WHEN receiver_id = ? AND is_read = 0 THEN 1 ELSE 0 END) AS unread
                FROM request_agent_messages
                WHERE sender_id = ? OR receiver_id = ?
                GROUP BY request_id, IF(sender_id = ?, receiver_id, sender_id)
             ) x
             JOIN tenant_requests tr ON tr.id = x.request_id
             JOIN users peer ON peer.id = x.peer_user_id
             JOIN request_agent_messages lm ON lm.id = x.last_id
             ORDER BY (CASE WHEN x.unread > 0 THEN 1 ELSE 0 END) DESC, x.last_at DESC
             LIMIT 50"
        );
        $stmt->execute([$authId, $authId, $authId, $authId, $authId]);
        $rows = $stmt->fetchAll(PDO::FETCH_ASSOC) ?: [];
        foreach ($rows as &$row) {
            $enc = (string) ($row['last_message_enc'] ?? '');
            $plain = $enc !== '' ? hr_hunt_decrypt($enc) : '';
            if (strlen($plain) > 80) {
                $plain = substr($plain, 0, 77) . '...';
            }
            $msgTimes = hr_chat_format_time((string) ($row['last_at'] ?? ''));
            $reqTimes = hr_chat_format_time((string) ($row['request_created_at'] ?? ''));
            $msg = trim((string) ($row['message'] ?? ''));
            $row['last_message'] = $plain;
            $row['last_at'] = $msgTimes['created_at'];
            $row['last_at_iso'] = $msgTimes['created_at_iso'];
            $row['last_at_unix'] = $msgTimes['created_at_unix'];
            $row['request_created_at'] = $reqTimes['created_at'];
            $row['request_created_at_iso'] = $reqTimes['created_at_iso'];
            $row['request_created_at_unix'] = $reqTimes['created_at_unix'];
            $row['title'] = $msg !== '' ? mb_substr($msg, 0, 80) : 'House Hunt chat';
            $row['id'] = (int) ($row['request_id'] ?? 0);
            $row['seeker_name'] = $row['peer_name'] ?? 'Contact';
            $row['unread'] = (int) ($row['unread'] ?? 0);
            $row['encrypted'] = true;
            unset($row['last_message_enc']);
        }
        unset($row);

        hr_chat_json([
            'status' => 'success',
            'data' => $rows,
            'encrypted' => true,
            'server_time' => $serverNow['created_at'],
            'server_time_iso' => $serverNow['created_at_iso'],
            'server_time_unix' => $serverNow['created_at_unix'],
            'timezone' => 'Africa/Lusaka',
        ]);
    }

    if ($action === 'get_messages') {
        hr_chat_require_seeker_pro($conn, $authId, $authRole);

        $requestId = (int) ($data['request_id'] ?? 0);
        $peerId = (int) ($data['peer_id'] ?? $data['agent_id'] ?? 0);
        $afterId = max(0, (int) ($data['after_id'] ?? 0));
        $markRead = !isset($data['mark_read']) || (int) $data['mark_read'] !== 0;

        if ($requestId < 1) {
            hr_chat_json(['status' => 'error', 'message' => 'request_id required']);
        }

        $req = $conn->prepare(
            'SELECT id, user_id, message, location, created_at FROM tenant_requests WHERE id = ? LIMIT 1'
        );
        $req->execute([$requestId]);
        $request = $req->fetch(PDO::FETCH_ASSOC);
        if (!$request) {
            hr_chat_json(['status' => 'error', 'message' => 'Request not found'], 404);
        }
        $ownerId = (int) $request['user_id'];

        if (hr_chat_is_provider($authRole)) {
            $peerId = $ownerId;
        } elseif ($authId === $ownerId) {
            if ($peerId < 1) {
                $last = $conn->prepare(
                    'SELECT sender_id FROM request_agent_messages
                     WHERE request_id = ? AND sender_id <> ?
                     ORDER BY id DESC LIMIT 1'
                );
                $last->execute([$requestId, $authId]);
                $peerId = (int) ($last->fetchColumn() ?: 0);
            } elseif ($peerId === $authId || !hr_chat_user_exists($conn, $peerId)) {
                hr_chat_json(['status' => 'error', 'message' => 'Invalid peer'], 400);
            }
        } elseif (hr_chat_is_seeker($authRole)) {
            $peerId = $ownerId;
        } else {
            hr_chat_json(['status' => 'error', 'message' => 'Not allowed'], 403);
        }

        $fullRequestMsg = trim((string) ($request['message'] ?? ''));
        $requestLocation = trim((string) ($request['location'] ?? ''));

        if ($peerId < 1) {
            $reqTimes = hr_chat_format_time((string) ($request['created_at'] ?? ''));
            hr_chat_json([
                'status' => 'success',
                'request_id' => $requestId,
                'peer_user_id' => null,
                'request_message' => $fullRequestMsg,
                'request_location' => $requestLocation,
                'request_preview' => $fullRequestMsg,
                'data' => [],
                'max_id' => 0,
                'encrypted' => true,
                'timezone' => 'Africa/Lusaka',
                'request_created_at' => $reqTimes['created_at'],
                'server_time' => $serverNow['created_at'],
                'server_time_iso' => $serverNow['created_at_iso'],
                'server_time_unix' => $serverNow['created_at_unix'],
            ]);
        }

        $replySelect = hr_chat_has_reply_cols($conn)
            ? 'm.reply_to_id, m.reply_preview,'
            : 'NULL AS reply_to_id, NULL AS reply_preview,';
        if ($afterId > 0) {
            $stmt = $conn->prepare(
                "SELECT m.id, m.request_id, m.sender_id, m.receiver_id, m.message, m.is_read, m.created_at,
                        $replySelect u.name AS sender_name
                 FROM request_agent_messages m
                 JOIN users u ON u.id = m.sender_id
                 WHERE m.request_id = ?
                   AND m.id > ?
                   AND ((m.sender_id = ? AND m.receiver_id = ?) OR (m.sender_id = ? AND m.receiver_id = ?))
                 ORDER BY m.id ASC
                 LIMIT 100"
            );
            $stmt->execute([$requestId, $afterId, $authId, $peerId, $peerId, $authId]);
        } else {
            $stmt = $conn->prepare(
                "SELECT m.id, m.request_id, m.sender_id, m.receiver_id, m.message, m.is_read, m.created_at,
                        $replySelect u.name AS sender_name
                 FROM request_agent_messages m
                 JOIN users u ON u.id = m.sender_id
                 WHERE m.request_id = ?
                   AND ((m.sender_id = ? AND m.receiver_id = ?) OR (m.sender_id = ? AND m.receiver_id = ?))
                 ORDER BY m.id ASC
                 LIMIT 200"
            );
            $stmt->execute([$requestId, $authId, $peerId, $peerId, $authId]);
        }

        $rawMessages = $stmt->fetchAll(PDO::FETCH_ASSOC) ?: [];
        $messages = [];
        $maxId = $afterId;
        foreach ($rawMessages as $row) {
            $formatted = hr_chat_format_message($row);
            $messages[] = $formatted;
            if ($formatted['id'] > $maxId) {
                $maxId = $formatted['id'];
            }
        }

        if ($markRead && ($afterId === 0 || $messages !== [])) {
            $conn->prepare(
                'UPDATE request_agent_messages SET is_read = 1
                 WHERE request_id = ? AND receiver_id = ? AND sender_id = ? AND is_read = 0'
            )->execute([$requestId, $authId, $peerId]);
        }

        $peerName = null;
        if ($afterId === 0) {
            $pn = $conn->prepare('SELECT name FROM users WHERE id = ? LIMIT 1');
            $pn->execute([$peerId]);
            $peerName = $pn->fetchColumn() ?: null;
        }

        $reqTimes = hr_chat_format_time((string) ($request['created_at'] ?? ''));
        $out = [
            'status' => 'success',
            'request_id' => $requestId,
            'peer_user_id' => $peerId,
            'request_message' => $fullRequestMsg,
            'request_location' => $requestLocation,
            'request_preview' => $fullRequestMsg,
            'data' => $messages,
            'max_id' => $maxId,
            'incremental' => $afterId > 0,
            'encrypted' => true,
            'timezone' => 'Africa/Lusaka',
            'request_created_at' => $reqTimes['created_at'],
            'request_created_at_iso' => $reqTimes['created_at_iso'],
            'request_created_at_unix' => $reqTimes['created_at_unix'],
            'server_time' => $serverNow['created_at'],
            'server_time_iso' => $serverNow['created_at_iso'],
            'server_time_unix' => $serverNow['created_at_unix'],
        ];
        if ($peerName !== null) {
            $out['peer_name'] = $peerName;
        }
        hr_chat_json($out);
    }

    if ($action === 'send_message') {
        hr_chat_require_seeker_pro($conn, $authId, $authRole);

        if (class_exists('RateLimiter')) {
            $sendLimiter = new RateLimiter(30, 60);
            if (!$sendLimiter->check('hh_chat_send_' . $authId)) {
                hr_chat_json(['status' => 'error', 'message' => 'Sending too fast. Please wait.'], 429);
            }
        }

        $requestId = (int) ($data['request_id'] ?? 0);
        $message = trim((string) ($data['message'] ?? ''));
        $peerId = (int) ($data['peer_id'] ?? $data['agent_id'] ?? 0);
        $replyToId = (int) ($data['reply_to_id'] ?? 0);
        $replyPreview = trim((string) ($data['reply_preview'] ?? ''));
        if ($replyPreview !== '') {
            $replyPreview = mb_substr($replyPreview, 0, 160);
        }
        if ($requestId < 1 || $message === '') {
            hr_chat_json(['status' => 'error', 'message' => 'request_id and message are required']);
        }
        if (mb_strlen($message) > 2000) {
            hr_chat_json(['status' => 'error', 'message' => 'Message is too long']);
        }

        $req = $conn->prepare('SELECT id, user_id FROM tenant_requests WHERE id = ? LIMIT 1');
        $req->execute([$requestId]);
        $request = $req->fetch(PDO::FETCH_ASSOC);
        if (!$request) {
            hr_chat_json(['status' => 'error', 'message' => 'Request not found'], 404);
        }
        $ownerId = (int) $request['user_id'];

        if (hr_chat_is_provider($authRole)) {
            $receiverId = $ownerId;
        } elseif ($authId === $ownerId) {
            if ($peerId < 1) {
                $last = $conn->prepare(
                    'SELECT sender_id FROM request_agent_messages
                     WHERE request_id = ? AND sender_id <> ?
                     ORDER BY id DESC LIMIT 1'
                );
                $last->execute([$requestId, $authId]);
                $peerId = (int) ($last->fetchColumn() ?: 0);
            }
            if ($peerId < 1 || $peerId === $authId || !hr_chat_user_exists($conn, $peerId)) {
                hr_chat_json([
                    'status' => 'error',
                    'message' => 'Pick someone to message, or wait for a reply on your request.',
                ], 400);
            }
            $receiverId = $peerId;
        } elseif (hr_chat_is_seeker($authRole)) {
            if ($ownerId === $authId) {
                hr_chat_json(['status' => 'error', 'message' => 'Cannot message yourself'], 400);
            }
            $receiverId = $ownerId;
        } else {
            hr_chat_json(['status' => 'error', 'message' => 'Not allowed'], 403);
        }

        if ($receiverId === $authId || $receiverId < 1) {
            hr_chat_json(['status' => 'error', 'message' => 'Invalid recipient'], 400);
        }

        if ($replyToId > 0) {
            $chk = $conn->prepare(
                'SELECT id FROM request_agent_messages WHERE id = ? AND request_id = ? LIMIT 1'
            );
            $chk->execute([$replyToId, $requestId]);
            if (!$chk->fetchColumn()) {
                $replyToId = 0;
                $replyPreview = '';
            }
        }

        $cipher = hr_hunt_encrypt($message);
        $createdAt = date('Y-m-d H:i:s');
        try {
            $ins = $conn->prepare(
                'INSERT INTO request_agent_messages
                 (request_id, sender_id, receiver_id, message, created_at, reply_to_id, reply_preview)
                 VALUES (?, ?, ?, ?, ?, ?, ?)'
            );
            $ins->execute([
                $requestId,
                $authId,
                $receiverId,
                $cipher,
                $createdAt,
                $replyToId > 0 ? $replyToId : null,
                $replyToId > 0 && $replyPreview !== '' ? $replyPreview : null,
            ]);
        } catch (Throwable $e) {
            $ins = $conn->prepare(
                'INSERT INTO request_agent_messages (request_id, sender_id, receiver_id, message, created_at)
                 VALUES (?, ?, ?, ?, ?)'
            );
            $ins->execute([$requestId, $authId, $receiverId, $cipher, $createdAt]);
            $replyToId = 0;
            $replyPreview = '';
        }
        $newMsgId = (int) $conn->lastInsertId();
        $times = hr_chat_format_time($createdAt);

        $senderName = 'Someone';
        $senderRole = $authRole;
        // Push in background-ish: skip schema ALTERs (slow) every send.
        try {
            $nameStmt = $conn->prepare('SELECT name, role FROM users WHERE id = ? LIMIT 1');
            $nameStmt->execute([$authId]);
            $senderRow = $nameStmt->fetch(PDO::FETCH_ASSOC) ?: [];
            $senderName = trim((string) ($senderRow['name'] ?? 'Someone'));
            $senderRole = strtolower(trim((string) ($senderRow['role'] ?? $authRole)));
            if (in_array($senderRole, ['agent', 'dealer', 'company'], true)) {
                $label = $senderRole === 'agent' ? 'Agent' : ($senderRole === 'company' ? 'Company' : 'Landlord');
                $senderName .= ' (' . $label . ')';
            }

            // Firebase Firestore realtime fan-out (same project as FCM / moving).
            $fsHelper = __DIR__ . '/../house_hunt/firestore_chat_sync.php';
            if (!is_file($fsHelper)) {
                $fsHelper = __DIR__ . '/firestore_chat_sync.php';
            }
            if (is_file($fsHelper)) {
                require_once $fsHelper;
                if (function_exists('hr_hunt_fs_publish_message')) {
                    hr_hunt_fs_publish_message([
                        'id' => $newMsgId,
                        'request_id' => $requestId,
                        'sender_id' => $authId,
                        'receiver_id' => $receiverId,
                        'sender_name' => $senderName,
                        'message' => $message,
                        'reply_to_id' => $replyToId > 0 ? $replyToId : 0,
                        'reply_preview' => $replyPreview,
                        'created_at' => $times['created_at'],
                        'created_at_iso' => $times['created_at_iso'],
                        'created_at_unix' => $times['created_at_unix'],
                    ]);
                }
            }

            $snippet = $message;
            if (mb_strlen($snippet) > 100) {
                $snippet = mb_substr($snippet, 0, 97) . '...';
            }

            $pushTitle = hr_chat_is_provider($senderRole)
                ? 'New House Hunt message'
                : 'New reply on your House Hunt chat';
            $pushBody = $senderName . ': ' . $snippet;

            $recvRoleStmt = $conn->prepare('SELECT role FROM users WHERE id = ? LIMIT 1');
            $recvRoleStmt->execute([$receiverId]);
            $recvRole = strtolower(trim((string) ($recvRoleStmt->fetchColumn() ?: 'user')));
            if ($recvRole === 'tenant') {
                $recvRole = 'user';
            }
            $notifTargetRole = in_array($recvRole, ['dealer', 'agent', 'company'], true)
                ? $recvRole
                : 'user';

            $notificationId = 0;
            try {
                $notifStmt = $conn->prepare(
                    "INSERT INTO notifications (title, message, type, target_role, is_active, created_by, target_user_id)
                     VALUES (?, ?, 'info', ?, 1, ?, ?)"
                );
                $notifStmt->execute([$pushTitle, $pushBody, $notifTargetRole, $authId, $receiverId]);
                $notificationId = (int) $conn->lastInsertId();
            } catch (Throwable $e) {
                // Optional column may be missing — push still works.
            }

            $firebasePushFile = dirname(__DIR__) . '/notifications/firebase_push.php';
            if (is_file($firebasePushFile)) {
                require_once $firebasePushFile;
                if (function_exists('sendFirebaseNotificationToUserIds')) {
                    $route = in_array($recvRole, ['dealer', 'agent', 'company'], true)
                        ? '/dealer-dashboard'
                        : '/tenant-requests';
                    sendFirebaseNotificationToUserIds(
                        $conn,
                        [$receiverId],
                        $pushTitle,
                        $pushBody,
                        [
                            'id' => (string) $notificationId,
                            'notification_id' => (string) $notificationId,
                            'type' => 'house_hunt_chat',
                            'request_id' => (string) $requestId,
                            'message_id' => (string) $newMsgId,
                            'sender_id' => (string) $authId,
                            'receiver_id' => (string) $receiverId,
                            'peer_id' => (string) $authId,
                            'created_at' => $times['created_at'],
                            'created_at_unix' => (string) $times['created_at_unix'],
                            'target_user_id' => (string) $receiverId,
                            'click_action' => 'FLUTTER_NOTIFICATION_CLICK',
                            'route' => $route,
                        ]
                    );
                }
            }
        } catch (Throwable $notifyErr) {
            error_log('house_hunt chat notify: ' . $notifyErr->getMessage());
        }

        hr_chat_json([
            'status' => 'success',
            'message' => 'Sent',
            'id' => $newMsgId,
            'encrypted' => true,
            'timezone' => 'Africa/Lusaka',
            'data' => [
                'id' => $newMsgId,
                'request_id' => $requestId,
                'sender_id' => $authId,
                'receiver_id' => $receiverId,
                'sender_name' => $senderName,
                'message' => $message,
                'is_read' => 0,
                'reply_to_id' => $replyToId > 0 ? $replyToId : null,
                'reply_preview' => $replyToId > 0 && $replyPreview !== '' ? $replyPreview : null,
                'created_at' => $times['created_at'],
                'created_at_iso' => $times['created_at_iso'],
                'created_at_unix' => $times['created_at_unix'],
            ],
            'server_time' => $serverNow['created_at'],
            'server_time_iso' => $serverNow['created_at_iso'],
            'server_time_unix' => $serverNow['created_at_unix'],
        ]);
    }

    hr_chat_json(['status' => 'error', 'message' => 'Invalid action']);
} catch (Throwable $e) {
    error_log('house_hunt request_chat: ' . $e->getMessage());
    hr_chat_json([
        'status' => 'error',
        'message' => 'Server error loading house-hunt chat. Please try again.',
    ], 500);
}

<?php
/**
 * Lipila Async Webhook Callback Receiver (Rent Savings Only)
 * URL: https://houseforrent.site/api/lipila/webhook.php
 *
 * Security protections (StandardWebhooks spec + Bank-grade hardening):
 * - POST-only, strict 64KB max payload, security headers
 * - Per-IP rate limiting (60 req/min)
 * - StandardWebhooks HMAC-SHA256 verification (`webhook-id`, `webhook-timestamp`, `webhook-signature`)
 * - 5-minute replay attack window (300s timestamp tolerance)
 * - Key rotation support (space-delimited `v1,...` signatures) + constant-time `hash_equals`
 * - Event idempotency (`webhook-id` deduplication)
 * - Direct re-verification against Lipila API (`checkCollectionStatus` / `checkDisbursementStatus`)
 * - Atomic DB credit with `SELECT ... FOR UPDATE` row locking
 */
header('Content-Type: application/json; charset=UTF-8');
header('X-Content-Type-Options: nosniff');
header('X-Frame-Options: DENY');
header('Cache-Control: no-store');

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'POST') {
    http_response_code(405);
    echo json_encode(['status' => 'error', 'message' => 'Method not allowed']);
    exit;
}

foreach ([
    __DIR__ . '/../../config/config.php',
    __DIR__ . '/../../house/config/config.php',
] as $cfg) {
    if (is_file($cfg)) {
        require_once $cfg;
        break;
    }
}
require_once __DIR__ . '/LipilaAPI.php';

// Guarded per-IP rate limiting
foreach ([
    __DIR__ . '/../../php_backend/api/includes/RateLimiter.php',
    __DIR__ . '/../../house/includes/RateLimiter.php',
] as $rlPath) {
    if (is_file($rlPath)) {
        require_once $rlPath;
        break;
    }
}
if (class_exists('RateLimiter')) {
    try {
        $ip = trim((string) ($_SERVER['REMOTE_ADDR'] ?? 'unknown'));
        $limiter = new RateLimiter(60, 60);
        if (!$limiter->check('lipila_webhook_' . $ip)) {
            http_response_code(429);
            echo json_encode(['status' => 'error', 'message' => 'Too many requests']);
            exit;
        }
    } catch (Throwable $e) {
        // Ignore storage issues.
    }
}

// Read exact raw bytes (never re-serialize before signature check)
$rawBody = (string) file_get_contents('php://input', false, null, 0, 65536);

function lipila_get_header(string $name): string
{
    $serverKey = 'HTTP_' . strtoupper(str_replace('-', '_', $name));
    if (!empty($_SERVER[$serverKey])) {
        return trim((string) $_SERVER[$serverKey]);
    }
    if (function_exists('getallheaders')) {
        foreach (getallheaders() as $k => $v) {
            if (strcasecmp((string) $k, $name) === 0) {
                return trim((string) $v);
            }
        }
    }
    return '';
}

$webhookId = lipila_get_header('webhook-id');
$webhookTimestamp = lipila_get_header('webhook-timestamp');
$webhookSignature = lipila_get_header('webhook-signature');

// Enforce StandardWebhooks HMAC-SHA256 verification when LIPILA_WEBHOOK_SECRET is configured
$configuredSecret = defined('LIPILA_WEBHOOK_SECRET')
    ? trim((string) LIPILA_WEBHOOK_SECRET)
    : trim((string) (getenv('LIPILA_WEBHOOK_SECRET') ?: ''));

if (
    $configuredSecret !== '' &&
    $configuredSecret !== 'YOUR_LIPILA_WEBHOOK_SECRET' &&
    $configuredSecret !== 'your-lipila-webhook-secret'
) {
    if ($webhookId === '' || $webhookTimestamp === '' || $webhookSignature === '' || !ctype_digit($webhookTimestamp)) {
        http_response_code(401);
        echo json_encode(['status' => 'error', 'message' => 'Missing webhook signature headers']);
        exit;
    }

    // Step 2: Replay attack prevention (5-minute tolerance = 300 seconds)
    if (abs(time() - (int) $webhookTimestamp) > 300) {
        http_response_code(401);
        echo json_encode(['status' => 'error', 'message' => 'Webhook timestamp expired']);
        exit;
    }

    // Step 3 & 4: Base64-decode secret (strip optional whsec_ prefix) & compute v1 HMAC-SHA256
    $secretBase64 = strpos($configuredSecret, 'whsec_') === 0
        ? substr($configuredSecret, 6)
        : $configuredSecret;
    $keyBytes = base64_decode($secretBase64, true);
    if ($keyBytes === false || $keyBytes === '') {
        $keyBytes = $configuredSecret;
    }

    $signedPayload = $webhookId . '.' . $webhookTimestamp . '.' . $rawBody;
    $expectedSig = 'v1,' . base64_encode(hash_hmac('sha256', $signedPayload, $keyBytes, true));

    // Step 5: Constant-time comparison across space-delimited signatures (supports key rotation)
    $validSig = false;
    foreach (preg_split('/\s+/', $webhookSignature) ?: [] as $sig) {
        $sig = trim((string) $sig);
        if ($sig !== '' && hash_equals($expectedSig, $sig)) {
            $validSig = true;
            break;
        }
    }

    if (!$validSig) {
        http_response_code(401);
        echo json_encode(['status' => 'error', 'message' => 'Invalid webhook signature']);
        exit;
    }
}

$payload = json_decode($rawBody, true);
if (!is_array($payload)) {
    http_response_code(400);
    echo json_encode(['status' => 'error', 'message' => 'Invalid JSON']);
    exit;
}

// Support both flat payloads and wrapped {"type":"...", "data":{...}} StandardWebhooks payloads
$eventData = (isset($payload['data']) && is_array($payload['data'])) ? $payload['data'] : $payload;
$referenceId = trim((string) ($eventData['referenceId'] ?? $eventData['reference'] ?? $payload['referenceId'] ?? ''));

if ($referenceId === '' || !preg_match('/^(LPL-SAV-\d+-[a-f0-9]{10}|LPL-WD-\d+-[A-F0-9]{8}|LPL-AUTO-\d+-[A-F0-9]{8})$/i', $referenceId)) {
    http_response_code(400);
    echo json_encode(['status' => 'error', 'message' => 'Invalid referenceId']);
    exit;
}

$lipila = new LipilaAPI();
if (!$lipila->isConfigured()) {
    http_response_code(503);
    echo json_encode(['status' => 'error', 'message' => 'Gateway not configured']);
    exit;
}

// Always re-verify status directly with Lipila API as a second layer of defense
$isDeposit = (stripos($referenceId, 'LPL-SAV-') === 0);
$verified = $isDeposit
    ? $lipila->checkCollectionStatus($referenceId)
    : $lipila->checkDisbursementStatus($referenceId);
$eventStatus = LipilaAPI::normalizeStatus($eventData['status'] ?? ($payload['status'] ?? ''));
$verifiedStatus = !empty($verified['ok']) ? LipilaAPI::normalizeStatus($verified['status'] ?? '') : 'pending';
$normStatus = $verifiedStatus !== 'pending' ? $verifiedStatus : $eventStatus;
$providerRef = trim((string) ($verified['identifier'] ?? $eventData['identifier'] ?? $referenceId));

$signatureVerified = (
    $configuredSecret !== '' &&
    $configuredSecret !== 'YOUR_LIPILA_WEBHOOK_SECRET' &&
    $configuredSecret !== 'your-lipila-webhook-secret'
);

if (empty($verified['ok']) && !$signatureVerified) {
    http_response_code(202);
    echo json_encode(['status' => 'ignored', 'message' => 'Verification pending']);
    exit;
}

try {
    $pdo = new PDO(
        'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
        DB_USER,
        DB_PASS,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );

    // Idempotency: deduplicate by webhook-id so retries are never processed twice
    if ($webhookId !== '') {
        try {
            $pdo->exec("
                CREATE TABLE IF NOT EXISTS lipila_webhook_events (
                    webhook_id VARCHAR(128) PRIMARY KEY,
                    reference_id VARCHAR(128) NOT NULL,
                    status VARCHAR(32) NOT NULL,
                    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
            ");
            $dup = $pdo->prepare('SELECT webhook_id FROM lipila_webhook_events WHERE webhook_id = ? LIMIT 1');
            $dup->execute([$webhookId]);
            if ($dup->fetch()) {
                http_response_code(200);
                echo json_encode(['status' => 'ok', 'duplicate' => true, 'referenceId' => $referenceId]);
                exit;
            }
        } catch (Throwable $e) {
            // Continue safely; row-level FOR UPDATE check below still enforces idempotency.
        }
    }

    if ($isDeposit) {
        $pdo->beginTransaction();
        $stmt = $pdo->prepare(
            "SELECT id, account_id, tenant_id, amount, status, lock_days, lock_until
               FROM rent_savings_transactions
              WHERE reference = ? AND type = 'deposit'
              LIMIT 1 FOR UPDATE"
        );
        $stmt->execute([$referenceId]);
        $txn = $stmt->fetch(PDO::FETCH_ASSOC);

        if ($txn) {
            if ($normStatus === 'successful' && ($txn['status'] ?? '') !== 'completed') {
                $paidAmount = (float) ($verified['amount'] ?? $eventData['amount'] ?? $txn['amount']);
                if ($paidAmount <= 0 || $paidAmount >= (float) $txn['amount'] - 0.01) {
                    $pdo->prepare(
                        "UPDATE rent_savings_transactions
                            SET status = 'completed',
                                provider_reference = ?,
                                lock_until = COALESCE(lock_until, DATE_ADD(NOW(), INTERVAL GREATEST(COALESCE(lock_days, 1), 1) DAY)),
                                updated_at = NOW()
                          WHERE id = ? AND status IN ('pending', 'processing')"
                    )->execute([$providerRef !== '' ? $providerRef : $referenceId, (int) $txn['id']]);
                }
            } elseif ($normStatus === 'failed' && in_array((string) ($txn['status'] ?? ''), ['pending', 'processing'], true)) {
                $pdo->prepare("UPDATE rent_savings_transactions SET status = 'failed', provider_reference = ?, updated_at = NOW() WHERE id = ?")
                    ->execute([$providerRef !== '' ? $providerRef : $referenceId, (int) $txn['id']]);
            }
        }
        $pdo->commit();
    } else {
        $pdo->beginTransaction();
        $stmt = $pdo->prepare(
            "SELECT id, account_id, amount, fee, status
               FROM rent_savings_transactions
              WHERE reference = ? AND type = 'withdrawal'
              LIMIT 1 FOR UPDATE"
        );
        $stmt->execute([$referenceId]);
        $txn = $stmt->fetch(PDO::FETCH_ASSOC);

        if ($txn && in_array((string) ($txn['status'] ?? ''), ['pending', 'processing'], true)) {
            if ($normStatus === 'successful') {
                $pdo->prepare("UPDATE rent_savings_transactions SET status = 'completed' WHERE id = ?")
                    ->execute([(int) $txn['id']]);
            } elseif ($normStatus === 'failed') {
                $pdo->prepare("UPDATE rent_savings_transactions SET status = 'failed' WHERE id = ?")
                    ->execute([(int) $txn['id']]);
            }
        }
        $pdo->commit();
    }

    if ($webhookId !== '') {
        try {
            $pdo->prepare('INSERT IGNORE INTO lipila_webhook_events (webhook_id, reference_id, status) VALUES (?, ?, ?)')
                ->execute([$webhookId, $referenceId, $normStatus]);
        } catch (Throwable $e) {
        }
    }

    http_response_code(200);
    echo json_encode([
        'status' => 'ok',
        'referenceId' => $referenceId,
        'verified_status' => $normStatus,
    ]);
} catch (Throwable $e) {
    if (isset($pdo) && $pdo instanceof PDO && $pdo->inTransaction()) {
        $pdo->rollBack();
    }
    error_log('Lipila webhook error: ' . $e->getMessage());
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Service temporarily unavailable']);
}

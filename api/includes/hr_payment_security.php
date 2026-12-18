<?php
/**
 * Shared payment / identity security helpers (bank-grade binding).
 * Never activate a paid benefit for a client-claimed user_id alone —
 * the transactions.reference row is the source of truth.
 */

if (!function_exists('hr_sec_json_exit')) {
    function hr_sec_json_exit(array $payload, int $code = 200): void
    {
        http_response_code($code);
        if (!headers_sent()) {
            header('Content-Type: application/json; charset=UTF-8');
        }
        echo json_encode($payload);
        exit;
    }
}

if (!function_exists('hr_sec_bearer_user')) {
    /**
     * @return array{id:int,role:string}|null
     */
    function hr_sec_bearer_user(): ?array
    {
        $authHeader = '';
        if (!empty($_SERVER['HTTP_AUTHORIZATION'])) {
            $authHeader = (string) $_SERVER['HTTP_AUTHORIZATION'];
        } elseif (!empty($_SERVER['REDIRECT_HTTP_AUTHORIZATION'])) {
            $authHeader = (string) $_SERVER['REDIRECT_HTTP_AUTHORIZATION'];
        } elseif (function_exists('getallheaders')) {
            foreach (getallheaders() as $name => $value) {
                if (strcasecmp((string) $name, 'Authorization') === 0) {
                    $authHeader = (string) $value;
                    break;
                }
            }
        }

        // No Bearer at all — never call verifyToken(); some live auth builds exit(401).
        if ($authHeader === '' || !preg_match('/^Bearer\s+\S+/i', trim($authHeader))) {
            return null;
        }

        if (!function_exists('verifyToken')) {
            foreach ([
                __DIR__ . '/../auth.php',
                __DIR__ . '/../../php_backend/api/auth.php',
                __DIR__ . '/../php_backend/api/auth.php',
            ] as $authPath) {
                if (is_file($authPath)) {
                    require_once $authPath;
                    break;
                }
            }
        }
        if (!function_exists('verifyToken')) {
            return null;
        }
        try {
            $user = verifyToken();
        } catch (Throwable $e) {
            return null;
        }
        if (!is_array($user) || empty($user['id'])) {
            return null;
        }
        return [
            'id' => (int) $user['id'],
            'role' => strtolower(trim((string) ($user['role'] ?? ''))),
        ];
    }
}

if (!function_exists('hr_sec_require_user_id')) {
    /**
     * Prefer Bearer token user id. Reject client spoofing when token present.
     * When $requireAuth is true, missing token → 401.
     */
    function hr_sec_require_user_id($claimedUserId, bool $requireAuth = true): int
    {
        $tokenUser = hr_sec_bearer_user();
        $claimed = (int) $claimedUserId;

        if ($tokenUser) {
            if ($claimed > 0 && $claimed !== (int) $tokenUser['id']) {
                hr_sec_json_exit(['status' => 'error', 'message' => 'Not authorized for this account'], 403);
            }
            return (int) $tokenUser['id'];
        }

        if ($requireAuth) {
            hr_sec_json_exit(['status' => 'error', 'message' => 'Unauthorized'], 401);
        }

        if ($claimed < 1) {
            hr_sec_json_exit(['status' => 'error', 'message' => 'User ID is required'], 400);
        }
        return $claimed;
    }
}

if (!function_exists('hr_sec_tx_owner')) {
    /**
     * Owner of a payment reference, or null if unknown.
     */
    function hr_sec_tx_owner(PDO $conn, string $reference): ?int
    {
        $reference = trim($reference);
        if ($reference === '') {
            return null;
        }
        $stmt = $conn->prepare('SELECT user_id FROM transactions WHERE reference = ? LIMIT 1');
        $stmt->execute([$reference]);
        $row = $stmt->fetch(PDO::FETCH_ASSOC);
        if ($row) {
            return (int) $row['user_id'];
        }
        try {
            $stmt2 = $conn->prepare('SELECT user_id FROM payments WHERE reference = ? LIMIT 1');
            $stmt2->execute([$reference]);
            $row2 = $stmt2->fetch(PDO::FETCH_ASSOC);
            if ($row2) {
                return (int) $row2['user_id'];
            }
        } catch (Throwable $e) {
        }
        return null;
    }
}

if (!function_exists('hr_sec_bind_payment_user')) {
    /**
     * Bank-grade verify binding:
     * - Reference MUST already exist in transactions (created at initiate/pay_page).
     * - Activation user is ALWAYS the stored owner (never client-claimed alone).
     * - If claimed user_id differs from owner → 403.
     *
     * @return int authoritative user id
     */
    function hr_sec_bind_payment_user(PDO $conn, string $reference, $claimedUserId = null): int
    {
        $reference = trim($reference);
        if ($reference === '') {
            hr_sec_json_exit(['status' => 'error', 'message' => 'Reference is required'], 400);
        }

        $owner = hr_sec_tx_owner($conn, $reference);
        if ($owner === null || $owner < 1) {
            hr_sec_json_exit([
                'status' => 'error',
                'message' => 'Unknown payment reference. Start payment from your account first.',
            ], 404);
        }

        $tokenUser = hr_sec_bearer_user();
        if ($tokenUser && (int) $tokenUser['id'] !== $owner) {
            hr_sec_json_exit(['status' => 'error', 'message' => 'Payment does not belong to this account'], 403);
        }

        $claimed = (int) $claimedUserId;
        if ($claimed > 0 && $claimed !== $owner) {
            hr_sec_json_exit(['status' => 'error', 'message' => 'Payment does not belong to this account'], 403);
        }

        return $owner;
    }
}

if (!function_exists('hr_sec_ensure_pending_owned')) {
    /**
     * Create pending tx only for THIS user, and only if reference is free.
     * Never reassign another user's reference.
     */
    function hr_sec_ensure_pending_owned(
        PDO $conn,
        int $userId,
        string $reference,
        float $amount,
        string $currency = 'ZMW',
        string $message = '',
        string $method = 'mobile-money'
    ): bool {
        $reference = trim($reference);
        if ($reference === '' || $userId < 1) {
            return false;
        }

        $owner = hr_sec_tx_owner($conn, $reference);
        if ($owner !== null) {
            return $owner === $userId;
        }

        try {
            if ($message !== '') {
                $stmt = $conn->prepare(
                    "INSERT INTO transactions (user_id, reference, amount, currency, status, payment_method, message)
                     VALUES (?, ?, ?, ?, 'pending', ?, ?)"
                );
                $stmt->execute([$userId, $reference, $amount, $currency, $method, $message]);
            } else {
                $stmt = $conn->prepare(
                    "INSERT INTO transactions (user_id, reference, amount, currency, status, payment_method)
                     VALUES (?, ?, ?, ?, 'pending', ?)"
                );
                $stmt->execute([$userId, $reference, $amount, $currency, $method]);
            }
            return true;
        } catch (Throwable $e) {
            $owner2 = hr_sec_tx_owner($conn, $reference);
            return $owner2 === $userId;
        }
    }
}

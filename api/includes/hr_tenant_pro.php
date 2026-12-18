<?php
/**
 * Tenant Pro contact access = monthly subscription (1 month).
 */
if (!defined('HR_TENANT_PRO_MONTHS')) {
    define('HR_TENANT_PRO_MONTHS', 1);
}

if (!function_exists('hr_tenant_pro_ensure_schema')) {
    function hr_tenant_pro_ensure_schema(PDO $conn): void
    {
        static $ready = false;
        if ($ready) {
            return;
        }
        try {
            $conn->exec(
                "CREATE TABLE IF NOT EXISTS premium_contacts (
                    id INT AUTO_INCREMENT PRIMARY KEY,
                    user_id INT NOT NULL,
                    transaction_reference VARCHAR(255) NOT NULL,
                    amount_paid DECIMAL(10,2) NOT NULL DEFAULT 5.00,
                    lenco_reference VARCHAR(255) NULL,
                    payment_type VARCHAR(50) NULL,
                    operator VARCHAR(50) NULL,
                    phone_number VARCHAR(20) NULL,
                    account_name VARCHAR(255) NULL,
                    operator_transaction_id VARCHAR(255) NULL,
                    status ENUM('active','inactive') DEFAULT 'active',
                    expires_at DATETIME NULL,
                    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    INDEX idx_pc_user_status (user_id, status),
                    INDEX idx_pc_expires (expires_at)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4"
            );
        } catch (Throwable $e) {
            // table may already exist
        }

        try {
            $check = $conn->query("SHOW COLUMNS FROM premium_contacts LIKE 'expires_at'");
            if ($check && !$check->fetch(PDO::FETCH_ASSOC)) {
                $conn->exec('ALTER TABLE premium_contacts ADD COLUMN expires_at DATETIME NULL AFTER status');
            }
        } catch (Throwable $e) {
            // ignore
        }

        // Convert legacy forever grants to 1 month from payment date.
        try {
            $conn->exec(
                "UPDATE premium_contacts
                 SET expires_at = DATE_ADD(created_at, INTERVAL " . (int) HR_TENANT_PRO_MONTHS . " MONTH)
                 WHERE expires_at IS NULL AND status = 'active'"
            );
            $conn->exec(
                "UPDATE premium_contacts
                 SET status = 'inactive'
                 WHERE status = 'active'
                   AND expires_at IS NOT NULL
                   AND expires_at < NOW()"
            );
        } catch (Throwable $e) {
            // ignore
        }

        $ready = true;
    }
}

if (!function_exists('hr_tenant_pro_new_expiry')) {
    /** @return string Y-m-d H:i:s */
    function hr_tenant_pro_new_expiry(?string $currentExpiry = null): string
    {
        $months = max(1, (int) HR_TENANT_PRO_MONTHS);
        $base = time();
        if ($currentExpiry) {
            $ts = strtotime($currentExpiry);
            if ($ts !== false && $ts > $base) {
                $base = $ts;
            }
        }
        return date('Y-m-d H:i:s', strtotime('+' . $months . ' month', $base));
    }
}

if (!function_exists('hr_tenant_pro_is_active_row')) {
    function hr_tenant_pro_is_active_row(?array $row): bool
    {
        if (!$row) {
            return false;
        }
        if (strtolower((string) ($row['status'] ?? '')) !== 'active') {
            return false;
        }
        $expires = $row['expires_at'] ?? null;
        if ($expires === null || $expires === '' || $expires === '0000-00-00 00:00:00') {
            return false;
        }
        return strtotime((string) $expires) > time();
    }
}

if (!function_exists('hr_tenant_pro_fetch')) {
    function hr_tenant_pro_fetch(PDO $conn, int $userId): ?array
    {
        hr_tenant_pro_ensure_schema($conn);
        $stmt = $conn->prepare(
            'SELECT id, user_id, status, expires_at, created_at, amount_paid, payment_type, operator
             FROM premium_contacts
             WHERE user_id = ?
             ORDER BY id DESC
             LIMIT 1'
        );
        $stmt->execute([$userId]);
        $row = $stmt->fetch(PDO::FETCH_ASSOC);
        return $row ?: null;
    }
}

if (!function_exists('hr_tenant_pro_has_access')) {
    function hr_tenant_pro_has_access(PDO $conn, int $userId): bool
    {
        $row = hr_tenant_pro_fetch($conn, $userId);
        if (!hr_tenant_pro_is_active_row($row)) {
            // Mark expired rows inactive for cleaner admin lists.
            if ($row && strtolower((string) ($row['status'] ?? '')) === 'active') {
                try {
                    $upd = $conn->prepare(
                        "UPDATE premium_contacts SET status = 'inactive' WHERE id = ? AND (expires_at IS NULL OR expires_at < NOW())"
                    );
                    $upd->execute([(int) $row['id']]);
                } catch (Throwable $e) {
                    // ignore
                }
            }
            return false;
        }
        return true;
    }
}

if (!function_exists('hr_tenant_pro_activate')) {
    /**
     * Activate or renew Tenant Pro for 1 month.
     * @return array{expires_at:string,renewed:bool}
     */
    function hr_tenant_pro_activate(
        PDO $conn,
        int $userId,
        string $reference,
        float $amount = 0.0,
        array $meta = []
    ): array {
        hr_tenant_pro_ensure_schema($conn);
        $existing = hr_tenant_pro_fetch($conn, $userId);
        $currentExpiry = null;
        if ($existing && hr_tenant_pro_is_active_row($existing)) {
            $currentExpiry = (string) ($existing['expires_at'] ?? '');
        }
        $expiresAt = hr_tenant_pro_new_expiry($currentExpiry);

        $lenco = $meta['lenco_reference'] ?? null;
        $paymentType = $meta['payment_type'] ?? 'mobile-money';
        $operator = $meta['operator'] ?? null;
        $phone = $meta['phone_number'] ?? null;
        $account = $meta['account_name'] ?? null;
        $opTxn = $meta['operator_transaction_id'] ?? null;

        if ($existing) {
            $stmt = $conn->prepare(
                "UPDATE premium_contacts
                 SET status = 'active',
                     transaction_reference = ?,
                     amount_paid = ?,
                     lenco_reference = COALESCE(?, lenco_reference),
                     payment_type = ?,
                     operator = COALESCE(?, operator),
                     phone_number = COALESCE(?, phone_number),
                     account_name = COALESCE(?, account_name),
                     operator_transaction_id = COALESCE(?, operator_transaction_id),
                     expires_at = ?
                 WHERE id = ?"
            );
            $stmt->execute([
                $reference,
                $amount,
                $lenco,
                $paymentType,
                $operator,
                $phone,
                $account,
                $opTxn,
                $expiresAt,
                (int) $existing['id'],
            ]);
            return ['expires_at' => $expiresAt, 'renewed' => true];
        }

        $stmt = $conn->prepare(
            "INSERT INTO premium_contacts
                (user_id, transaction_reference, amount_paid, lenco_reference, payment_type, operator, phone_number, account_name, operator_transaction_id, status, expires_at)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'active', ?)"
        );
        $stmt->execute([
            $userId,
            $reference,
            $amount,
            $lenco,
            $paymentType,
            $operator,
            $phone,
            $account,
            $opTxn,
            $expiresAt,
        ]);
        return ['expires_at' => $expiresAt, 'renewed' => false];
    }
}

if (!function_exists('hr_tenant_pro_price')) {
    function hr_tenant_pro_price(PDO $conn): float
    {
        try {
            $stmt = $conn->query(
                "SELECT setting_value FROM settings WHERE setting_key = 'tenant_pro_price' LIMIT 1"
            );
            $raw = $stmt ? $stmt->fetchColumn() : false;
            $n = (float) ($raw !== false && $raw !== null && $raw !== '' ? $raw : 5);
            return $n > 0 ? $n : 5.0;
        } catch (Throwable $e) {
            return 5.0;
        }
    }
}

if (!function_exists('hr_tenant_pro_status_payload')) {
    function hr_tenant_pro_status_payload(PDO $conn, int $userId): array
    {
        $row = hr_tenant_pro_fetch($conn, $userId);
        $active = hr_tenant_pro_is_active_row($row);
        $expiresAt = $active ? (string) ($row['expires_at'] ?? '') : null;
        $daysLeft = null;
        if ($expiresAt) {
            $daysLeft = max(0, (int) ceil((strtotime($expiresAt) - time()) / 86400));
        }
        $price = hr_tenant_pro_price($conn);
        $priceStr = number_format($price, 2, '.', '');
        return [
            'has_paid' => $active,
            'already_paid' => $active,
            'is_subscription' => true,
            'plan' => 'monthly',
            'plan_label' => '1 month subscription',
            'expires_at' => $expiresAt,
            'days_remaining' => $daysLeft,
            'status' => $active ? 'active' : (($row['status'] ?? null) ?: 'inactive'),
            'price' => $priceStr,
            'amount' => $price,
            'currency' => 'ZMW',
        ];
    }
}

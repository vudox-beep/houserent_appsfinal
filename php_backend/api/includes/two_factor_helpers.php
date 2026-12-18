<?php

/**
 * Bank-grade Email Two-Factor Authentication (2FA) helpers.
 * - Cryptographically random 6-digit OTPs (random_int)
 * - Only SHA-256 hashes stored in DB (never plaintext codes)
 * - 10-minute expiry, max 5 attempts per code, single-use
 */

function hr_2fa_ensure_schema(PDO $conn): void
{
    static $done = false;
    if ($done) {
        return;
    }
    $done = true;

    try {
        $colCheck = $conn->query("SHOW COLUMNS FROM users LIKE 'two_factor_enabled'");
        if ($colCheck && $colCheck->rowCount() === 0) {
            $conn->exec('ALTER TABLE users ADD COLUMN two_factor_enabled TINYINT(1) NOT NULL DEFAULT 0');
        }
    } catch (Throwable $e) {
        // Ignore if column already exists or restricted privileges.
    }

    try {
        $conn->exec("
            CREATE TABLE IF NOT EXISTS user_two_factor_codes (
                id INT AUTO_INCREMENT PRIMARY KEY,
                user_id INT NOT NULL,
                purpose VARCHAR(32) NOT NULL,
                code_hash VARCHAR(128) NOT NULL,
                challenge_token VARCHAR(128) DEFAULT NULL,
                attempts INT NOT NULL DEFAULT 0,
                expires_at DATETIME NOT NULL,
                used_at DATETIME DEFAULT NULL,
                created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                INDEX idx_2fa_user_purpose (user_id, purpose),
                INDEX idx_2fa_challenge (challenge_token),
                INDEX idx_2fa_expires (expires_at)
            ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
        ");
    } catch (Throwable $e) {
        // Ignore if table already exists.
    }
}

function hr_2fa_mask_email(string $email): string
{
    $email = trim($email);
    $parts = explode('@', $email);
    if (count($parts) !== 2) {
        return '***';
    }
    $local = $parts[0];
    $domain = $parts[1];
    $visible = strlen($local) <= 2 ? substr($local, 0, 1) : substr($local, 0, 2);
    return $visible . '***@' . $domain;
}

function hr_2fa_hash_code(string $code, int $userId, string $purpose): string
{
    $pepper = defined('JWT_SECRET') ? (string) JWT_SECRET : 'hr_2fa_pepper_v1';
    return hash_hmac('sha256', $userId . ':' . $purpose . ':' . $code, $pepper);
}

function hr_2fa_create_code(PDO $conn, int $userId, string $purpose): array
{
    hr_2fa_ensure_schema($conn);

    // Invalidate any prior unused codes for the same user & purpose.
    $inv = $conn->prepare('UPDATE user_two_factor_codes SET used_at = NOW() WHERE user_id = ? AND purpose = ? AND used_at IS NULL');
    $inv->execute([$userId, $purpose]);

    $code = str_pad((string) random_int(0, 999999), 6, '0', STR_PAD_LEFT);
    $codeHash = hr_2fa_hash_code($code, $userId, $purpose);
    $challengeToken = bin2hex(random_bytes(32));
    $expiresAt = date('Y-m-d H:i:s', time() + 600);

    $stmt = $conn->prepare('
        INSERT INTO user_two_factor_codes (user_id, purpose, code_hash, challenge_token, attempts, expires_at)
        VALUES (?, ?, ?, ?, 0, ?)
    ');
    $stmt->execute([$userId, $purpose, $codeHash, $challengeToken, $expiresAt]);

    return [
        'code' => $code,
        'challenge_token' => $challengeToken,
        'expires_in' => 600,
    ];
}

function hr_2fa_verify_code(PDO $conn, int $userId, string $purpose, string $code, ?string $challengeToken = null): array
{
    hr_2fa_ensure_schema($conn);
    $code = preg_replace('/\D+/', '', $code);
    if (strlen($code) !== 6) {
        return ['ok' => false, 'message' => 'Please enter the 6-digit security code.'];
    }

    if ($challengeToken !== null && $challengeToken !== '') {
        $stmt = $conn->prepare('
            SELECT id, code_hash, attempts, expires_at, used_at
            FROM user_two_factor_codes
            WHERE user_id = ? AND purpose = ? AND challenge_token = ?
            ORDER BY id DESC
            LIMIT 1
        ');
        $stmt->execute([$userId, $purpose, $challengeToken]);
    } else {
        $stmt = $conn->prepare('
            SELECT id, code_hash, attempts, expires_at, used_at
            FROM user_two_factor_codes
            WHERE user_id = ? AND purpose = ? AND used_at IS NULL
            ORDER BY id DESC
            LIMIT 1
        ');
        $stmt->execute([$userId, $purpose]);
    }

    $row = $stmt->fetch(PDO::FETCH_ASSOC);
    if (!$row) {
        return ['ok' => false, 'message' => 'Security code not found. Please request a new code.'];
    }
    if (!empty($row['used_at'])) {
        return ['ok' => false, 'message' => 'This security code has already been used. Please request a new one.'];
    }
    if ((int) $row['attempts'] >= 5) {
        $conn->prepare('UPDATE user_two_factor_codes SET used_at = NOW() WHERE id = ?')->execute([$row['id']]);
        return ['ok' => false, 'message' => 'Too many incorrect attempts. Please request a new security code.'];
    }
    if (strtotime((string) $row['expires_at']) < time()) {
        $conn->prepare('UPDATE user_two_factor_codes SET used_at = NOW() WHERE id = ?')->execute([$row['id']]);
        return ['ok' => false, 'message' => 'Security code expired. Please request a new code.'];
    }

    $expectedHash = hr_2fa_hash_code($code, $userId, $purpose);
    if (!hash_equals((string) $row['code_hash'], $expectedHash)) {
        $newAttempts = ((int) $row['attempts']) + 1;
        if ($newAttempts >= 5) {
            $conn->prepare('UPDATE user_two_factor_codes SET attempts = ?, used_at = NOW() WHERE id = ?')
                ->execute([$newAttempts, $row['id']]);
            return ['ok' => false, 'message' => 'Too many incorrect attempts. Please request a new security code.'];
        }
        $conn->prepare('UPDATE user_two_factor_codes SET attempts = ? WHERE id = ?')
            ->execute([$newAttempts, $row['id']]);
        $left = 5 - $newAttempts;
        return ['ok' => false, 'message' => "Incorrect security code. {$left} attempt(s) remaining."];
    }

    $conn->prepare('UPDATE user_two_factor_codes SET used_at = NOW() WHERE id = ?')->execute([$row['id']]);
    return ['ok' => true, 'message' => 'Verified'];
}

function hr_2fa_send_code_email(string $email, string $name, string $code, string $purpose): bool
{
    // Load website config for SMTP constants if not already loaded.
    if (!defined('SMTP_HOST')) {
        foreach ([
            __DIR__ . '/../../config/config.php',
            dirname(__DIR__, 3) . '/config/config.php',
            dirname(__DIR__, 3) . '/house/config/config.php',
        ] as $cfg) {
            if (is_file($cfg)) {
                require_once $cfg;
                break;
            }
        }
    }

    $siteName = defined('SITE_NAME') ? SITE_NAME : 'HouseRent Africa';
    $safeName = htmlspecialchars($name !== '' ? $name : 'User', ENT_QUOTES, 'UTF-8');
    $safeCode = htmlspecialchars($code, ENT_QUOTES, 'UTF-8');

    $actionLabel = 'sign in to your account';
    if ($purpose === 'enable_2fa') {
        $actionLabel = 'enable Two-Factor Authentication (2FA)';
    } elseif ($purpose === 'disable_2fa') {
        $actionLabel = 'disable Two-Factor Authentication (2FA)';
    } elseif ($purpose === 'change_password') {
        $actionLabel = 'change your account password';
    }

    $subject = "Your {$siteName} Security Code: {$code}";
    $body = "
    <!DOCTYPE html>
    <html>
    <head>
        <style>
            body { font-family: Arial, sans-serif; background-color: #f8f9fa; margin: 0; padding: 0; }
            .box { max-width: 560px; margin: 20px auto; background: #ffffff; border-radius: 10px; overflow: hidden; border: 1px solid #e9ecef; }
            .hdr { background: #5A3D31; color: #ffffff; padding: 24px 28px; text-align: center; }
            .cnt { padding: 30px 28px; color: #222; line-height: 1.6; }
            .otp { font-size: 34px; font-weight: 800; letter-spacing: 8px; text-align: center; background: #FFF8E1; color: #5A3D31; border: 2px dashed #FFC107; border-radius: 10px; padding: 18px; margin: 22px 0; }
            .warn { font-size: 12px; color: #666; background: #f8f9fa; padding: 12px; border-radius: 6px; }
            .ftr { background: #f8f9fa; padding: 14px; text-align: center; font-size: 12px; color: #6c757d; }
        </style>
    </head>
    <body>
        <div class='box'>
            <div class='hdr'>
                <h2 style='margin:0;'>{$siteName} Security</h2>
            </div>
            <div class='cnt'>
                <p>Hello {$safeName},</p>
                <p>Use this one-time security code to <strong>{$actionLabel}</strong>:</p>
                <div class='otp'>{$safeCode}</div>
                <p>This code expires in <strong>10 minutes</strong> and can only be used once.</p>
                <div class='warn'>
                    <strong>Security Notice:</strong> Never share this code with anyone, including staff or landlords. If you did not request this code, please change your password immediately.
                </div>
            </div>
            <div class='ftr'>&copy; " . date('Y') . " {$siteName}</div>
        </div>
    </body>
    </html>";

    // Prefer website SimpleMailer when available.
    foreach ([
        dirname(__DIR__, 3) . '/includes/SimpleMailer.php',
        dirname(__DIR__, 3) . '/house/includes/SimpleMailer.php',
        dirname(__DIR__, 2) . '/../includes/SimpleMailer.php',
    ] as $mailerPath) {
        $real = realpath($mailerPath);
        if ($real && is_file($real)) {
            require_once $real;
            if (class_exists('SimpleMailer')) {
                $mailer = new SimpleMailer();
                return (bool) $mailer->send($email, $subject, $body);
            }
        }
    }

    if (is_file(__DIR__ . '/SimpleSMTP.php') && defined('SMTP_HOST')) {
        require_once __DIR__ . '/SimpleSMTP.php';
        $mailer = new SimpleSMTP(SMTP_HOST, SMTP_PORT, SMTP_USER, SMTP_PASS);
        return (bool) $mailer->send($email, $subject, $body, $siteName);
    }

    $headers = "MIME-Version: 1.0\r\nContent-type:text/html;charset=UTF-8\r\nFrom: {$siteName} <no-reply@houseforrent.site>\r\n";
    return (bool) @mail($email, $subject, $body, $headers);
}

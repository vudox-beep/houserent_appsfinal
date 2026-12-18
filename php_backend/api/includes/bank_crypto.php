<?php
/**
 * Shared AES-256-GCM Bank-Grade Crypto loader for php_backend/api endpoints.
 */
$__siteBankCrypto = __DIR__ . '/../../../house/includes/BankCrypto.php';
$__liveBankCrypto = __DIR__ . '/../../../includes/BankCrypto.php';
if (is_file($__liveBankCrypto)) {
    require_once $__liveBankCrypto;
} elseif (is_file($__siteBankCrypto)) {
    require_once $__siteBankCrypto;
} elseif (!class_exists('BankCrypto')) {
    class BankCrypto
    {
        private const PREFIX = 'enc:v1:';
        private const CIPHER = 'aes-256-gcm';
        private const IV_LEN = 12;
        private const TAG_LEN = 16;

        private static function deriveKey(string $context = 'default'): string
        {
            $master = '';
            if (defined('APP_ENCRYPTION_KEY') && strlen(trim((string) APP_ENCRYPTION_KEY)) >= 32) {
                $master = trim((string) APP_ENCRYPTION_KEY);
            } elseif (defined('JWT_SECRET') && strlen(trim((string) JWT_SECRET)) >= 16) {
                $master = trim((string) JWT_SECRET);
            } else {
                $envKey = getenv('APP_ENCRYPTION_KEY') ?: getenv('JWT_SECRET') ?: '';
                if (strlen(trim((string) $envKey)) >= 16) {
                    $master = trim((string) $envKey);
                } elseif (defined('DB_PASS') && defined('DB_NAME')) {
                    $master = hash('sha256', 'houserent.africa|master|v1|' . DB_NAME . '|' . DB_PASS, true);
                }
            }
            if ($master === '') {
                throw new RuntimeException('Encryption master key is not configured.');
            }
            $salt = 'houserent.africa|aes-256-gcm|v1';
            $info = 'context:' . $context;
            if (function_exists('hash_hkdf')) {
                return hash_hkdf('sha256', $master, 32, $info, $salt);
            }
            $prk = hash_hmac('sha256', $master, $salt, true);
            return hash_hmac('sha256', $info . "\x01", $prk, true);
        }

        public static function isEncrypted(?string $value): bool
        {
            return is_string($value) && strpos($value, self::PREFIX) === 0;
        }

        public static function encrypt(string $plaintext, string $context = 'default', string $aad = ''): string
        {
            if ($plaintext === '' || self::isEncrypted($plaintext)) {
                return $plaintext;
            }
            $key = self::deriveKey($context);
            $iv = random_bytes(self::IV_LEN);
            $tag = '';
            $ct = openssl_encrypt($plaintext, self::CIPHER, $key, OPENSSL_RAW_DATA, $iv, $tag, $aad, self::TAG_LEN);
            if ($ct === false || strlen($tag) !== self::TAG_LEN) {
                throw new RuntimeException('AES-256-GCM encryption failed.');
            }
            return self::PREFIX . rtrim(strtr(base64_encode($iv . $tag . $ct), '+/', '-_'), '=');
        }

        public static function decrypt(?string $value, string $context = 'default', string $aad = ''): ?string
        {
            if ($value === null || $value === '' || !self::isEncrypted($value)) {
                return $value;
            }
            $b64 = substr($value, strlen(self::PREFIX));
            $pad = strlen($b64) % 4;
            if ($pad > 0) {
                $b64 .= str_repeat('=', 4 - $pad);
            }
            $packed = base64_decode(strtr($b64, '-_', '+/'), true);
            if ($packed === false || strlen($packed) <= (self::IV_LEN + self::TAG_LEN)) {
                return null;
            }
            $iv = substr($packed, 0, self::IV_LEN);
            $tag = substr($packed, self::IV_LEN, self::TAG_LEN);
            $ct = substr($packed, self::IV_LEN + self::TAG_LEN);
            $plain = openssl_decrypt($ct, self::CIPHER, self::deriveKey($context), OPENSSL_RAW_DATA, $iv, $tag, $aad);
            return $plain === false ? null : $plain;
        }

        public static function blindIndex(string $value, string $context = 'index'): string
        {
            return hash_hmac('sha256', strtolower(trim($value)), self::deriveKey('blind:' . $context));
        }
    }
}

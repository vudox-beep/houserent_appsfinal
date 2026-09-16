<?php

/**
 * Sends a notification to every registered Flutter device for a role.
 *
 * Credentials (first match wins):
 * 1) FIREBASE_CREDENTIALS env var (absolute path to service-account JSON)
 * 2) php_backend/config/firebase-service-account.json
 * 3) house/config/firebase-service-account.json
 */
if (!function_exists('normalizeFirebaseNotificationRole')) {
    function normalizeFirebaseNotificationRole(string $targetRole): array {
        $role = strtolower(trim($targetRole));
        if ($role === 'all' || $role === '') {
            return [];
        }

        if (in_array($role, ['user', 'tenant'], true)) {
            return ['user', 'tenant'];
        }

        if (in_array($role, ['dealer', 'landlord'], true)) {
            return ['dealer', 'landlord'];
        }

        if ($role === 'driver') {
            return ['driver'];
        }

        return [$role];
    }
}

if (!function_exists('stringifyFirebaseData')) {
    function stringifyFirebaseData(array $data): array {
        $stringData = [];
        foreach ($data as $key => $value) {
            if ($value === null) {
                continue;
            }

            if (is_bool($value)) {
                $value = $value ? '1' : '0';
            } elseif (is_array($value) || is_object($value)) {
                $value = json_encode($value);
            }

            $stringData[(string)$key] = (string)$value;
        }

        return $stringData;
    }
}

if (!function_exists('resolveFirebaseCredentialsPath')) {
    function resolveFirebaseCredentialsPath(): string {
        $fromEnv = getenv('FIREBASE_CREDENTIALS') ?: '';
        if ($fromEnv !== '' && is_file($fromEnv)) {
            return $fromEnv;
        }

        $candidates = [
            dirname(__DIR__, 2) . '/config/firebase-service-account.json',
            dirname(__DIR__, 3) . '/house/config/firebase-service-account.json',
            dirname(__DIR__, 2) . '/firebase-service-account.json',
            __DIR__ . '/firebase-service-account.json',
        ];

        foreach ($candidates as $path) {
            if (is_file($path)) {
                return $path;
            }
        }

        return '';
    }
}

if (!function_exists('loadFirebaseMessaging')) {
    function loadFirebaseMessaging() {
        $autoload = dirname(__DIR__, 2) . '/vendor/autoload.php';
        if (!is_file($autoload)) {
            throw new RuntimeException(
                'Firebase PHP package is not installed. Run composer install in php_backend.'
            );
        }
        require_once $autoload;

        $factoryClass = 'Kreait\\Firebase\\Factory';
        if (!class_exists($factoryClass)) {
            throw new RuntimeException(
                'Firebase PHP classes were not found. Check php_backend/vendor and composer install.'
            );
        }

        $credentials = resolveFirebaseCredentialsPath();
        if ($credentials === '') {
            throw new RuntimeException(
                'FIREBASE_CREDENTIALS is missing. Place firebase-service-account.json in php_backend/config/ or set the env var.'
            );
        }

        return (new $factoryClass())
            ->withServiceAccount($credentials)
            ->createMessaging();
    }
}

if (!function_exists('fetchFirebaseTokensForRole')) {
    function fetchFirebaseTokensForRole(PDO $conn, string $targetRole): array {
        $roles = normalizeFirebaseNotificationRole($targetRole);

        if (empty($roles)) {
            $stmt = $conn->prepare("
                SELECT DISTINCT udt.fcm_token
                FROM user_device_tokens udt
                INNER JOIN users u ON u.id = udt.user_id
                WHERE udt.fcm_token IS NOT NULL
                  AND udt.fcm_token <> ''
            ");
            $stmt->execute();
        } else {
            $placeholders = implode(',', array_fill(0, count($roles), '?'));
            $stmt = $conn->prepare("
                SELECT DISTINCT udt.fcm_token
                FROM user_device_tokens udt
                INNER JOIN users u ON u.id = udt.user_id
                WHERE u.role IN ($placeholders)
                  AND udt.fcm_token IS NOT NULL
                  AND udt.fcm_token <> ''
            ");
            $stmt->execute($roles);
        }

        return array_values(array_filter(
            array_map('strval', $stmt->fetchAll(PDO::FETCH_COLUMN)),
            fn($token) => trim($token) !== ''
        ));
    }
}

if (!function_exists('sendFirebaseNotificationToRole')) {
    function sendFirebaseNotificationToRole(
        PDO $conn,
        string $targetRole,
        string $title,
        string $body,
        array $data = []
    ): array {
        $messaging = loadFirebaseMessaging();
        $cloudMessageClass = 'Kreait\\Firebase\\Messaging\\CloudMessage';
        $notificationClass = 'Kreait\\Firebase\\Messaging\\Notification';
        $androidConfigClass = 'Kreait\\Firebase\\Messaging\\AndroidConfig';
        $apnsConfigClass = 'Kreait\\Firebase\\Messaging\\ApnsConfig';

        if (!class_exists($cloudMessageClass) || !class_exists($notificationClass)) {
            throw new RuntimeException('Firebase messaging classes were not found.');
        }

        $tokens = fetchFirebaseTokensForRole($conn, $targetRole);
        $tokenCount = count($tokens);
        if ($tokenCount === 0) {
            return ['sent' => 0, 'failed' => 0, 'tokens' => 0];
        }

        $stringData = stringifyFirebaseData(array_merge([
            'title' => $title,
            'body' => $body,
            'message' => $body,
            'click_action' => 'FLUTTER_NOTIFICATION_CLICK',
        ], $data));

        $sent = 0;
        $failed = 0;
        foreach ($tokens as $token) {
            try {
                $message = call_user_func([$cloudMessageClass, 'withTarget'], 'token', trim($token))
                    ->withNotification(call_user_func([$notificationClass, 'create'], $title, $body))
                    ->withData($stringData);

                if (class_exists($androidConfigClass)) {
                    $message = $message->withAndroidConfig(
                        call_user_func([$androidConfigClass, 'fromArray'], [
                            'priority' => 'high',
                            'notification' => [
                                'channel_id' => 'houserent_general_notifications',
                                'sound' => 'default',
                                'default_vibrate_timings' => true,
                            ],
                        ])
                    );
                }

                if (class_exists($apnsConfigClass)) {
                    $message = $message->withApnsConfig(
                        call_user_func([$apnsConfigClass, 'fromArray'], [
                            'headers' => [
                                'apns-priority' => '10',
                            ],
                            'payload' => [
                                'aps' => [
                                    'sound' => 'default',
                                    'content-available' => 1,
                                ],
                            ],
                        ])
                    );
                }

                $messaging->send($message);
                $sent++;
            } catch (Throwable $error) {
                $failed++;
                error_log('Firebase push failed: ' . $error->getMessage());
            }
        }

        return ['sent' => $sent, 'failed' => $failed, 'tokens' => $tokenCount];
    }
}

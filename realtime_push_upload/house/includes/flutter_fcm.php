<?php
/**
 * Shared helper for website admin → Flutter real-time push.
 * Uses the same FCM pipeline as php_backend/api/notifications/.
 */

if (!function_exists('houserentPushToFlutter')) {
    function houserentPushToFlutter(
        PDO $pdo,
        string $title,
        string $message,
        string $targetRole = 'all',
        string $type = 'info',
        array $extraData = []
    ): array {
        $result = ['sent' => 0, 'failed' => 0, 'tokens' => 0, 'error' => null];

        $pushFileCandidates = [
            dirname(__DIR__, 2) . '/php_backend/api/notifications/firebase_push.php',
            dirname(__DIR__) . '/../php_backend/api/notifications/firebase_push.php',
            __DIR__ . '/../../php_backend/api/notifications/firebase_push.php',
        ];

        $pushFile = '';
        foreach ($pushFileCandidates as $candidate) {
            if (is_file($candidate)) {
                $pushFile = $candidate;
                break;
            }
        }

        if ($pushFile === '') {
            $result['error'] = 'firebase_push.php not found next to the website.';
            error_log($result['error']);
            return $result;
        }

        try {
            require_once $pushFile;
            $result = sendFirebaseNotificationToRole(
                $pdo,
                $targetRole,
                $title,
                $message,
                array_merge([
                    'type' => $type,
                    'target_role' => $targetRole,
                    'source' => 'website_admin',
                ], $extraData)
            );
        } catch (Throwable $e) {
            $result['error'] = $e->getMessage();
            error_log('houserentPushToFlutter failed: ' . $e->getMessage());
        }

        return $result;
    }
}

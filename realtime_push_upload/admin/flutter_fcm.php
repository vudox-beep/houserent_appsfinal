<?php
/**
 * Shared helper for website admin → Flutter real-time push.
 * Uses the same FCM pipeline as php_backend/api/notifications/.
 *
 * Live site layout (houseforrent.site):
 *   /admin/notifications.php
 *   /includes/flutter_fcm.php   ← this file
 *   /php_backend/api/notifications/firebase_push.php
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

        // Website root = parent of /includes (live) or /house/includes (local).
        $siteRoot = dirname(__DIR__);
        $repoRoot = dirname($siteRoot);

        $pushFileCandidates = [
            // Live: /houseforrent.site/php_backend/...
            $siteRoot . '/php_backend/api/notifications/firebase_push.php',
            // Live alternate: /houseforrent.site/api/notifications/...
            $siteRoot . '/api/notifications/firebase_push.php',
            // Local monorepo: houserent/php_backend/... next to houserent/house/
            $repoRoot . '/php_backend/api/notifications/firebase_push.php',
            __DIR__ . '/../../php_backend/api/notifications/firebase_push.php',
            __DIR__ . '/../php_backend/api/notifications/firebase_push.php',
        ];

        $pushFile = '';
        foreach ($pushFileCandidates as $candidate) {
            if (is_file($candidate)) {
                $pushFile = $candidate;
                break;
            }
        }

        if ($pushFile === '') {
            $result['error'] =
                'firebase_push.php not found. Upload it to php_backend/api/notifications/firebase_push.php';
            error_log($result['error']);
            return $result;
        }

        try {
            require_once $pushFile;
            if (!function_exists('sendFirebaseNotificationToRole')) {
                $result['error'] = 'sendFirebaseNotificationToRole() missing in firebase_push.php';
                return $result;
            }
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

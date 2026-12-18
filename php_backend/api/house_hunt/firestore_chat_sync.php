<?php
/**
 * Mirrors encrypted House Hunt chat messages to Firestore for realtime Flutter listeners.
 * Uses the same Firebase service-account JSON as FCM (REST — works on cPanel).
 *
 * Collection: house_hunt_chats/{threadId}/messages/{messageId}
 * threadId = r{requestId}_u{minUserId}_u{maxUserId}
 */
if (!function_exists('hr_hunt_fs_thread_id')) {
    function hr_hunt_fs_thread_id(int $requestId, int $userA, int $userB): string
    {
        $min = min($userA, $userB);
        $max = max($userA, $userB);
        return 'r' . $requestId . '_u' . $min . '_u' . $max;
    }
}

if (!function_exists('hr_hunt_fs_credentials_path')) {
    function hr_hunt_fs_credentials_path(): ?string
    {
        $push = dirname(__DIR__) . '/notifications/firebase_push.php';
        if (is_file($push)) {
            require_once $push;
        }
        if (function_exists('resolveFirebaseCredentialsPath')) {
            try {
                $path = resolveFirebaseCredentialsPath();
                return is_string($path) && $path !== '' && is_file($path) ? $path : null;
            } catch (Throwable $e) {
                return null;
            }
        }
        foreach ([
            dirname(__DIR__, 2) . '/config/firebase-service-account.json',
            dirname(__DIR__, 3) . '/config/firebase-service-account.json',
            dirname(__DIR__, 3) . '/house/config/firebase-service-account.json',
        ] as $c) {
            if (is_file($c)) {
                return $c;
            }
        }
        return null;
    }
}

if (!function_exists('hr_hunt_fs_base64url')) {
    function hr_hunt_fs_base64url(string $data): string
    {
        return rtrim(strtr(base64_encode($data), '+/', '-_'), '=');
    }
}

if (!function_exists('hr_hunt_fs_access_token')) {
    function hr_hunt_fs_access_token(array $serviceAccount): string
    {
        $email = (string) ($serviceAccount['client_email'] ?? '');
        $privateKey = (string) ($serviceAccount['private_key'] ?? '');
        if ($email === '' || $privateKey === '') {
            throw new RuntimeException('Service account missing client_email/private_key');
        }
        $now = time();
        $header = hr_hunt_fs_base64url(json_encode(['alg' => 'RS256', 'typ' => 'JWT']));
        $claim = hr_hunt_fs_base64url(json_encode([
            'iss' => $email,
            'sub' => $email,
            'aud' => 'https://oauth2.googleapis.com/token',
            'iat' => $now,
            'exp' => $now + 3600,
            'scope' => 'https://www.googleapis.com/auth/datastore',
        ]));
        $unsigned = $header . '.' . $claim;
        $signature = '';
        if (!openssl_sign($unsigned, $signature, $privateKey, OPENSSL_ALGO_SHA256)) {
            throw new RuntimeException('Could not sign Firestore JWT');
        }
        $jwt = $unsigned . '.' . hr_hunt_fs_base64url($signature);

        $ch = curl_init('https://oauth2.googleapis.com/token');
        curl_setopt_array($ch, [
            CURLOPT_POST => true,
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_TIMEOUT => 12,
            CURLOPT_POSTFIELDS => http_build_query([
                'grant_type' => 'urn:ietf:params:oauth:grant-type:jwt-bearer',
                'assertion' => $jwt,
            ]),
        ]);
        $response = curl_exec($ch);
        $status = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);
        curl_close($ch);
        $decoded = json_decode((string) $response, true);
        if ($status < 200 || $status >= 300 || empty($decoded['access_token'])) {
            throw new RuntimeException('OAuth token failed HTTP ' . $status);
        }
        return (string) $decoded['access_token'];
    }
}

if (!function_exists('hr_hunt_fs_value')) {
    function hr_hunt_fs_value(mixed $value): array
    {
        if (is_bool($value)) {
            return ['booleanValue' => $value];
        }
        if (is_int($value)) {
            return ['integerValue' => (string) $value];
        }
        if (is_float($value)) {
            return ['doubleValue' => $value];
        }
        if ($value === null) {
            return ['nullValue' => null];
        }
        return ['stringValue' => (string) $value];
    }
}

/**
 * Push one plaintext message (already decrypted for the app) to Firestore.
 * Failures are logged; chat still works via MySQL + poll.
 *
 * @param array{
 *   id:int,request_id:int,sender_id:int,receiver_id:int,sender_name?:string,
 *   message:string,created_at:string,created_at_iso?:string,created_at_unix?:int
 * } $msg
 */
if (!function_exists('hr_hunt_fs_publish_message')) {
    function hr_hunt_fs_publish_message(array $msg): void
    {
        $credsPath = hr_hunt_fs_credentials_path();
        if ($credsPath === null) {
            return;
        }

        $requestId = (int) ($msg['request_id'] ?? 0);
        $messageId = (int) ($msg['id'] ?? 0);
        $senderId = (int) ($msg['sender_id'] ?? 0);
        $receiverId = (int) ($msg['receiver_id'] ?? 0);
        if ($requestId < 1 || $messageId < 1 || $senderId < 1 || $receiverId < 1) {
            return;
        }

        try {
            $serviceAccount = json_decode((string) file_get_contents($credsPath), true);
            if (!is_array($serviceAccount) || empty($serviceAccount['project_id'])) {
                return;
            }
            $projectId = (string) $serviceAccount['project_id'];
            $token = hr_hunt_fs_access_token($serviceAccount);
            $threadId = hr_hunt_fs_thread_id($requestId, $senderId, $receiverId);

            $fields = [
                'id' => hr_hunt_fs_value($messageId),
                'request_id' => hr_hunt_fs_value($requestId),
                'sender_id' => hr_hunt_fs_value($senderId),
                'receiver_id' => hr_hunt_fs_value($receiverId),
                'sender_name' => hr_hunt_fs_value((string) ($msg['sender_name'] ?? '')),
                'message' => hr_hunt_fs_value((string) ($msg['message'] ?? '')),
                'reply_to_id' => hr_hunt_fs_value((int) ($msg['reply_to_id'] ?? 0)),
                'reply_preview' => hr_hunt_fs_value((string) ($msg['reply_preview'] ?? '')),
                'created_at' => hr_hunt_fs_value((string) ($msg['created_at'] ?? '')),
                'created_at_iso' => hr_hunt_fs_value((string) ($msg['created_at_iso'] ?? '')),
                'created_at_unix' => hr_hunt_fs_value((int) ($msg['created_at_unix'] ?? 0)),
                'is_read' => hr_hunt_fs_value(0),
            ];

            $docPath = 'house_hunt_chats/' . rawurlencode($threadId)
                . '/messages/' . rawurlencode((string) $messageId);
            $url = 'https://firestore.googleapis.com/v1/projects/'
                . rawurlencode($projectId)
                . '/databases/(default)/documents/'
                . $docPath;

            $ch = curl_init($url);
            curl_setopt_array($ch, [
                CURLOPT_CUSTOMREQUEST => 'PATCH',
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_TIMEOUT => 8,
                CURLOPT_HTTPHEADER => [
                    'Authorization: Bearer ' . $token,
                    'Content-Type: application/json',
                ],
                CURLOPT_POSTFIELDS => json_encode(['fields' => $fields]),
            ]);
            $response = curl_exec($ch);
            $status = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);
            curl_close($ch);
            if ($status < 200 || $status >= 300) {
                error_log('house_hunt Firestore HTTP ' . $status . ': ' . substr((string) $response, 0, 200));
            }

            // Touch thread meta for inbox listeners
            $metaFields = [
                'request_id' => hr_hunt_fs_value($requestId),
                'user_a' => hr_hunt_fs_value(min($senderId, $receiverId)),
                'user_b' => hr_hunt_fs_value(max($senderId, $receiverId)),
                'last_message' => hr_hunt_fs_value(mb_substr((string) ($msg['message'] ?? ''), 0, 120)),
                'last_sender_id' => hr_hunt_fs_value($senderId),
                'last_at' => hr_hunt_fs_value((string) ($msg['created_at'] ?? '')),
                'last_at_unix' => hr_hunt_fs_value((int) ($msg['created_at_unix'] ?? 0)),
                'updated_at' => hr_hunt_fs_value((string) ($msg['created_at_iso'] ?? date('c'))),
            ];
            $metaUrl = 'https://firestore.googleapis.com/v1/projects/'
                . rawurlencode($projectId)
                . '/databases/(default)/documents/house_hunt_chats/'
                . rawurlencode($threadId);
            $ch2 = curl_init($metaUrl);
            curl_setopt_array($ch2, [
                CURLOPT_CUSTOMREQUEST => 'PATCH',
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_TIMEOUT => 8,
                CURLOPT_HTTPHEADER => [
                    'Authorization: Bearer ' . $token,
                    'Content-Type: application/json',
                ],
                CURLOPT_POSTFIELDS => json_encode(['fields' => $metaFields]),
            ]);
            curl_exec($ch2);
            curl_close($ch2);
        } catch (Throwable $e) {
            error_log('house_hunt Firestore sync: ' . $e->getMessage());
        }
    }
}

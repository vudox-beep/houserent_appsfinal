<?php

/**
 * Lipila Payment Gateway Client (Collections + Disbursements) — Rent Savings
 * Production Base URL: https://blz.lipila.io/api/v1
 * Sandbox Base URL:    https://api.lipila.dev/api/v1
 *
 * Add to live config/config.php:
 *   define('PAYMENT_GATEWAY', 'lipila'); // 'lipila' | 'auto' | 'lenco'
 *   define('LIPILA_BASE_URL', 'https://blz.lipila.io/api/v1');
 *   define('LIPILA_API_KEY', 'your_lipila_secret_key');
 *   define('LIPILA_CALLBACK_URL', 'https://houseforrent.site/api/lipila/webhook.php');
 */
if (!class_exists('LipilaAPI')) {
    class LipilaAPI
    {
        private string $baseUrl;
        private string $apiKey;
        private string $callbackUrl;

        public function __construct(?string $apiKey = null, ?string $baseUrl = null, ?string $callbackUrl = null)
        {
            $envBase = defined('LIPILA_BASE_URL')
                ? (string) LIPILA_BASE_URL
                : ((string) (getenv('LIPILA_BASE_URL') ?: 'https://blz.lipila.io/api/v1'));
            $envKey = defined('LIPILA_API_KEY')
                ? (string) LIPILA_API_KEY
                : ((string) (getenv('LIPILA_API_KEY') ?: ''));
            $envCb = defined('LIPILA_CALLBACK_URL')
                ? (string) LIPILA_CALLBACK_URL
                : ((string) (getenv('LIPILA_CALLBACK_URL') ?: 'https://houseforrent.site/api/lipila/webhook.php'));

            $cleanKey = trim($apiKey ?? $envKey);
            if (stripos($cleanKey, 'bearer ') === 0) {
                $cleanKey = trim(substr($cleanKey, 7));
            }
            $this->apiKey = $cleanKey;
            // Always respect configured LIPILA_BASE_URL (default: https://blz.lipila.io/api/v1).
            // Never force lsk_ keys onto sandbox because Lipila Live Secret Keys also start with Lsk_!
            $this->baseUrl = rtrim(trim($baseUrl ?? $envBase), '/');
            $this->callbackUrl = trim($callbackUrl ?? $envCb);
        }

        public function isConfigured(): bool
        {
            return $this->apiKey !== ''
                && $this->apiKey !== 'your-lipila-api-key'
                && $this->apiKey !== 'YOUR_LIVE_LIPILA_SECRET_KEY'
                && $this->apiKey !== 'PASTE_YOUR_LIVE_LIPILA_SECRET_KEY_HERE';
        }

        /**
         * Active gateway selector for Rent Savings: 'lipila' | 'auto' | 'lenco'
         */
        public static function preferredGateway(): string
        {
            $raw = defined('PAYMENT_GATEWAY')
                ? (string) PAYMENT_GATEWAY
                : ((string) (getenv('PAYMENT_GATEWAY') ?: 'lipila'));
            $mode = strtolower(trim($raw));
            if (in_array($mode, ['lenco', 'lipila', 'auto'], true)) {
                return $mode;
            }
            return 'lipila';
        }

        /**
         * Lipila expects international format without '+' (e.g. 260972643310).
         */
        public function normalizePhone(string $phone, string $countryCode = '260'): string
        {
            $digits = preg_replace('/\D+/', '', $phone);
            if ($digits === '') {
                return '';
            }
            if (strpos($digits, $countryCode) === 0 && strlen($digits) >= strlen($countryCode) + 9) {
                return $digits;
            }
            $digits = ltrim($digits, '0');
            return $countryCode . $digits;
        }

        public static function normalizeStatus(?string $status): string
        {
            $s = strtolower(trim((string) $status));
            if (in_array($s, ['successful', 'success', 'completed', 'paid', 'approved', 'settled'], true)) {
                return 'successful';
            }
            if (in_array($s, ['failed', 'declined', 'cancelled', 'canceled', 'rejected', 'expired'], true)) {
                return 'failed';
            }
            return 'pending';
        }

        private function sendHttp(string $method, string $url, ?array $body, array $headers, int $timeout): array
        {
            $ch = curl_init($url);
            curl_setopt_array($ch, [
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_HTTPHEADER => $headers,
                CURLOPT_SSL_VERIFYPEER => true,
                CURLOPT_SSL_VERIFYHOST => 2,
                CURLOPT_IPRESOLVE => CURL_IPRESOLVE_V4,
                CURLOPT_CONNECTTIMEOUT => min(12, $timeout),
                CURLOPT_TIMEOUT => $timeout,
            ]);

            if (strtoupper($method) === 'POST') {
                curl_setopt($ch, CURLOPT_POST, true);
                curl_setopt($ch, CURLOPT_POSTFIELDS, json_encode($body ?? []));
            }

            $raw = curl_exec($ch);
            $curlErr = curl_error($ch);
            $httpCode = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);
            curl_close($ch);

            return [
                'raw' => $raw,
                'curlErr' => $curlErr,
                'httpCode' => $httpCode,
            ];
        }

        private function request(string $method, string $endpoint, ?array $body = null, ?string $callbackUrl = null, int $timeout = 45): array
        {
            if (!$this->isConfigured()) {
                return [
                    'ok' => false,
                    'http' => 0,
                    'status' => 'Failed',
                    'message' => 'Lipila API key is not configured.',
                ];
            }

            $headers = [
                'accept: application/json',
                'User-Agent: HouseRentAfrica-Backend/1.0',
                'x-api-key: ' . $this->apiKey,
            ];
            if (strtoupper($method) === 'POST') {
                $headers[] = 'Content-Type: application/json';
            }
            $cb = trim((string) ($callbackUrl ?? $this->callbackUrl));
            if ($cb !== '' && strtoupper($method) === 'POST') {
                $headers[] = 'callbackUrl: ' . $cb;
            }

            $primaryUrl = $this->baseUrl . $endpoint;
            $attempt = $this->sendHttp($method, $primaryUrl, $body, $headers, $timeout);

            // If 401 or network error on one official host, retry ONLY the other official host
            // (blz.lipila.io <-> api.lipila.dev), never dead hosts like api.lipila.io.
            if ($attempt['raw'] === false || in_array($attempt['httpCode'], [0, 401], true)) {
                $altBase = stripos($this->baseUrl, 'blz.lipila.io') !== false
                    ? 'https://api.lipila.dev/api/v1'
                    : 'https://blz.lipila.io/api/v1';
                $retry = $this->sendHttp($method, $altBase . $endpoint, $body, $headers, $timeout);
                if ($retry['raw'] !== false && $retry['httpCode'] >= 200 && $retry['httpCode'] < 400) {
                    $attempt = $retry;
                }
            }

            $raw = $attempt['raw'];
            $curlErr = $attempt['curlErr'];
            $httpCode = $attempt['httpCode'];

            if ($raw === false) {
                return [
                    'ok' => false,
                    'http' => $httpCode,
                    'status' => 'Error',
                    'message' => $curlErr !== '' ? $curlErr : 'Could not reach Lipila.',
                ];
            }

            $decoded = json_decode((string) $raw, true);
            if (!is_array($decoded)) {
                $msg = $httpCode === 401
                    ? 'Lipila authentication failed (HTTP 401). Check your API key and permissions.'
                    : ($httpCode === 403
                        ? 'Lipila access denied (HTTP 403). Check API key permissions or IP whitelist.'
                        : 'Temporary Lipila error (HTTP ' . $httpCode . ').');
                return [
                    'ok' => false,
                    'http' => $httpCode,
                    'status' => 'Error',
                    'message' => $msg,
                ];
            }

            $decoded['http'] = $httpCode;
            $decoded['ok'] = ($httpCode >= 200 && $httpCode < 300);
            return $decoded;
        }

        /**
         * POST /collections/mobile-money
         * Note: Lipila response may omit referenceId, so callers keep their sent $referenceId.
         */
        public function collectMobileMoney(
            string $referenceId,
            float $amount,
            string $accountNumber,
            string $narration,
            string $currency = 'ZMW',
            string $email = '',
            string $referenceData = '',
            ?string $callbackUrl = null
        ): array {
            $payload = [
                'referenceId' => $referenceId,
                'amount' => round($amount, 2),
                'narration' => $narration !== '' ? $narration : 'HouseRent Rent Savings Deposit',
                'accountNumber' => $this->normalizePhone($accountNumber),
                'currency' => strtoupper($currency),
            ];
            if ($email !== '') {
                $payload['email'] = $email;
            }
            if ($referenceData !== '') {
                $payload['referenceData'] = $referenceData;
            }

            $res = $this->request('POST', '/collections/mobile-money', $payload, $callbackUrl);
            if (empty($res['referenceId'])) {
                $res['referenceId'] = $referenceId;
            }
            return $res;
        }

        /**
         * POST /collections/card
         */
        public function collectCard(array $customerInfo, array $collectionRequest, ?string $callbackUrl = null): array
        {
            if (!empty($customerInfo['phoneNumber'])) {
                $customerInfo['phoneNumber'] = $this->normalizePhone((string) $customerInfo['phoneNumber']);
            }
            if (!empty($collectionRequest['accountNumber']) && preg_match('/^[\d+\s-]+$/', (string) $collectionRequest['accountNumber'])) {
                $collectionRequest['accountNumber'] = $this->normalizePhone((string) $collectionRequest['accountNumber']);
            }

            return $this->request('POST', '/collections/card', [
                'customerInfo' => $customerInfo,
                'collectionRequest' => $collectionRequest,
            ], $callbackUrl);
        }

        /**
         * Unwrap Lipila status payloads whether fields sit at root or inside "data".
         */
        private function normalizeStatusPayload(array $res, string $referenceId): array
        {
            $inner = (isset($res['data']) && is_array($res['data'])) ? $res['data'] : [];
            foreach (['status', 'amount', 'currency', 'referenceId', 'identifier', 'paymentType', 'message'] as $field) {
                if ((!isset($res[$field]) || $res[$field] === '' || $res[$field] === null) && isset($inner[$field])) {
                    $res[$field] = $inner[$field];
                }
            }
            if (empty($res['status'])) {
                $res['status'] = (string) ($res['transactionStatus'] ?? $inner['transactionStatus'] ?? $res['state'] ?? $inner['state'] ?? '');
            }
            if (empty($res['referenceId'])) {
                $res['referenceId'] = (string) ($inner['reference'] ?? $referenceId);
            }
            return $res;
        }

        /**
         * Check collection status across Lipila v1 status endpoints.
         */
        public function checkCollectionStatus(string $referenceId): array
        {
            $encoded = rawurlencode($referenceId);
            $attempts = [
                ['GET', '/collections/check-status?referenceId=' . $encoded, null],
                ['GET', '/collections/check-status?reference=' . $encoded, null],
            ];
            $best = ['ok' => false, 'http' => 0, 'status' => 'Error', 'referenceId' => $referenceId, 'message' => 'Could not verify payment status right now.'];
            foreach ($attempts as [$method, $ep, $body]) {
                $res = $this->request($method, $ep, $body);
                $norm = $this->normalizeStatusPayload($res, $referenceId);
                if (!empty($norm['ok'])) {
                    return $norm;
                }
                if ((int) ($best['http'] ?? 0) === 0 || (int) ($norm['http'] ?? 0) === 400) {
                    $best = $norm;
                }
            }
            return $best;
        }

        /**
         * POST /disbursements/mobile-money
         */
        public function disburseMobileMoney(
            string $referenceId,
            float $amount,
            string $accountNumber,
            string $narration = 'HouseRent Savings Payout',
            string $currency = 'ZMW',
            string $referenceData = '',
            ?string $callbackUrl = null
        ): array {
            $payload = [
                'referenceId' => $referenceId,
                'amount' => round($amount, 2),
                'narration' => $narration,
                'accountNumber' => $this->normalizePhone($accountNumber),
                'currency' => strtoupper($currency),
            ];
            if ($referenceData !== '') {
                $payload['referenceData'] = $referenceData;
            }

            $res = $this->request('POST', '/disbursements/mobile-money', $payload, $callbackUrl);
            if (empty($res['referenceId'])) {
                $res['referenceId'] = $referenceId;
            }
            return $res;
        }

        /**
         * POST /disbursements/bank
         */
        public function disburseBank(array $payload, ?string $callbackUrl = null): array
        {
            if (!empty($payload['phoneNumber'])) {
                $payload['phoneNumber'] = $this->normalizePhone((string) $payload['phoneNumber']);
            }
            return $this->request('POST', '/disbursements/bank', $payload, $callbackUrl);
        }

        /**
         * Check disbursement status on Lipila v1.
         */
        public function checkDisbursementStatus(string $referenceId): array
        {
            $encoded = rawurlencode($referenceId);
            $attempts = [
                ['GET', '/disbursements/check-status?referenceId=' . $encoded, null],
                ['GET', '/disbursements/check-status?reference=' . $encoded, null],
            ];
            $best = ['ok' => false, 'http' => 0, 'status' => 'Error', 'referenceId' => $referenceId, 'message' => ''];
            foreach ($attempts as [$method, $ep, $body]) {
                $res = $this->request($method, $ep, $body);
                $norm = $this->normalizeStatusPayload($res, $referenceId);
                if (!empty($norm['ok'])) {
                    return $norm;
                }
                if ((int) ($best['http'] ?? 0) === 0 || (int) ($norm['http'] ?? 0) === 400) {
                    $best = $norm;
                }
            }
            return $best;
        }

        /**
         * Fetch live merchant wallet balance from Lipila v1 (best-effort, 6s timeout).
         *
         * @return array{ok:bool,balance:float,currency:string,source:string}
         */
        public function getBalance(): array
        {
            if (!$this->isConfigured()) {
                return ['ok' => false, 'balance' => 0.0, 'currency' => 'ZMW', 'source' => 'unconfigured'];
            }
            foreach (['/balance', '/accounts/balance', '/merchants/balance'] as $ep) {
                $res = $this->request('GET', $ep, null, null, 6);
                if (!empty($res['ok'])) {
                    $inner = (isset($res['data']) && is_array($res['data'])) ? $res['data'] : $res;
                    foreach (['availableBalance', 'balance', 'currentBalance', 'amount'] as $key) {
                        if (isset($inner[$key]) && is_numeric($inner[$key])) {
                            return [
                                'ok' => true,
                                'balance' => (float) $inner[$key],
                                'currency' => strtoupper(trim((string) ($inner['currency'] ?? 'ZMW'))) ?: 'ZMW',
                                'source' => 'live',
                            ];
                        }
                    }
                }
            }
            return ['ok' => false, 'balance' => 0.0, 'currency' => 'ZMW', 'source' => 'unavailable'];
        }
    }
}

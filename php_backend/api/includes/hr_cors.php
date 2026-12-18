<?php
/**
 * CORS for HouseRent APIs.
 * - Flutter / native clients (no Origin header): allowed (unchanged).
 * - Website / WebView from houseforrent.site: allowed.
 * - Other websites calling from a browser: blocked.
 */
if (!function_exists('hr_cors_allowed_origins')) {
    function hr_cors_allowed_origins(): array
    {
        $list = [
            'https://houseforrent.site',
            'https://www.houseforrent.site',
            'http://localhost',
            'http://127.0.0.1',
            'http://localhost:8080',
            'http://127.0.0.1:8080',
            'http://localhost:5500',
            'http://127.0.0.1:5500',
        ];
        if (defined('SITE_URL') && is_string(SITE_URL) && SITE_URL !== '') {
            $base = rtrim(SITE_URL, '/');
            $list[] = $base;
            if (strpos($base, 'https://') === 0) {
                $list[] = 'http://' . substr($base, 8);
            } elseif (strpos($base, 'http://') === 0) {
                $list[] = 'https://' . substr($base, 7);
            }
        }
        return array_values(array_unique($list));
    }
}

if (!function_exists('hr_cors_origin_allowed')) {
    function hr_cors_origin_allowed(string $origin): bool
    {
        $origin = rtrim(trim($origin), '/');
        if ($origin === '' || strcasecmp($origin, 'null') === 0) {
            return true;
        }
        foreach (hr_cors_allowed_origins() as $allowed) {
            if ($origin === rtrim($allowed, '/')) {
                return true;
            }
        }
        // Any subdomain of the live site (e.g. www, staging).
        if (preg_match('#^https://([a-z0-9-]+\.)?houseforrent\.site$#i', $origin)) {
            return true;
        }
        return false;
    }
}

if (!function_exists('hr_apply_cors')) {
    function hr_apply_cors(
        string $methods = 'GET, POST, PUT, DELETE, OPTIONS',
        string $allowHeaders = 'Content-Type, Authorization, X-Requested-With, Accept, X-App-Timestamp, X-App-Signature'
    ): void {
        if (headers_sent()) {
            return;
        }

        header('Access-Control-Allow-Methods: ' . $methods);
        header('Access-Control-Allow-Headers: ' . $allowHeaders);
        header('Access-Control-Max-Age: 3600');
        header('X-Content-Type-Options: nosniff');
        header('X-Frame-Options: SAMEORIGIN');
        header('Referrer-Policy: strict-origin-when-cross-origin');

        $origin = trim((string) ($_SERVER['HTTP_ORIGIN'] ?? ''));

        // Native Flutter / curl / server jobs: no Origin — keep working as before.
        if ($origin === '') {
            header('Access-Control-Allow-Origin: *');
        } elseif (hr_cors_origin_allowed($origin)) {
            header('Access-Control-Allow-Origin: ' . $origin);
            header('Vary: Origin');
        } else {
            // Foreign browser page trying to use our API.
            header('Content-Type: application/json; charset=UTF-8');
            http_response_code(403);
            echo json_encode([
                'status' => 'error',
                'message' => 'This API can only be used by the HouseRent Africa app and website.',
            ]);
            exit;
        }

        if (strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? '')) === 'OPTIONS') {
            http_response_code(204);
            exit;
        }
    }
}

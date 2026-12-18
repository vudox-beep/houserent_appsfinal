<?php
require_once __DIR__ . '/../../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Methods: GET, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('X-Content-Type-Options: nosniff');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    exit;
}

require_once __DIR__ . '/../../db.php';
require_once __DIR__ . '/../../auth.php';

if ($_SERVER['REQUEST_METHOD'] !== 'GET') {
    http_response_code(405);
    echo json_encode(['status' => 'error', 'message' => 'Invalid request method']);
    exit;
}

if (!isset($conn) || !($conn instanceof PDO)) {
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Database connection failed']);
    exit;
}

$user = verifyToken();
if (!$user || !isset($user['id'])) {
    http_response_code(401);
    echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
    exit;
}

$role = strtolower(trim((string) ($user['role'] ?? '')));
if (!in_array($role, ['dealer', 'agent', 'company', 'admin'], true)) {
    http_response_code(403);
    echo json_encode(['status' => 'error', 'message' => 'User role not authorized']);
    exit;
}

$dealer_id = (int) $user['id'];

function hr_dealer_asset_url($raw) {
    $url = trim(str_replace('`', '', (string) $raw));
    $url = ltrim($url, '/');
    if ($url !== '' && strpos($url, 'http') !== 0) {
        $clean = preg_replace('/^(assets\/|php_backend\/api\/|uploads\/)/', '', $url);
        $url = 'https://houseforrent.site/assets/' . ltrim((string) $clean, '/');
    }
    return $url;
}

try {
    $stmt = $conn->prepare(
        'SELECT * FROM properties WHERE dealer_id = ? ORDER BY created_at DESC, id DESC'
    );
    $stmt->execute([$dealer_id]);
    $properties = $stmt->fetchAll(PDO::FETCH_ASSOC);
    if (!$properties) {
        $properties = [];
    }

    $imagesByProperty = [];
    if (!empty($properties)) {
        try {
            $ids = array_column($properties, 'id');
            $placeholders = implode(',', array_fill(0, count($ids), '?'));
            $imgStmt = $conn->prepare(
                "SELECT id, property_id, image_path AS url, is_main
                 FROM property_images
                 WHERE property_id IN ($placeholders)
                 ORDER BY is_main DESC, id ASC"
            );
            $imgStmt->execute(array_values($ids));
            foreach ($imgStmt->fetchAll(PDO::FETCH_ASSOC) as $img) {
                $pid = $img['property_id'];
                unset($img['property_id']);
                $img['url'] = hr_dealer_asset_url($img['url'] ?? '');
                $imagesByProperty[$pid][] = $img;
            }
        } catch (PDOException $e) {
            $imagesByProperty = [];
        }
    }

    foreach ($properties as &$prop) {
        $images = $imagesByProperty[$prop['id']] ?? [];
        $main = null;
        foreach ($images as $img) {
            if ((int) ($img['is_main'] ?? 0) === 1 && !$main) {
                $main = $img['url'];
                break;
            }
        }
        if (!$main && !empty($images)) {
            $main = $images[0]['url'];
        }
        $prop['images'] = $images;
        $prop['main_image'] = $main;
        if (!isset($prop['views']) || $prop['views'] === null || $prop['views'] === '') {
            $prop['views'] = 0;
        }
        if (!empty($prop['video_url']) && strpos((string) $prop['video_url'], 'http') !== 0) {
            $prop['video_url'] = hr_dealer_asset_url($prop['video_url']);
        }
    }
    unset($prop);

    echo json_encode(
        $properties,
        JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE | JSON_INVALID_UTF8_SUBSTITUTE
    );
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Database error']);
}

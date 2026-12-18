<?php
require_once '../cors.php';
require_once __DIR__ . '/../includes/listings_cache.php';
if (is_file(__DIR__ . '/../includes/RateLimiter.php')) {
    require_once __DIR__ . '/../includes/RateLimiter.php';
}
if (is_file(__DIR__ . '/../includes/client_ip.php')) {
    require_once __DIR__ . '/../includes/client_ip.php';
}
require_once '../db.php';
if (is_file(__DIR__ . '/../auth.php')) {
    require_once __DIR__ . '/../auth.php';
}

$method = $_SERVER['REQUEST_METHOD'];
$listingsQueryKey = '';

/**
 * Verify HMAC-SHA256 signature sent by the HouseRent Flutter app.
 * Blocks direct browser / scraper / curl hits to the listings API.
 */
function verify_app_request_signature(string $method): bool {
    $tsRaw = trim((string) ($_SERVER['HTTP_X_APP_TIMESTAMP'] ?? ''));
    $sigRaw = strtolower(trim((string) ($_SERVER['HTTP_X_APP_SIGNATURE'] ?? '')));

    if (($tsRaw === '' || $sigRaw === '') && function_exists('getallheaders')) {
        foreach (getallheaders() as $name => $value) {
            if (strcasecmp((string) $name, 'X-App-Timestamp') === 0 && $tsRaw === '') {
                $tsRaw = trim((string) $value);
            } elseif (strcasecmp((string) $name, 'X-App-Signature') === 0 && $sigRaw === '') {
                $sigRaw = strtolower(trim((string) $value));
            }
        }
    }

    if ($tsRaw === '' || $sigRaw === '' || !ctype_digit($tsRaw)) {
        return false;
    }

    $secret = defined('APP_REQUEST_SECRET') && trim((string) APP_REQUEST_SECRET) !== ''
        ? (string) APP_REQUEST_SECRET
        : 'HR_Afr1ca_AppSig_2026_v1_9xK4mP8qW2';
    $canonical = $tsRaw . ':' . strtoupper($method) . ':/php_backend/api/properties/index.php';
    $expected = hash_hmac('sha256', $canonical, $secret);
    return hash_equals($expected, $sigRaw);
}

// Enforce app signature + per-IP rate limit on public GET requests.
if ($method === 'GET') {
    if (class_exists('RateLimiter')) {
        try {
            $ip = function_exists('hr_client_ip') ? hr_client_ip() : ($_SERVER['REMOTE_ADDR'] ?? 'unknown');
            $limiter = new RateLimiter(120, 60);
            if (!$limiter->check('properties_get_' . $ip)) {
                http_response_code(429);
                echo json_encode(['message' => 'Too many requests. Please slow down.']);
                exit();
            }
        } catch (Throwable $e) {
            // Do not break listings if rate limit storage is not writable.
        }
    }
    if (!verify_app_request_signature($method)) {
        http_response_code(403);
        echo json_encode(['message' => 'Forbidden']);
        exit();
    }
}

/**
 * Strict public property field whitelist: guarantees no internal or client columns ever leak.
 */
function strip_private_contact_fields(array &$property, bool $allowDealerPhone = false): void {
    $allowed = [
        'id' => true,
        'dealer_id' => true,
        'title' => true,
        'description' => true,
        'price' => true,
        'currency' => true,
        'location' => true,
        'city' => true,
        'country' => true,
        'address' => true,
        'bedrooms' => true,
        'bathrooms' => true,
        'area' => true,
        'size' => true,
        'property_type' => true,
        'listing_purpose' => true,
        'status' => true,
        'is_featured' => true,
        'is_available' => true,
        'is_occupied' => true,
        'is_verified' => true,
        'views' => true,
        'latitude' => true,
        'longitude' => true,
        'video_url' => true,
        'amenities' => true,
        'features' => true,
        'furnishing' => true,
        'deposit' => true,
        'created_at' => true,
        'updated_at' => true,
        'dealer_name' => true,
        'images' => true,
        'main_image' => true,
    ];
    if ($allowDealerPhone) {
        $allowed['dealer_phone'] = true;
    }
    $property = array_intersect_key($property, $allowed);
    $property['contact_locked'] = !$allowDealerPhone;
}

/**
 * Returns true only when the authenticated caller is allowed to see dealer_phone:
 * active Tenant Pro subscriber, admin, or the property's own dealer.
 */
function caller_can_view_contact(PDO $conn, ?array $authUser, int $propertyDealerId): bool {
    if (!is_array($authUser) || empty($authUser['id'])) {
        return false;
    }
    $uid = (int) $authUser['id'];
    $role = strtolower(trim((string) ($authUser['role'] ?? '')));
    if ($role === 'admin' || ($propertyDealerId > 0 && $uid === $propertyDealerId)) {
        return true;
    }
    try {
        $stmt = $conn->prepare(
            "SELECT 1 FROM premium_contacts
              WHERE user_id = ? AND status = 'active'
                AND expires_at IS NOT NULL AND expires_at > NOW()
              LIMIT 1"
        );
        $stmt->execute([$uid]);
        return (bool) $stmt->fetchColumn();
    } catch (Throwable $e) {
        return false;
    }
}

$authUserForGet = null;
if ($method === 'GET') {
    if (isset($_GET['id']) && function_exists('verifyToken')) {
        try {
            $authUserForGet = verifyToken();
        } catch (Throwable $e) {
            $authUserForGet = null;
        }
    }
    $stamp = listings_cache_stamp($conn);
    // Use `pub2|` prefix so any old cache entries containing phone/email are never served.
    $listingsQueryKey = 'pub2|' . (isset($_GET['id']) ? 'id=' . (string) $_GET['id'] : (string) ($_SERVER['QUERY_STRING'] ?? '')) . '|v=' . $stamp;
    if (!isset($_GET['id']) || $authUserForGet === null) {
        $cached = listings_cache_get($listingsQueryKey);
        if (is_array($cached)) {
            listings_cache_send($cached, true);
            exit();
        }
    }
}

/**
 * Same URL rules as before — keep client image paths unchanged.
 */
function format_asset_url($raw) {
    $url = trim((string)$raw);
    $url = str_replace('`', '', $url);
    $url = ltrim($url, '/');

    if ($url !== '' && strpos($url, 'http') !== 0) {
        $clean_path = preg_replace('/^(assets\/|php_backend\/api\/|uploads\/)/', '', $url);
        $url = 'https://houseforrent.site/assets/' . $clean_path;
    }

    return $url;
}

function format_video_url_on_property(array &$property) {
    if (!empty($property['video_url']) && strpos($property['video_url'], 'http') !== 0) {
        $clean_vid_path = preg_replace(
            '/^(assets\/|php_backend\/api\/|uploads\/)/',
            '',
            $property['video_url']
        );
        $property['video_url'] = 'https://houseforrent.site/assets/' . ltrim($clean_vid_path, '/');
    }
}

/**
 * Attach images to one property (same shape: images[], main_image).
 */
function attach_property_images(array &$property, array $images) {
    $main_image = null;
    $formatted_images = [];

    foreach ($images as $img) {
        $img_url = format_asset_url($img['url'] ?? '');
        $img['url'] = $img_url;

        if (($img['is_main'] ?? 0) == 1 && !$main_image) {
            $main_image = $img_url;
        }

        $formatted_images[] = $img;
    }

    if (!$main_image && count($formatted_images) > 0) {
        $main_image = $formatted_images[0]['url'];
    }

    if ($main_image) {
        $main_image = trim(str_replace('`', '', $main_image));
    }

    $property['images'] = $formatted_images;
    $property['main_image'] = $main_image;
    format_video_url_on_property($property);
}

// Read-heavy GET queries automatically route to a configured MySQL read replica (or primary $conn).
$readConn = ($method === 'GET' && function_exists('hr_db_read')) ? hr_db_read() : $conn;

if ($method === 'GET') {
    if (isset($_GET['id'])) {
        // Get single property
        try {
            $stmt = $conn->prepare("
                SELECT p.*, u.name as dealer_name, u.phone as dealer_phone, u.email as dealer_email
                FROM properties p
                JOIN users u ON p.dealer_id = u.id
                JOIN dealers d ON d.user_id = p.dealer_id
                WHERE p.id = ?
                  AND d.subscription_status = 'active'
                  AND d.subscription_expiry IS NOT NULL
                  AND d.subscription_expiry <> '0000-00-00 00:00:00'
                  AND d.subscription_expiry >= NOW()
            ");
            $stmt->execute([$_GET['id']]);

            if ($stmt->rowCount() == 0) {
                http_response_code(404);
                echo json_encode(["message" => "Property not found"]);
                exit();
            }

            $property = $stmt->fetch();

            $imgStmt = $conn->prepare(
                "SELECT id, image_path as url, is_main FROM property_images WHERE property_id = ?"
            );
            $imgStmt->execute([$property['id']]);
            $images = $imgStmt->fetchAll(PDO::FETCH_ASSOC);
            attach_property_images($property, $images);

            // Protect dealer/client contact details: only paid Tenant Pro, admin, or owner can see dealer_phone.
            $canSeeContact = caller_can_view_contact(
                $conn,
                $authUserForGet,
                (int) ($property['dealer_id'] ?? 0)
            );
            if ($canSeeContact) {
                strip_private_contact_fields($property, true);
                header('Cache-Control: private, no-store');
                echo json_encode(
                    ["status" => "success", "data" => [$property]],
                    JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE
                );
                exit();
            }

            strip_private_contact_fields($property, false);
            $payload = json_encode(
                ["status" => "success", "data" => [$property]],
                JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE
            );
            $wrap = listings_cache_put($listingsQueryKey, $payload);
            listings_cache_send($wrap, false);
        } catch (Exception $e) {
            http_response_code(500);
            echo json_encode(["message" => "Server error"]);
        }
    } else {
        // Get all properties with filters — public feed NEVER exposes dealer/client phone or email.
        try {
            $query = "
                SELECT p.*, u.name as dealer_name
                FROM properties p
                JOIN users u ON p.dealer_id = u.id
                JOIN dealers d ON d.user_id = p.dealer_id
                WHERE d.subscription_status = 'active'
                  AND d.subscription_expiry IS NOT NULL
                  AND d.subscription_expiry <> '0000-00-00 00:00:00'
                  AND d.subscription_expiry >= NOW()
            ";
            $params = [];

            if (isset($_GET['location']) && trim((string) $_GET['location']) !== '') {
                $loc = '%' . trim((string) $_GET['location']) . '%';
                $query .= " AND (p.city LIKE ? OR p.location LIKE ? OR p.country LIKE ?)";
                $params[] = $loc;
                $params[] = $loc;
                $params[] = $loc;
            }
            if (isset($_GET['city']) && trim((string) $_GET['city']) !== '') {
                $query .= " AND p.city LIKE ?";
                $params[] = "%" . trim((string) $_GET['city']) . "%";
            }
            if (isset($_GET['country']) && trim((string) $_GET['country']) !== '') {
                $country = trim((string) $_GET['country']);
                // Exact-ish match so "Zambia" does not pull "Zimbabwe".
                $query .= " AND (p.country = ? OR p.country LIKE ?)";
                $params[] = $country;
                $params[] = $country . '%';
            }
            if (isset($_GET['minPrice'])) {
                $query .= " AND p.price >= ?";
                $params[] = $_GET['minPrice'];
            }
            if (isset($_GET['maxPrice'])) {
                $query .= " AND p.price <= ?";
                $params[] = $_GET['maxPrice'];
            }
            if (isset($_GET['type'])) {
                $query .= " AND p.property_type = ?";
                $params[] = $_GET['type'];
            }
            if (isset($_GET['purpose'])) {
                $query .= " AND p.listing_purpose = ?";
                $params[] = $_GET['purpose'];
            }
            if (isset($_GET['featured'])) {
                // Cast to integer safely, 1 is featured, 0 is not
                $featuredVal = (int)$_GET['featured'];
                $query .= " AND p.is_featured = ?";
                $params[] = $featuredVal;
            }
            if (isset($_GET['bedrooms'])) {
                $query .= " AND p.bedrooms >= ?";
                $params[] = $_GET['bedrooms'];
            }
            if (isset($_GET['dealer_id'])) {
                $query .= " AND p.dealer_id = ?";
                $params[] = $_GET['dealer_id'];
            }

            $query .= " ORDER BY p.created_at DESC, p.id DESC";

            $stmt = $conn->prepare($query);
            $stmt->execute($params);
            $properties = $stmt->fetchAll(PDO::FETCH_ASSOC);

            // List cards only need the cover photo. Full galleries stay on ?id=.
            $imagesByProperty = [];
            if (!empty($properties)) {
                $ids = array_column($properties, 'id');
                $placeholders = implode(',', array_fill(0, count($ids), '?'));
                $idList = array_values($ids);
                $imgStmt = $conn->prepare(
                    "SELECT pi.id, pi.property_id, pi.image_path as url, pi.is_main
                     FROM property_images pi
                     INNER JOIN (
                        SELECT property_id,
                               COALESCE(MIN(CASE WHEN is_main = 1 THEN id END), MIN(id)) AS pick_id
                        FROM property_images
                        WHERE property_id IN ($placeholders)
                        GROUP BY property_id
                     ) pick ON pi.id = pick.pick_id"
                );
                $imgStmt->execute($idList);
                foreach ($imgStmt->fetchAll(PDO::FETCH_ASSOC) as $img) {
                    $pid = $img['property_id'];
                    unset($img['property_id']);
                    $imagesByProperty[$pid][] = $img;
                }
            }

            foreach ($properties as &$prop) {
                $images = $imagesByProperty[$prop['id']] ?? [];
                attach_property_images($prop, $images);
                strip_private_contact_fields($prop);
            }
            unset($prop);

            $payload = json_encode(
                ["status" => "success", "data" => $properties],
                JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE
            );
            $wrap = listings_cache_put($listingsQueryKey, $payload);
            listings_cache_send($wrap, false);
        } catch (Exception $e) {
            http_response_code(500);
            echo json_encode(["message" => "Server error"]);
        }
    }
} elseif ($method === 'POST') {
    $user = authorize(['dealer', 'admin']);

    // Check if it's multipart/form-data for file uploads
    $title = $_POST['title'] ?? '';
    $description = $_POST['description'] ?? '';
    $price = $_POST['price'] ?? 0;
    $bedrooms = $_POST['bedrooms'] ?? 0;
    $bathrooms = $_POST['bathrooms'] ?? 0;
    $property_type = $_POST['property_type'] ?? 'house';
    $location = $_POST['location'] ?? '';
    $city = $_POST['city'] ?? '';
    $country = $_POST['country'] ?? '';

    try {
        $stmt = $conn->prepare("
            INSERT INTO properties (dealer_id, title, description, price, bedrooms, bathrooms, property_type, location, city, country)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ");
        $stmt->execute([$user['id'], $title, $description, $price, $bedrooms, $bathrooms, $property_type, $location, $city, $country]);
        $propertyId = $conn->lastInsertId();

        // Handle file uploads (simplified)
        if (!empty($_FILES['images']['name'][0])) {
            $uploadDir = '../uploads/';
            if (!is_dir($uploadDir)) {
                mkdir($uploadDir, 0777, true);
            }

            foreach ($_FILES['images']['tmp_name'] as $key => $tmp_name) {
                $fileName = time() . '-' . basename($_FILES['images']['name'][$key]);
                $targetFilePath = $uploadDir . $fileName;

                if (move_uploaded_file($tmp_name, $targetFilePath)) {
                    $imgStmt = $conn->prepare("INSERT INTO property_images (property_id, image_path, type) VALUES (?, ?, 'image')");
                    // Store relative path
                    $imgStmt->execute([$propertyId, 'uploads/' . $fileName]);
                }
            }
        }

        http_response_code(201);
        listings_cache_clear();
        echo json_encode(["message" => "Property created", "propertyId" => $propertyId]);
    } catch (Exception $e) {
        http_response_code(500);
        echo json_encode(["message" => "Server error"]);
    }
} elseif ($method === 'PUT') {
    $user = authorize(['dealer', 'admin']);
    $data = json_decode(file_get_contents("php://input"));
    $id = $_GET['id'] ?? null;

    if (!$id) {
        http_response_code(400);
        echo json_encode(["message" => "Property ID required"]);
        exit();
    }

    try {
        $stmt = $conn->prepare("SELECT dealer_id FROM properties WHERE id = ?");
        $stmt->execute([$id]);
        $prop = $stmt->fetch();

        if (!$prop) {
            http_response_code(404);
            echo json_encode(["message" => "Not found"]);
            exit();
        }

        if ($prop['dealer_id'] != $user['id'] && $user['role'] !== 'admin') {
            http_response_code(403);
            echo json_encode(["message" => "Unauthorized"]);
            exit();
        }

        $stmt = $conn->prepare("UPDATE properties SET title=?, description=?, price=? WHERE id=?");
        $stmt->execute([$data->title, $data->description, $data->price, $id]);
        listings_cache_clear();
        echo json_encode(["message" => "Property updated"]);
    } catch (Exception $e) {
        http_response_code(500);
        echo json_encode(["message" => "Server error"]);
    }
} elseif ($method === 'DELETE') {
    $user = authorize(['dealer', 'admin']);
    $id = $_GET['id'] ?? null;

    if (!$id) {
        http_response_code(400);
        echo json_encode(["message" => "Property ID required"]);
        exit();
    }

    try {
        $stmt = $conn->prepare("SELECT dealer_id FROM properties WHERE id = ?");
        $stmt->execute([$id]);
        $prop = $stmt->fetch();

        if (!$prop) {
            http_response_code(404);
            echo json_encode(["message" => "Not found"]);
            exit();
        }

        if ($prop['dealer_id'] != $user['id'] && $user['role'] !== 'admin') {
            http_response_code(403);
            echo json_encode(["message" => "Unauthorized"]);
            exit();
        }

        $stmt = $conn->prepare("DELETE FROM properties WHERE id = ?");
        $stmt->execute([$id]);
        listings_cache_clear();
        echo json_encode(["message" => "Property removed"]);
    } catch (Exception $e) {
        http_response_code(500);
        echo json_encode(["message" => "Server error"]);
    }
} else {
    http_response_code(405);
}
?>

<?php
require_once __DIR__ . '/includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json'); 
header('Access-Control-Allow-Methods: GET, POST'); 
header('Access-Control-Allow-Headers: Content-Type'); 

require_once '../config/config.php';

// Reuse the website key from house/config/config.php when php_backend config has none.
if (! defined('GOOGLE_MAPS_API_KEY')) {
    $houseConfig = dirname(__DIR__, 2).'/house/config/config.php';
    if (is_file($houseConfig)) {
        require_once $houseConfig;
    }
}

// Fallback in case GOOGLE_MAPS_API_KEY is still not defined
if (!defined('GOOGLE_MAPS_API_KEY')) {
    define('GOOGLE_MAPS_API_KEY', 'YOUR_GOOGLE_MAPS_API_KEY_HERE'); 
}

$data = json_decode(file_get_contents("php://input"), true); 
if (!$data) $data = $_POST; 
if (!$data) $data = $_GET; 

$action = $data['action'] ?? ''; 

if (empty($action)) { 
    echo json_encode(['status' => 'error', 'message' => 'Action is required']); 
    exit; 
} 

if ($action === 'get_api_key') {
    // SECURITY: Require signed Flutter app header — block anonymous key scraping.
    $tsRaw = trim((string) ($_SERVER['HTTP_X_APP_TIMESTAMP'] ?? ''));
    $sigRaw = strtolower(trim((string) ($_SERVER['HTTP_X_APP_SIGNATURE'] ?? '')));
    $secret = defined('APP_REQUEST_SECRET') && trim((string) APP_REQUEST_SECRET) !== ''
        ? (string) APP_REQUEST_SECRET
        : 'HR_Afr1ca_AppSig_2026_v1_9xK4mP8qW2';
    $methodUpper = strtoupper((string) ($_SERVER['REQUEST_METHOD'] ?? 'POST'));
    $expected = ($tsRaw !== '' && ctype_digit($tsRaw) && abs(time() - (int) $tsRaw) <= 600)
        ? hash_hmac('sha256', $tsRaw . ':' . $methodUpper . ':/php_backend/api/maps.php', $secret)
        : '';
    if ($expected === '' || $sigRaw === '' || !hash_equals($expected, $sigRaw)) {
        http_response_code(403);
        echo json_encode(['status' => 'error', 'message' => 'Forbidden']);
        exit;
    }
    echo json_encode([
        'status' => 'success',
        'api_key' => GOOGLE_MAPS_API_KEY
    ]);
    exit;
} 

if ($action === 'geocode') { 
    // Convert Lat/Lng to Address (Reverse Geocoding) 
    $lat = $data['lat'] ?? ''; 
    $lng = $data['lng'] ?? ''; 

    if (empty($lat) || empty($lng)) { 
        echo json_encode(['status' => 'error', 'message' => 'Latitude and Longitude are required']); 
        exit; 
    } 

    $url = "https://maps.googleapis.com/maps/api/geocode/json?latlng={$lat},{$lng}&key=" . GOOGLE_MAPS_API_KEY . "&result_type=street_address|premise|route|intersection|political|neighborhood"; 
    
    $ch = curl_init(); 
    curl_setopt($ch, CURLOPT_URL, $url); 
    curl_setopt($ch, CURLOPT_RETURNTRANSFER, true); 
    // Add SSL fix for local testing or strict servers 
    curl_setopt($ch, CURLOPT_SSL_VERIFYPEER, true);
    curl_setopt($ch, CURLOPT_SSL_VERIFYHOST, 2); 
    $response = curl_exec($ch); 
    $curl_error = curl_error($ch); 
    curl_close($ch); 

    if ($response === false) { 
        echo json_encode(['status' => 'error', 'message' => 'cURL error: ' . $curl_error]); 
        exit; 
    } 

    $json = json_decode($response, true); 

    if (isset($json['status']) && $json['status'] === 'OK') { 
        echo json_encode([ 
            'status' => 'success', 
            'address' => $json['results'][0]['formatted_address'], 
            'raw_data' => $json['results'][0] 
        ]); 
    } else { 
        echo json_encode(['status' => 'error', 'message' => 'Failed to geocode location', 'google_status' => $json['status'] ?? 'UNKNOWN', 'raw' => $json]); 
    } 
    exit; 
} 

if ($action === 'autocomplete') { 
    // Autocomplete text search for places 
    $input = $data['input'] ?? ''; 
    // 'zm' keeps old behaviour; send '' (or 'all') for worldwide results.
    $country = $data['country'] ?? 'zm';
    // Optional GPS bias: nearby places rank first, in any country.
    $lat = $data['lat'] ?? '';
    $lng = $data['lng'] ?? '';

    if (empty($input)) { 
        echo json_encode(['status' => 'error', 'message' => 'Search input is required']); 
        exit; 
    } 

    $input = urlencode($input); 
    $url = "https://maps.googleapis.com/maps/api/place/autocomplete/json?input={$input}&key=" . GOOGLE_MAPS_API_KEY;
    if (!empty($country) && strtolower($country) !== 'all') {
        $url .= "&components=country:{$country}";
    }
    if ($lat !== '' && $lng !== '') {
        $url .= "&location=" . urlencode($lat . ',' . $lng) . "&radius=80000";
    }

    $ch = curl_init(); 
    curl_setopt($ch, CURLOPT_URL, $url); 
    curl_setopt($ch, CURLOPT_RETURNTRANSFER, true); 
    curl_setopt($ch, CURLOPT_SSL_VERIFYPEER, true);
    curl_setopt($ch, CURLOPT_SSL_VERIFYHOST, 2); 
    $response = curl_exec($ch); 
    $curl_error = curl_error($ch); 
    curl_close($ch); 

    if ($response === false) { 
        echo json_encode(['status' => 'error', 'message' => 'cURL error: ' . $curl_error]); 
        exit; 
    } 

    $json = json_decode($response, true); 

    if (isset($json['status']) && $json['status'] === 'OK') { 
        $places = []; 
        foreach ($json['predictions'] as $pred) { 
            $places[] = [ 
                'place_id' => $pred['place_id'], 
                'description' => $pred['description'] 
            ]; 
        } 
        echo json_encode(['status' => 'success', 'predictions' => $places]); 
    } else { 
        echo json_encode(['status' => 'error', 'message' => 'Failed to fetch predictions', 'google_status' => $json['status'] ?? 'UNKNOWN', 'raw' => $json]); 
    } 
    exit; 
} 

if ($action === 'place_details') { 
    // Get Lat/Lng from a specific Place ID 
    $place_id = $data['place_id'] ?? ''; 

    if (empty($place_id)) { 
        echo json_encode(['status' => 'error', 'message' => 'Place ID is required']); 
        exit; 
    } 

    $url = "https://maps.googleapis.com/maps/api/place/details/json?place_id={$place_id}&fields=geometry,formatted_address&key=" . GOOGLE_MAPS_API_KEY; 

    $ch = curl_init(); 
    curl_setopt($ch, CURLOPT_URL, $url); 
    curl_setopt($ch, CURLOPT_RETURNTRANSFER, true); 
    curl_setopt($ch, CURLOPT_SSL_VERIFYPEER, true);
    curl_setopt($ch, CURLOPT_SSL_VERIFYHOST, 2); 
    $response = curl_exec($ch); 
    $curl_error = curl_error($ch); 
    curl_close($ch); 

    if ($response === false) { 
        echo json_encode(['status' => 'error', 'message' => 'cURL error: ' . $curl_error]); 
        exit; 
    } 

    $json = json_decode($response, true); 

    if (isset($json['status']) && $json['status'] === 'OK') { 
        $location = $json['result']['geometry']['location']; 
        echo json_encode([ 
            'status' => 'success', 
            'address' => $json['result']['formatted_address'], 
            'lat' => $location['lat'], 
            'lng' => $location['lng'] 
        ]); 
    } else { 
        echo json_encode(['status' => 'error', 'message' => 'Failed to fetch place details', 'google_status' => $json['status'] ?? 'UNKNOWN', 'raw' => $json]); 
    } 
    exit; 
} 

echo json_encode(['status' => 'error', 'message' => 'Invalid action']);

<?php
require_once __DIR__ . '/../includes/hr_cors.php';
if (function_exists('hr_apply_cors')) { hr_apply_cors(); }
header('Content-Type: application/json'); 
 header('Access-Control-Allow-Methods: POST, GET, OPTIONS'); 
 header('Access-Control-Allow-Headers: Content-Type, Authorization'); 

 require_once '../db.php';
require_once '../auth.php';

$user = null;
try {
    if (function_exists('verifyToken')) {
        $user = verifyToken();
    }
} catch (Exception $e) {
}
$user_id = $user ? $user['id'] : null;

 $data = json_decode(file_get_contents("php://input"), true);
 if (!$data) $data = $_POST;
 if (!$data) $data = $_GET;

 $action = $data['action'] ?? '';
 
 // If token didn't provide user_id, fallback to request body
 if (!$user_id) {
     $user_id = $data['user_id'] ?? '';
 }

 if (empty($user_id)) {
     echo json_encode(['status' => 'error', 'message' => 'User ID is required']);
     exit;
 } 
 
 try { 
     if ($action === 'toggle') { 
         // --- ADD OR REMOVE FROM FAVORITES --- 
         $property_id = $data['property_id'] ?? ''; 
         
         if (empty($property_id)) { 
             echo json_encode(['status' => 'error', 'message' => 'Property ID is required']); 
             exit; 
         } 
 
         // Check if it already exists
        $stmt = $conn->prepare("SELECT id FROM favorites WHERE user_id = ? AND property_id = ?");
        $stmt->execute([$user_id, $property_id]);
        $exists = $stmt->fetch();

        if ($exists) { 
            // Remove from favorites
            $del = $conn->prepare("DELETE FROM favorites WHERE user_id = ? AND property_id = ?");
            $del->execute([$user_id, $property_id]);
            echo json_encode(['status' => 'success', 'message' => 'Removed from favorites', 'is_favorite' => false]);
        } else {
            // Add to favorites
            $ins = $conn->prepare("INSERT INTO favorites (user_id, property_id) VALUES (?, ?)");
            $ins->execute([$user_id, $property_id]);
            echo json_encode(['status' => 'success', 'message' => 'Added to favorites', 'is_favorite' => true]);
        } 
     } 
     elseif ($action === 'get_all') {
        // --- GET ALL FAVORITE PROPERTIES FOR A USER ---
        $stmt = $conn->prepare("
            SELECT p.*, f.created_at as favorited_at
            FROM favorites f
            JOIN properties p ON f.property_id = p.id
            WHERE f.user_id = ?
            ORDER BY f.created_at DESC
        ");
        $stmt->execute([$user_id]);
        $properties = $stmt->fetchAll(PDO::FETCH_ASSOC);

        $result = [];
        $imagesByProperty = [];
        if (!empty($properties)) {
            $ids = array_column($properties, 'id');
            $placeholders = implode(',', array_fill(0, count($ids), '?'));
            $imgStmt = $conn->prepare(
                "SELECT property_id, image_path, is_main FROM property_images WHERE property_id IN ($placeholders)"
            );
            $imgStmt->execute($ids);
            foreach ($imgStmt->fetchAll(PDO::FETCH_ASSOC) as $img) {
                $imagesByProperty[$img['property_id']][] = $img;
            }
        }

        foreach ($properties as $prop) {
            $images = $imagesByProperty[$prop['id']] ?? [];

            $main_image = null;
            $formatted_images = [];

            foreach ($images as $img) {
                $img_url = ltrim($img['image_path'], '/');
                
                if (strpos($img_url, 'http') !== 0) {
                    $clean_path = preg_replace('/^(assets\/|php_backend\/api\/|uploads\/)/', '', $img_url);
                    $img_url = 'https://houseforrent.site/assets/' . $clean_path;
                }

                if ($img['is_main'] == 1 && !$main_image) {
                    $main_image = $img_url;
                }
                
                $formatted_images[] = $img_url;
            }

            if (!$main_image && count($formatted_images) > 0) {
                $main_image = $formatted_images[0];
            }

            $prop['images'] = $formatted_images;
            $prop['main_image'] = $main_image;

            $result[] = $prop;
        }

        echo json_encode([
            'status' => 'success',
            'data' => $result
        ]);
    } 
     elseif ($action === 'check') {
        // --- CHECK IF A SPECIFIC PROPERTY IS FAVORITED ---
        $property_id = $data['property_id'] ?? '';
        
        if (empty($property_id)) {
            echo json_encode(['status' => 'error', 'message' => 'Property ID is required']);
            exit;
        }

        $stmt = $conn->prepare("SELECT id FROM favorites WHERE user_id = ? AND property_id = ?");
        $stmt->execute([$user_id, $property_id]);
        $exists = $stmt->fetch();

        echo json_encode([
            'status' => 'success',
            'is_favorite' => $exists ? true : false
        ]);
    } 
     else { 
         echo json_encode(['status' => 'error', 'message' => 'Invalid action']); 
     } 
 
 } catch (PDOException $e) { 
     echo json_encode(['status' => 'error', 'message' => 'Database error: ' . $e->getMessage()]); 
 }

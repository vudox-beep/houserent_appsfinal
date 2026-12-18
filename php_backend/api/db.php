<?php
// db.php — Primary MySQL connection with PDO persistent connection pooling + Read Replica loader
$host = defined('DB_HOST') ? DB_HOST : "localhost";
$port = defined('DB_PORT') ? (int) DB_PORT : 3306;
$db_name = defined('DB_NAME') ? DB_NAME : "atphieleqa_house";
$username = defined('DB_USER') ? DB_USER : "root";
$password = defined('DB_PASS') ? DB_PASS : "";
$usePersistentPool = !defined('DB_PERSISTENT') || (bool) DB_PERSISTENT;

try {
    $dsn = "mysql:host=" . $host . ($port > 0 && $port !== 3306 ? ";port=" . $port : "") . ";dbname=" . $db_name . ";charset=utf8mb4";
    $conn = new PDO($dsn, $username, $password, [
        PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
        PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        PDO::ATTR_PERSISTENT => $usePersistentPool,
        PDO::ATTR_EMULATE_PREPARES => false,
        PDO::ATTR_TIMEOUT => 5,
    ]);
    $conn->exec("SET NAMES utf8mb4");
    if (is_file(__DIR__ . '/includes/db_replica.php')) {
        require_once __DIR__ . '/includes/db_replica.php';
    }
} catch(PDOException $exception) {
    http_response_code(500);
    echo json_encode(["message" => "Connection error"]);
    exit();
}
?>

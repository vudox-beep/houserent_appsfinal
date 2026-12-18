<?php
/**
 * One-click runner for digital leases migration (admin only).
 * Live URL: https://houseforrent.site/admin/run_digital_leases.php
 */
require_once __DIR__ . '/../config/config.php';

if (session_status() === PHP_SESSION_NONE) {
    session_start();
}
if (!isset($_SESSION['user_id']) || ($_SESSION['user_role'] ?? '') !== 'admin') {
    header('Location: ../login.php');
    exit;
}

$sqlFile = __DIR__ . '/../database/migrations/20260831_digital_rental_leases.sql';
$messages = [];

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    try {
        $pdo = new PDO(
            'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
            DB_USER,
            DB_PASS,
            [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
        );
        if (!is_file($sqlFile)) {
            throw new RuntimeException('Migration file missing: ' . $sqlFile);
        }
        $sql = file_get_contents($sqlFile);
        $pdo->exec($sql);
        $messages[] = ['ok', 'rental_leases table created/verified successfully.'];
    } catch (Throwable $e) {
        $messages[] = ['err', $e->getMessage()];
    }
}

$exists = false;
try {
    $pdo = new PDO(
        'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
        DB_USER,
        DB_PASS,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION]
    );
    $exists = (bool) $pdo->query("SHOW TABLES LIKE 'rental_leases'")->fetchColumn();
} catch (Throwable $e) {
    $messages[] = ['err', 'Could not check table: ' . $e->getMessage()];
}
$base = rtrim(SITE_URL, '/');
?>
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <title>Run Digital Leases Migration</title>
    <link href="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/css/bootstrap.min.css" rel="stylesheet">
    <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/bootstrap-icons@1.10.0/font/bootstrap-icons.css">
    <style>
        .admin-sidebar { min-height: 100vh; background: #2c3e50; color: white; width: 250px; position: fixed; }
        .sidebar-brand { padding: 20px; font-size: 1.5rem; font-weight: bold; color: #f1c40f; text-decoration: none; display: block; text-align: center; }
        .sidebar-nav { list-style: none; padding: 0; }
        .sidebar-link { display: block; padding: 15px 20px; color: rgba(255,255,255,0.8); text-decoration: none; }
        .sidebar-link:hover, .sidebar-link.active { background: rgba(255,255,255,0.1); color: white; border-left: 4px solid #f1c40f; }
        .sidebar-link i { margin-right: 10px; }
        .admin-main { margin-left: 250px; padding: 30px; background:#f8f9fa; min-height:100vh; }
    </style>
</head>
<body>
<?php include __DIR__ . '/includes/sidebar.php'; ?>
<div class="admin-main">
    <h1 class="h3 mb-3">Digital Leases Migration</h1>
    <p class="text-muted">Creates the <code>rental_leases</code> table used by admin, dealer, and tenant lease pages.</p>
    <?php foreach ($messages as $m): ?>
        <div class="alert alert-<?php echo $m[0] === 'ok' ? 'success' : 'danger'; ?>"><?php echo htmlspecialchars($m[1]); ?></div>
    <?php endforeach; ?>
    <div class="alert alert-<?php echo $exists ? 'success' : 'warning'; ?>">
        Table <code>rental_leases</code>: <strong><?php echo $exists ? 'exists' : 'missing'; ?></strong>
    </div>
    <form method="post" class="d-inline">
        <button class="btn btn-primary" type="submit">Run migration</button>
    </form>
    <a class="btn btn-outline-secondary" href="<?php echo htmlspecialchars($base); ?>/admin/leases.php">Open Digital Leases</a>
</div>
</body>
</html>

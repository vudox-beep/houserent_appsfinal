<?php
require_once __DIR__ . '/../config/config.php';
require_once __DIR__ . '/../includes/rental_lease_helpers.php';

if (session_status() === PHP_SESSION_NONE) {
    session_start();
}
if (!isset($_SESSION['user_id']) || ($_SESSION['user_role'] ?? '') !== 'admin') {
    header('Location: ../login.php');
    exit;
}

$pdo = new PDO(
    'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
    DB_USER,
    DB_PASS,
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
);

$success = '';
$error = '';
$viewLease = null;
$tableReady = true;

try {
    $pdo->query('SELECT 1 FROM rental_leases LIMIT 1');
} catch (Throwable $e) {
    $tableReady = false;
    $error = 'Lease table missing. Run the migration first.';
}

if ($tableReady && $_SERVER['REQUEST_METHOD'] === 'POST' && ($_POST['action'] ?? '') === 'cancel') {
    $leaseId = (int) ($_POST['lease_id'] ?? 0);
    $lease = hr_lease_get($pdo, $leaseId);
    if (!$lease) {
        $error = 'Lease not found.';
    } elseif (($lease['status'] ?? '') === 'signed') {
        $error = 'Signed leases cannot be cancelled by admin cancel (keep for records).';
    } else {
        $pdo->prepare("UPDATE rental_leases SET status = 'cancelled' WHERE id = ?")->execute([$leaseId]);
        $success = 'Lease cancelled.';
    }
}

$leaseIdGet = (int) ($_GET['id'] ?? 0);
if ($tableReady && $leaseIdGet > 0) {
    $viewLease = hr_lease_get($pdo, $leaseIdGet);
}

$leases = [];
$stats = ['total' => 0, 'pending' => 0, 'signed' => 0, 'cancelled' => 0];
if ($tableReady) {
    $statusFilter = strtolower(trim((string) ($_GET['status'] ?? 'all')));
    $sql = "SELECT id, rental_id, property_title, dealer_name, tenant_name, rent_amount, currency,
                   status, dealer_signed_at, tenant_signed_at, created_at, updated_at
            FROM rental_leases";
    $params = [];
    if (in_array($statusFilter, ['draft', 'pending_tenant', 'pending_dealer', 'signed', 'cancelled'], true)) {
        $sql .= ' WHERE status = ?';
        $params[] = $statusFilter;
    }
    $sql .= ' ORDER BY updated_at DESC LIMIT 200';
    $stmt = $pdo->prepare($sql);
    $stmt->execute($params);
    $leases = $stmt->fetchAll();

    $counts = $pdo->query(
        "SELECT status, COUNT(*) AS c FROM rental_leases GROUP BY status"
    )->fetchAll();
    foreach ($counts as $row) {
        $stats['total'] += (int) $row['c'];
        if (($row['status'] ?? '') === 'signed') {
            $stats['signed'] = (int) $row['c'];
        } elseif (($row['status'] ?? '') === 'cancelled') {
            $stats['cancelled'] = (int) $row['c'];
        } elseif (strpos((string) ($row['status'] ?? ''), 'pending') === 0 || ($row['status'] ?? '') === 'draft') {
            $stats['pending'] += (int) $row['c'];
        }
    }
}

$base = rtrim(SITE_URL, '/');
?>
<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <title>Digital Leases - Admin</title>
    <link href="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/css/bootstrap.min.css" rel="stylesheet">
    <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/bootstrap-icons@1.10.0/font/bootstrap-icons.css">
    <link rel="stylesheet" href="../assets/css/style.css">
    <style>
        .admin-sidebar { min-height: 100vh; background: #2c3e50; color: white; width: 250px; position: fixed; }
        .sidebar-brand { padding: 20px; font-size: 1.5rem; font-weight: bold; color: #f1c40f; text-decoration: none; display: block; text-align: center; }
        .sidebar-nav { list-style: none; padding: 0; }
        .sidebar-link { display: block; padding: 15px 20px; color: rgba(255,255,255,0.8); text-decoration: none; transition: 0.3s; }
        .sidebar-link:hover, .sidebar-link.active { background: rgba(255,255,255,0.1); color: white; border-left: 4px solid #f1c40f; }
        .sidebar-link i { margin-right: 10px; }
        .admin-main { margin-left: 250px; padding: 30px; background-color: #f8f9fa; min-height: 100vh; }
    </style>
</head>
<body>
<?php include __DIR__ . '/includes/sidebar.php'; ?>
<div class="admin-main">
    <div class="d-flex justify-content-between align-items-center mb-4 flex-wrap gap-2">
        <h2 class="mb-0"><i class="bi bi-file-earmark-text-fill text-warning"></i> Digital Leases</h2>
        <div class="d-flex gap-2">
            <a class="btn btn-outline-secondary" href="<?php echo htmlspecialchars($base); ?>/admin/run_digital_leases.php">Run DB migration</a>
            <a class="btn btn-outline-primary" href="<?php echo htmlspecialchars($base); ?>/admin/leases.php">Refresh</a>
        </div>
    </div>

    <?php if ($success): ?><div class="alert alert-success"><?php echo htmlspecialchars($success); ?></div><?php endif; ?>
    <?php if ($error): ?><div class="alert alert-danger"><?php echo htmlspecialchars($error); ?>
        <?php if (!$tableReady): ?>
            <div class="mt-2"><a class="btn btn-sm btn-danger" href="run_digital_leases.php">Open migration runner</a></div>
        <?php endif; ?>
    </div><?php endif; ?>

    <?php if ($tableReady): ?>
    <div class="row g-3 mb-4">
        <div class="col-md-3"><div class="card border-0 shadow-sm"><div class="card-body"><div class="text-muted small">Total</div><div class="fs-3 fw-bold"><?php echo (int)$stats['total']; ?></div></div></div></div>
        <div class="col-md-3"><div class="card border-0 shadow-sm"><div class="card-body"><div class="text-muted small">Pending</div><div class="fs-3 fw-bold text-warning"><?php echo (int)$stats['pending']; ?></div></div></div></div>
        <div class="col-md-3"><div class="card border-0 shadow-sm"><div class="card-body"><div class="text-muted small">Signed</div><div class="fs-3 fw-bold text-success"><?php echo (int)$stats['signed']; ?></div></div></div></div>
        <div class="col-md-3"><div class="card border-0 shadow-sm"><div class="card-body"><div class="text-muted small">Cancelled</div><div class="fs-3 fw-bold text-secondary"><?php echo (int)$stats['cancelled']; ?></div></div></div></div>
    </div>

    <div class="mb-3 d-flex flex-wrap gap-2">
        <?php foreach (['all','pending_tenant','pending_dealer','signed','cancelled','draft'] as $st): ?>
            <a class="btn btn-sm <?php echo (($statusFilter ?? 'all') === $st) ? 'btn-dark' : 'btn-outline-dark'; ?>"
               href="leases.php?status=<?php echo urlencode($st); ?>"><?php echo htmlspecialchars($st); ?></a>
        <?php endforeach; ?>
    </div>

    <?php if ($viewLease): ?>
        <div class="card shadow-sm border-0 mb-4">
            <div class="card-body">
                <div class="d-flex justify-content-between">
                    <h4><?php echo htmlspecialchars($viewLease['property_title']); ?></h4>
                    <span class="badge bg-dark"><?php echo htmlspecialchars($viewLease['status']); ?></span>
                </div>
                <p class="text-muted">
                    Landlord: <?php echo htmlspecialchars($viewLease['dealer_name']); ?> ·
                    Tenant: <?php echo htmlspecialchars($viewLease['tenant_name']); ?> ·
                    Rental #<?php echo (int)$viewLease['rental_id']; ?>
                </p>
                <pre class="bg-light p-3 rounded" style="white-space:pre-wrap;font-size:13px;"><?php echo htmlspecialchars($viewLease['terms_body']); ?></pre>
                <div class="row g-3">
                    <div class="col-md-6">
                        <strong>Landlord signed:</strong>
                        <?php echo $viewLease['dealer_signed_at'] ? htmlspecialchars($viewLease['dealer_signed_name'] . ' @ ' . $viewLease['dealer_signed_at']) : '—'; ?>
                    </div>
                    <div class="col-md-6">
                        <strong>Tenant signed:</strong>
                        <?php echo $viewLease['tenant_signed_at'] ? htmlspecialchars($viewLease['tenant_signed_name'] . ' @ ' . $viewLease['tenant_signed_at']) : '—'; ?>
                    </div>
                </div>
                <a href="leases.php" class="btn btn-outline-secondary mt-3">Back</a>
            </div>
        </div>
    <?php endif; ?>

    <div class="card shadow-sm border-0">
        <div class="table-responsive">
            <table class="table table-hover mb-0 align-middle">
                <thead class="bg-light">
                    <tr>
                        <th class="ps-3">ID</th>
                        <th>Property</th>
                        <th>Landlord</th>
                        <th>Tenant</th>
                        <th>Status</th>
                        <th>Updated</th>
                        <th class="text-end pe-3">Action</th>
                    </tr>
                </thead>
                <tbody>
                <?php if (empty($leases)): ?>
                    <tr><td colspan="7" class="text-center text-muted py-4">No leases found.</td></tr>
                <?php else: foreach ($leases as $l): ?>
                    <tr>
                        <td class="ps-3">#<?php echo (int)$l['id']; ?></td>
                        <td><?php echo htmlspecialchars($l['property_title']); ?></td>
                        <td><?php echo htmlspecialchars($l['dealer_name']); ?></td>
                        <td><?php echo htmlspecialchars($l['tenant_name']); ?></td>
                        <td><span class="badge bg-secondary"><?php echo htmlspecialchars($l['status']); ?></span></td>
                        <td class="small text-muted"><?php echo htmlspecialchars($l['updated_at']); ?></td>
                        <td class="text-end pe-3">
                            <a class="btn btn-sm btn-outline-primary" href="leases.php?id=<?php echo (int)$l['id']; ?>">View</a>
                            <?php if (!in_array($l['status'], ['signed', 'cancelled'], true)): ?>
                            <form method="post" class="d-inline" onsubmit="return confirm('Cancel this lease?');">
                                <input type="hidden" name="action" value="cancel">
                                <input type="hidden" name="lease_id" value="<?php echo (int)$l['id']; ?>">
                                <button class="btn btn-sm btn-outline-danger">Cancel</button>
                            </form>
                            <?php endif; ?>
                        </td>
                    </tr>
                <?php endforeach; endif; ?>
                </tbody>
            </table>
        </div>
    </div>
    <?php endif; ?>
</div>
<script src="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/js/bootstrap.bundle.min.js"></script>
</body>
</html>

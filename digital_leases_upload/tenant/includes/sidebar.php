<?php
$hrBase = rtrim(defined('SITE_URL') ? SITE_URL : '', '/');
$hrTenant = $hrBase !== '' ? $hrBase . '/tenant' : '';
$tLink = static function (string $file) use ($hrTenant): string {
    return $hrTenant !== '' ? ($hrTenant . '/' . $file) : $file;
};

$pendingTenantLeases = 0;
try {
    if (!isset($pdo) && !isset($conn)) {
        // best-effort; ignore if DB not ready in this include
    } else {
        $dbLease = $pdo ?? $conn ?? null;
        if ($dbLease instanceof PDO && !empty($_SESSION['user_id'])) {
            $ls = $dbLease->prepare(
                "SELECT COUNT(*) FROM rental_leases
                 WHERE tenant_id = ? AND status IN ('pending_tenant','pending_dealer','draft')
                   AND tenant_signed_at IS NULL"
            );
            $ls->execute([(int) $_SESSION['user_id']]);
            $pendingTenantLeases = (int) $ls->fetchColumn();
        }
    }
} catch (Throwable $e) {
    $pendingTenantLeases = 0;
}
?>
<div class="dealer-sidebar shadow">
    <a href="<?php echo htmlspecialchars($hrBase !== '' ? $hrBase . '/index.php' : '../index.php'); ?>" class="sidebar-brand">
        <i class="bi bi-house-heart-fill"></i> <?php echo SITE_NAME; ?>
    </a>
    
    <ul class="sidebar-nav">
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('dashboard.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'dashboard.php' ? 'active' : ''; ?>">
                <i class="bi bi-speedometer2"></i> Dashboard
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('my_rental.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'my_rental.php' ? 'active' : ''; ?>">
                <i class="bi bi-house-door-fill"></i> My Rental
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('leases.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'leases.php' ? 'active' : ''; ?> d-flex justify-content-between align-items-center">
                <span><i class="bi bi-file-earmark-text-fill"></i> My Leases</span>
                <?php if ($pendingTenantLeases > 0): ?>
                    <span class="badge bg-warning text-dark rounded-pill small"><?php echo $pendingTenantLeases; ?></span>
                <?php endif; ?>
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('saved_properties.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'saved_properties.php' ? 'active' : ''; ?>">
                <i class="bi bi-heart-fill"></i> Saved Properties
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('payments.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'payments.php' ? 'active' : ''; ?>">
                <i class="bi bi-wallet2"></i> Rent Payments
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('moving_bookings.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'moving_bookings.php' ? 'active' : ''; ?>">
                <i class="bi bi-truck"></i> Book a Moving Driver
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('savings_receipts.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'savings_receipts.php' ? 'active' : ''; ?>">
                <i class="bi bi-receipt"></i> Savings Receipts
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo htmlspecialchars($tLink('profile.php')); ?>" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'profile.php' ? 'active' : ''; ?>">
                <i class="bi bi-person-circle"></i> Profile
            </a>
        </li>
        <li class="sidebar-item mt-5">
            <a href="<?php echo htmlspecialchars($hrBase !== '' ? $hrBase . '/logout.php' : '../logout.php'); ?>" class="sidebar-link text-danger">
                <i class="bi bi-box-arrow-right"></i> Logout
            </a>
        </li>
    </ul>
</div>

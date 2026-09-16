<div class="admin-sidebar shadow">
    <a href="../index.php" class="sidebar-brand">
        <i class="bi bi-house-heart-fill"></i> <?php echo SITE_NAME; ?>
    </a>
    <ul class="sidebar-nav">
        <li class="sidebar-item">
            <a href="dashboard.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'dashboard.php' ? 'active' : ''; ?>">
                <i class="bi bi-speedometer2"></i> Dashboard
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo rtrim(SITE_URL, '/'); ?>/admin/banners.php"
               class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'banners.php' ? 'active' : ''; ?>">
                <i class="bi bi-images"></i> Banners
            </a>
        </li>
        <li class="sidebar-item">
            <a href="users.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'users.php' ? 'active' : ''; ?>">
                <i class="bi bi-people-fill"></i> Users
            </a>
        </li>
        <li class="sidebar-item">
            <a href="properties.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'properties.php' ? 'active' : ''; ?>">
                <i class="bi bi-houses-fill"></i> Properties
            </a>
        </li>
        <li class="sidebar-item">
            <a href="verify_dealers.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'verify_dealers.php' ? 'active' : ''; ?>">
                <i class="bi bi-shield-check"></i> Verify Dealers
            </a>
        </li>
        <li class="sidebar-item">
            <a href="<?php echo rtrim(SITE_URL, '/'); ?>/admin/transactions.php"
               class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'transactions.php' ? 'active' : ''; ?>">
                <i class="bi bi-wallet2"></i> Transactions
            </a>
        </li>
        <li class="sidebar-item">
            <a href="rent_savings.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'rent_savings.php' ? 'active' : ''; ?>">
                <i class="bi bi-piggy-bank-fill"></i> Rent Savings
            </a>
        </li>
        <li class="sidebar-item">
            <a href="notifications.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'notifications.php' ? 'active' : ''; ?>">
                <i class="bi bi-bell-fill"></i> Notifications
            </a>
        </li>
        <li class="sidebar-item">
            <a href="leases.php" class="sidebar-link <?php echo in_array(basename($_SERVER['PHP_SELF']), ['leases.php', 'run_digital_leases.php'], true) ? 'active' : ''; ?>">
                <i class="bi bi-file-earmark-text-fill"></i> Digital Leases
            </a>
        </li>
        <li class="sidebar-item">
            <a href="support_chat.php" class="sidebar-link <?php echo in_array(basename($_SERVER['PHP_SELF']), ['support_chat.php'], true) ? 'active' : ''; ?>">
                <i class="bi bi-chat-dots-fill"></i> Rent Disputes
            </a>
        </li>
        <li class="sidebar-item">
            <a href="reports.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'reports.php' ? 'active' : ''; ?>">
                <i class="bi bi-graph-up-arrow"></i> Reports
            </a>
        </li>
        <li class="sidebar-item">
            <a href="logs.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'logs.php' ? 'active' : ''; ?>">
                <i class="bi bi-journal-text"></i> Activity Logs
            </a>
        </li>
        <li class="sidebar-item">
            <a href="settings.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'settings.php' ? 'active' : ''; ?>">
                <i class="bi bi-gear-fill"></i> Settings
            </a>
        </li>
        <li class="sidebar-item">
            <a href="run_safe_indexes.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'run_safe_indexes.php' ? 'active' : ''; ?>">
                <i class="bi bi-database-gear"></i> DB Indexes
            </a>
        </li>
        <li class="sidebar-item">
            <a href="run_digital_leases.php" class="sidebar-link <?php echo basename($_SERVER['PHP_SELF']) == 'run_digital_leases.php' ? 'active' : ''; ?>">
                <i class="bi bi-database-add"></i> Lease DB Setup
            </a>
        </li>
        <li class="sidebar-item mt-4">
            <a href="../logout.php" class="sidebar-link text-danger">
                <i class="bi bi-box-arrow-right"></i> Logout
            </a>
        </li>
    </ul>
</div>

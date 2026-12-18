<?php
/**
 * Shared Flutter JWT secret — used by:
 * - php_backend/api/auth.php (login)
 * - api/rent_savings.php (Save Rent)
 *
 * After changing this value: upload this file, then all users must log out and log in again.
 * Keep /config/.htaccess denying HTTP access.
 */
if (! defined('JWT_SECRET')) {
    define('JWT_SECRET', '1ce5f1e3bba584652d74b7ab1e057bfd53dfaedd308152801fb41b02590d5dd3ae24d42f0fdfc1d0826b7561480f1817');
}

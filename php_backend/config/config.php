<?php
// Database configuration
define('DB_HOST', 'localhost');
define('DB_USER', 'root');
define('DB_PASS', '');
define('DB_NAME', 'atphieleqa_house');

// SMTP Configuration for Spaceship Mail
define('SMTP_HOST', 'mail.privateemail.com'); // Or the specific Spaceship mail server
define('SMTP_PORT', 465); // 465 for SSL, 587 for TLS
define('SMTP_USER', 'support@houseforrent.site'); // Replace with actual email
define('SMTP_PASS', 'your_email_password_here'); // Replace with actual password

// Site Configuration
define('SITE_NAME', 'HouseRent Africa');
define('SITE_URL', 'https://houseforrent.site');
define('CURRENCY', 'K');
define('REFERRAL_SUBSCRIPTION_COMMISSION_PERCENT', 10);

// Africa's Talking SMS — LIVE (keep in sync with house/config/config.php)
define('AT_APP_NAME', 'HouseRent Africa');
define('AT_USERNAME', 'Houseforrent');
define('AT_API_KEY', 'atsk_496894f39cd189efcd01a7f31e34d2ef7334b1bd1bb651676488237917ab8ebc2086293b');
define('AT_SENDER_ID', '');
define('AT_SMS_ENV', 'live');


// Flutter login + Save Rent JWT (32+ characters). Prefer server env JWT_SECRET.
if (!defined('JWT_SECRET')) {
    $__jwtFile = dirname(__DIR__, 2) . '/config/jwt.php';
    if (!is_file($__jwtFile)) {
        $__jwtFile = dirname(__DIR__) . '/../config/jwt.php';
    }
    if (is_file($__jwtFile)) {
        require_once $__jwtFile;
    }
}
if (!defined('JWT_SECRET')) {
    $__jwt = getenv('JWT_SECRET');
    if ($__jwt === false || trim((string) $__jwt) === '') {
        $__jwt = $_SERVER['JWT_SECRET'] ?? $_ENV['JWT_SECRET'] ?? '';
    }
    $__jwt = trim((string) $__jwt);
    if ($__jwt !== '') {
        define('JWT_SECRET', $__jwt);
    }
    // No hardcoded fallback — upload config/jwt.php on the live server.
}

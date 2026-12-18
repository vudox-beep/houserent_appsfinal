<?php
// Shared CORS for Flutter app + website. Blocks other browser sites.
require_once __DIR__ . '/includes/hr_cors.php';
header('Content-Type: application/json; charset=UTF-8');
hr_apply_cors();

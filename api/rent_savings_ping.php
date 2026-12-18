<?php
header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Origin: *');
echo json_encode([
    'status' => 'success',
    'message' => 'api folder PHP OK',
    'php' => PHP_VERSION,
    'time' => date('c'),
]);

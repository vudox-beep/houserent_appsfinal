<?php
/**
 * Background Queue Worker (HouseRent Africa)
 *
 * Run via cPanel Cron (every minute):
 *   * * * * * /usr/local/bin/php /home/atphieleqa/public_html/php_backend/api/worker/queue_worker.php >/dev/null 2>&1
 *
 * Or via authenticated HTTP trigger (requires X-Cron-Secret matching CRON_WORKER_SECRET or JWT_SECRET).
 */

$isCli = (PHP_SAPI === 'cli' || PHP_SAPI === 'phpdbg');

require_once __DIR__ . '/../db.php';
require_once __DIR__ . '/../includes/job_queue.php';

foreach ([
    __DIR__ . '/../../../config/config.php',
    __DIR__ . '/../../../house/config/config.php',
    __DIR__ . '/../../config/config.php',
] as $cfg) {
    if (is_file($cfg)) {
        require_once $cfg;
        break;
    }
}

if (!$isCli) {
    header('Content-Type: application/json; charset=UTF-8');
    header('Cache-Control: no-store');
    $expectedSecret = defined('CRON_WORKER_SECRET') && trim((string) CRON_WORKER_SECRET) !== ''
        ? trim((string) CRON_WORKER_SECRET)
        : (defined('JWT_SECRET') ? trim((string) JWT_SECRET) : '');
    $provided = trim((string) ($_SERVER['HTTP_X_CRON_SECRET'] ?? $_GET['secret'] ?? ''));
    if ($expectedSecret === '' || $provided === '' || !hash_equals($expectedSecret, $provided)) {
        http_response_code(403);
        echo json_encode(['status' => 'error', 'message' => 'Forbidden']);
        exit;
    }
}

$queueName = $isCli
    ? (string) ($argv[1] ?? 'default')
    : trim((string) ($_GET['queue'] ?? 'default'));
if ($queueName === '') {
    $queueName = 'default';
}
$maxJobs = $isCli ? 50 : 25;
$processed = 0;
$succeeded = 0;
$failed = 0;

function hr_worker_dispatch(PDO $conn, array $job): void
{
    $type = (string) ($job['job_type'] ?? '');
    $payload = is_array($job['payload'] ?? null) ? $job['payload'] : [];

    switch ($type) {
        case 'send_email':
            foreach ([
                __DIR__ . '/../includes/SimpleMailer.php',
                __DIR__ . '/../../../includes/SimpleMailer.php',
            ] as $mailerFile) {
                if (is_file($mailerFile)) {
                    require_once $mailerFile;
                    break;
                }
            }
            if (!class_exists('SimpleMailer')) {
                throw new RuntimeException('SimpleMailer not available.');
            }
            $to = trim((string) ($payload['to'] ?? ''));
            $subject = (string) ($payload['subject'] ?? 'HouseRent Africa');
            $body = (string) ($payload['body'] ?? '');
            if ($to === '' || $body === '') {
                throw new RuntimeException('Missing email recipient or body.');
            }
            $mailer = new SimpleMailer();
            if (!$mailer->send($to, $subject, $body)) {
                throw new RuntimeException('SimpleMailer failed to deliver email.');
            }
            return;

        case 'house_hunt_sync':
            $syncFile = __DIR__ . '/../house_hunt/firestore_chat_sync.php';
            if (is_file($syncFile)) {
                require_once $syncFile;
            }
            if (function_exists('hr_hunt_firestore_push_message')) {
                hr_hunt_firestore_push_message($payload);
            }
            return;

        case 'webhook_notify':
            $url = trim((string) ($payload['url'] ?? ''));
            if ($url === '' || strpos($url, 'https://') !== 0) {
                throw new RuntimeException('Invalid HTTPS webhook URL.');
            }
            $ch = curl_init($url);
            curl_setopt_array($ch, [
                CURLOPT_RETURNTRANSFER => true,
                CURLOPT_POST => true,
                CURLOPT_POSTFIELDS => json_encode($payload['body'] ?? []),
                CURLOPT_HTTPHEADER => [
                    'Content-Type: application/json',
                    'User-Agent: HouseRentAfrica-Worker/1.0',
                ],
                CURLOPT_SSL_VERIFYPEER => true,
                CURLOPT_SSL_VERIFYHOST => 2,
                CURLOPT_CONNECTTIMEOUT => 6,
                CURLOPT_TIMEOUT => 15,
            ]);
            $res = curl_exec($ch);
            $code = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);
            $err = curl_error($ch);
            curl_close($ch);
            if ($res === false || $code < 200 || $code >= 300) {
                throw new RuntimeException('Webhook HTTP ' . $code . ($err !== '' ? (' — ' . $err) : ''));
            }
            return;

        default:
            throw new RuntimeException('Unknown job type: ' . $type);
    }
}

for ($i = 0; $i < $maxJobs; $i++) {
    $job = HrJobQueue::reserveNext($conn, $queueName);
    if ($job === null) {
        break;
    }
    $processed++;
    try {
        hr_worker_dispatch($conn, $job);
        HrJobQueue::complete($conn, (int) $job['id']);
        $succeeded++;
    } catch (Throwable $e) {
        HrJobQueue::fail($conn, $job, $e->getMessage());
        $failed++;
    }
}

$out = [
    'status' => 'ok',
    'queue' => $queueName,
    'processed' => $processed,
    'succeeded' => $succeeded,
    'failed' => $failed,
    'stats' => HrJobQueue::stats($conn),
];
echo json_encode($out) . ($isCli ? "\n" : '');

<?php
/**
 * Persistent MySQL-Backed Background Job Queue (HouseRent Africa)
 *
 * Offloads slow tasks (SMTP emails, push notifications, Firestore syncs, webhooks)
 * so API responses stay fast even under heavy traffic. Works on cPanel MySQL and VPS.
 */

if (!class_exists('HrJobQueue')) {
    class HrJobQueue
    {
        private static bool $tableReady = false;

        public static function ensureTable(PDO $conn): void
        {
            if (self::$tableReady) {
                return;
            }
            $conn->exec("
                CREATE TABLE IF NOT EXISTS hr_job_queue (
                    id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
                    queue VARCHAR(64) NOT NULL DEFAULT 'default',
                    job_type VARCHAR(80) NOT NULL,
                    payload_json LONGTEXT NOT NULL,
                    status ENUM('pending','processing','completed','failed') NOT NULL DEFAULT 'pending',
                    attempts TINYINT UNSIGNED NOT NULL DEFAULT 0,
                    max_attempts TINYINT UNSIGNED NOT NULL DEFAULT 4,
                    available_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    reserved_at DATETIME NULL,
                    completed_at DATETIME NULL,
                    last_error TEXT NULL,
                    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
                    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
                    INDEX idx_hr_queue_poll (status, queue, available_at, id)
                ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
            ");
            self::$tableReady = true;
        }

        /**
         * Enqueue a background job. Returns the inserted job ID (or 0 on failure).
         */
        public static function push(
            PDO $conn,
            string $jobType,
            array $payload,
            string $queue = 'default',
            int $delaySeconds = 0,
            int $maxAttempts = 4
        ): int {
            try {
                self::ensureTable($conn);
                $availableAt = gmdate('Y-m-d H:i:s', time() + max(0, $delaySeconds));
                $stmt = $conn->prepare(
                    "INSERT INTO hr_job_queue (queue, job_type, payload_json, status, attempts, max_attempts, available_at)
                     VALUES (?, ?, ?, 'pending', 0, ?, ?)"
                );
                $stmt->execute([
                    trim($queue) !== '' ? trim($queue) : 'default',
                    trim($jobType),
                    json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
                    max(1, min(10, $maxAttempts)),
                    $availableAt,
                ]);
                return (int) $conn->lastInsertId();
            } catch (Throwable $e) {
                error_log('HrJobQueue push error (' . $jobType . '): ' . $e->getMessage());
                return 0;
            }
        }

        /**
         * Atomically reserve the next ready job on a queue.
         */
        public static function reserveNext(PDO $conn, string $queue = 'default'): ?array
        {
            self::ensureTable($conn);
            $now = gmdate('Y-m-d H:i:s');
            $staleCutoff = gmdate('Y-m-d H:i:s', time() - 300);

            // Requeue stuck jobs that crashed mid-processing (>5 min old)
            $conn->prepare(
                "UPDATE hr_job_queue
                    SET status = 'pending', reserved_at = NULL
                  WHERE status = 'processing'
                    AND reserved_at IS NOT NULL
                    AND reserved_at < ?
                    AND attempts < max_attempts"
            )->execute([$staleCutoff]);

            $conn->beginTransaction();
            try {
                $sql = "SELECT * FROM hr_job_queue
                         WHERE status = 'pending'
                           AND queue = ?
                           AND available_at <= ?
                         ORDER BY id ASC
                         LIMIT 1 FOR UPDATE";
                $stmt = $conn->prepare($sql);
                $stmt->execute([$queue, $now]);
                $job = $stmt->fetch(PDO::FETCH_ASSOC);
                if (!$job) {
                    $conn->commit();
                    return null;
                }

                $upd = $conn->prepare(
                    "UPDATE hr_job_queue
                        SET status = 'processing',
                            attempts = attempts + 1,
                            reserved_at = ?
                      WHERE id = ?"
                );
                $upd->execute([$now, (int) $job['id']]);
                $conn->commit();

                $job['attempts'] = (int) $job['attempts'] + 1;
                $job['payload'] = json_decode((string) ($job['payload_json'] ?? '{}'), true) ?: [];
                return $job;
            } catch (Throwable $e) {
                if ($conn->inTransaction()) {
                    $conn->rollBack();
                }
                error_log('HrJobQueue reserveNext error: ' . $e->getMessage());
                return null;
            }
        }

        public static function complete(PDO $conn, int $jobId): void
        {
            $conn->prepare(
                "UPDATE hr_job_queue
                    SET status = 'completed', completed_at = ?, last_error = NULL
                  WHERE id = ?"
            )->execute([gmdate('Y-m-d H:i:s'), $jobId]);
        }

        /**
         * Retry with exponential backoff (30s, 120s, 480s...) or mark permanently failed.
         */
        public static function fail(PDO $conn, array $job, string $errorMessage): void
        {
            $attempts = (int) ($job['attempts'] ?? 1);
            $maxAttempts = (int) ($job['max_attempts'] ?? 4);
            $err = mb_substr(trim($errorMessage), 0, 1000);

            if ($attempts >= $maxAttempts) {
                $conn->prepare(
                    "UPDATE hr_job_queue SET status = 'failed', last_error = ? WHERE id = ?"
                )->execute([$err, (int) $job['id']]);
                return;
            }

            $backoffSeconds = (int) (30 * pow(4, max(0, $attempts - 1)));
            $nextAvailable = gmdate('Y-m-d H:i:s', time() + min(3600, $backoffSeconds));
            $conn->prepare(
                "UPDATE hr_job_queue
                    SET status = 'pending',
                        available_at = ?,
                        reserved_at = NULL,
                        last_error = ?
                  WHERE id = ?"
            )->execute([$nextAvailable, $err, (int) $job['id']]);
        }

        public static function stats(PDO $conn): array
        {
            self::ensureTable($conn);
            $rows = $conn->query("SELECT status, COUNT(*) AS cnt FROM hr_job_queue GROUP BY status")
                ->fetchAll(PDO::FETCH_KEY_PAIR);
            return [
                'pending' => (int) ($rows['pending'] ?? 0),
                'processing' => (int) ($rows['processing'] ?? 0),
                'completed' => (int) ($rows['completed'] ?? 0),
                'failed' => (int) ($rows['failed'] ?? 0),
            ];
        }
    }
}

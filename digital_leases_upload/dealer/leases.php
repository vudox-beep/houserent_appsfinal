<?php
require_once __DIR__ . '/../config/config.php';
require_once __DIR__ . '/../includes/rental_lease_helpers.php';

if (session_status() === PHP_SESSION_NONE) {
    session_start();
}
if (!isset($_SESSION['user_id']) || ($_SESSION['user_role'] ?? '') !== 'dealer') {
    header('Location: ../login.php');
    exit;
}

$dealerId = (int) $_SESSION['user_id'];
$pdo = new PDO(
    'mysql:host=' . DB_HOST . ';dbname=' . DB_NAME . ';charset=utf8mb4',
    DB_USER,
    DB_PASS,
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
);

$success = '';
$error = '';
$viewLease = null;

try {
    $pdo->query('SELECT 1 FROM rental_leases LIMIT 1');
} catch (Throwable $e) {
    $error = 'Lease table missing. Ask admin to open /admin/run_digital_leases.php';
}

if ($_SERVER['REQUEST_METHOD'] === 'POST' && $error === '') {
    $action = $_POST['action'] ?? '';
    try {
        if ($action === 'create') {
            $rentalId = (int) ($_POST['rental_id'] ?? 0);
            $deposit = (float) ($_POST['deposit_amount'] ?? 0);
            $result = hr_lease_create_from_rental($pdo, $rentalId, $dealerId, $deposit, null, true);
            if (!$result['ok']) {
                $error = $result['message'] ?? 'Could not create lease';
            } else {
                $success = 'Lease created and sent to tenant.';
                if (!empty($result['lease'])) {
                    hr_lease_notify_party(
                        $pdo,
                        $result['lease'],
                        'Rental lease ready to sign',
                        'Your landlord sent a digital lease. Open HouseRent Africa to review and sign.',
                        'user'
                    );
                }
            }
        } elseif ($action === 'sign') {
            $leaseId = (int) ($_POST['lease_id'] ?? 0);
            $result = hr_lease_sign(
                $pdo,
                $leaseId,
                $dealerId,
                'dealer',
                (string) ($_POST['signed_name'] ?? ''),
                (string) ($_POST['signature_data'] ?? '')
            );
            if (!$result['ok']) {
                $error = $result['message'] ?? 'Could not sign';
            } else {
                $success = 'Your signature was saved.';
                $lease = $result['lease'];
                if ($lease && ($lease['status'] ?? '') === 'signed') {
                    hr_lease_notify_party($pdo, $lease, 'Lease fully signed', 'The rental lease is now fully signed.', 'user');
                } elseif ($lease) {
                    hr_lease_notify_party($pdo, $lease, 'Landlord signed your lease', 'Please sign your rental lease in HouseRent Africa.', 'user');
                }
            }
        } elseif ($action === 'cancel') {
            $leaseId = (int) ($_POST['lease_id'] ?? 0);
            $lease = hr_lease_get($pdo, $leaseId);
            if (!$lease || (int) $lease['dealer_id'] !== $dealerId) {
                $error = 'Lease not found.';
            } elseif (($lease['status'] ?? '') === 'signed') {
                $error = 'Signed leases cannot be cancelled.';
            } else {
                $pdo->prepare("UPDATE rental_leases SET status = 'cancelled' WHERE id = ?")->execute([$leaseId]);
                $success = 'Lease cancelled.';
            }
        }
    } catch (Throwable $e) {
        $error = $e->getMessage();
    }
}

$leaseIdGet = (int) ($_GET['id'] ?? 0);
if ($leaseIdGet > 0 && $error === '') {
    $viewLease = hr_lease_get($pdo, $leaseIdGet);
    if (!$viewLease || (int) $viewLease['dealer_id'] !== $dealerId) {
        $viewLease = null;
        $error = 'Lease not found.';
    }
}

$leases = [];
$rentals = [];
if ($error === '' || strpos($error, 'table missing') === false) {
    try {
        $stmt = $pdo->prepare(
            "SELECT id, rental_id, property_title, tenant_name, rent_amount, currency, status,
                    dealer_signed_at, tenant_signed_at, created_at
             FROM rental_leases WHERE dealer_id = ? ORDER BY updated_at DESC LIMIT 100"
        );
        $stmt->execute([$dealerId]);
        $leases = $stmt->fetchAll();

        $rStmt = $pdo->prepare(
            "SELECT r.id, r.rent_amount, r.currency, r.start_date, p.title, u.name AS tenant_name
             FROM rentals r
             JOIN properties p ON p.id = r.property_id
             JOIN users u ON u.id = r.tenant_id
             WHERE r.dealer_id = ? AND r.status = 'active'
             ORDER BY r.created_at DESC"
        );
        $rStmt->execute([$dealerId]);
        $rentals = $rStmt->fetchAll();
    } catch (Throwable $e) {
        // table may be missing
    }
}

$preselectRental = (int) ($_GET['rental_id'] ?? 0);

include __DIR__ . '/includes/header.php';
?>
<link rel="stylesheet" href="../assets/css/style.css">
<div class="dealer-layout d-flex">
<?php include __DIR__ . '/includes/sidebar.php'; ?>
<div class="flex-grow-1 p-4" style="margin-left:250px;">
    <div class="d-flex justify-content-between align-items-center mb-4">
        <h2 class="mb-0"><i class="bi bi-file-earmark-text text-warning"></i> Digital Leases</h2>
        <button class="btn btn-primary" data-bs-toggle="modal" data-bs-target="#createLeaseModal">
            <i class="bi bi-plus-lg"></i> Create lease
        </button>
    </div>

    <?php if ($success): ?><div class="alert alert-success"><?php echo htmlspecialchars($success); ?></div><?php endif; ?>
    <?php if ($error): ?><div class="alert alert-danger"><?php echo htmlspecialchars($error); ?></div><?php endif; ?>

    <?php if ($viewLease): ?>
        <div class="card shadow-sm border-0 mb-4">
            <div class="card-body">
                <div class="d-flex justify-content-between">
                    <h4 class="fw-bold"><?php echo htmlspecialchars($viewLease['property_title']); ?></h4>
                    <span class="badge bg-dark"><?php echo htmlspecialchars($viewLease['status']); ?></span>
                </div>
                <p class="text-muted mb-2">
                    Tenant: <?php echo htmlspecialchars($viewLease['tenant_name']); ?> ·
                    Rent: <?php echo htmlspecialchars($viewLease['currency'] . ' ' . number_format((float)$viewLease['rent_amount'], 2)); ?>
                </p>
                <pre class="bg-light p-3 rounded" style="white-space:pre-wrap;font-size:13px;"><?php echo htmlspecialchars($viewLease['terms_body']); ?></pre>

                <div class="row g-3 mt-2">
                    <div class="col-md-6">
                        <div class="border rounded p-3 h-100">
                            <h6>Landlord signature</h6>
                            <?php if (!empty($viewLease['dealer_signed_at'])): ?>
                                <div class="small text-muted mb-2"><?php echo htmlspecialchars($viewLease['dealer_signed_name']); ?> · <?php echo htmlspecialchars($viewLease['dealer_signed_at']); ?></div>
                                <?php if (!empty($viewLease['dealer_signature_data'])): ?>
                                    <img src="<?php echo htmlspecialchars($viewLease['dealer_signature_data']); ?>" alt="Dealer signature" style="max-width:100%;height:80px;object-fit:contain;background:#fff;">
                                <?php endif; ?>
                            <?php elseif (!in_array($viewLease['status'], ['cancelled','signed'], true) || empty($viewLease['dealer_signed_at'])): ?>
                                <?php if (empty($viewLease['dealer_signed_at']) && $viewLease['status'] !== 'cancelled'): ?>
                                <form method="post" id="dealerSignForm">
                                    <input type="hidden" name="action" value="sign">
                                    <input type="hidden" name="lease_id" value="<?php echo (int)$viewLease['id']; ?>">
                                    <input type="hidden" name="signature_data" id="signature_data">
                                    <div class="mb-2">
                                        <label class="form-label">Full name</label>
                                        <input type="text" name="signed_name" class="form-control" required value="<?php echo htmlspecialchars($_SESSION['user_name'] ?? ''); ?>">
                                    </div>
                                    <label class="form-label">Draw signature</label>
                                    <canvas id="sigPad" width="420" height="140" class="border rounded bg-white w-100"></canvas>
                                    <div class="mt-2 d-flex gap-2">
                                        <button type="button" class="btn btn-sm btn-outline-secondary" id="clearSig">Clear</button>
                                        <button type="submit" class="btn btn-sm btn-primary">Sign as landlord</button>
                                    </div>
                                </form>
                                <?php endif; ?>
                            <?php else: ?>
                                <span class="text-muted">Waiting…</span>
                            <?php endif; ?>
                        </div>
                    </div>
                    <div class="col-md-6">
                        <div class="border rounded p-3 h-100">
                            <h6>Tenant signature</h6>
                            <?php if (!empty($viewLease['tenant_signed_at'])): ?>
                                <div class="small text-muted mb-2"><?php echo htmlspecialchars($viewLease['tenant_signed_name']); ?> · <?php echo htmlspecialchars($viewLease['tenant_signed_at']); ?></div>
                                <?php if (!empty($viewLease['tenant_signature_data'])): ?>
                                    <img src="<?php echo htmlspecialchars($viewLease['tenant_signature_data']); ?>" alt="Tenant signature" style="max-width:100%;height:80px;object-fit:contain;background:#fff;">
                                <?php endif; ?>
                            <?php else: ?>
                                <span class="text-muted">Waiting for tenant</span>
                            <?php endif; ?>
                        </div>
                    </div>
                </div>
                <a href="leases.php" class="btn btn-outline-secondary mt-3">Back to list</a>
            </div>
        </div>
    <?php endif; ?>

    <div class="card shadow-sm border-0">
        <div class="card-body p-0">
            <div class="table-responsive">
                <table class="table table-hover mb-0 align-middle">
                    <thead class="bg-light">
                        <tr>
                            <th class="ps-3">Property</th>
                            <th>Tenant</th>
                            <th>Rent</th>
                            <th>Status</th>
                            <th>Signatures</th>
                            <th class="text-end pe-3">Action</th>
                        </tr>
                    </thead>
                    <tbody>
                    <?php if (empty($leases)): ?>
                        <tr><td colspan="6" class="text-center text-muted py-4">No leases yet. Create one for an active tenant.</td></tr>
                    <?php else: foreach ($leases as $l): ?>
                        <tr>
                            <td class="ps-3 fw-semibold"><?php echo htmlspecialchars($l['property_title']); ?></td>
                            <td><?php echo htmlspecialchars($l['tenant_name']); ?></td>
                            <td><?php echo htmlspecialchars($l['currency'] . ' ' . number_format((float)$l['rent_amount'], 2)); ?></td>
                            <td><span class="badge bg-secondary"><?php echo htmlspecialchars($l['status']); ?></span></td>
                            <td class="small">
                                L: <?php echo $l['dealer_signed_at'] ? '✓' : '—'; ?>
                                · T: <?php echo $l['tenant_signed_at'] ? '✓' : '—'; ?>
                            </td>
                            <td class="text-end pe-3">
                                <a class="btn btn-sm btn-outline-primary" href="leases.php?id=<?php echo (int)$l['id']; ?>">Open</a>
                                <?php if (!in_array($l['status'], ['signed','cancelled'], true)): ?>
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
    </div>
</div>
</div>

<div class="modal fade" id="createLeaseModal" tabindex="-1">
  <div class="modal-dialog">
    <form method="post" class="modal-content">
      <input type="hidden" name="action" value="create">
      <div class="modal-header">
        <h5 class="modal-title">Create digital lease</h5>
        <button type="button" class="btn-close" data-bs-dismiss="modal"></button>
      </div>
      <div class="modal-body">
        <div class="mb-3">
          <label class="form-label">Active rental</label>
          <select name="rental_id" class="form-select" required>
            <option value="">Select tenant / property</option>
            <?php foreach ($rentals as $r): ?>
              <option value="<?php echo (int)$r['id']; ?>" <?php echo $preselectRental === (int)$r['id'] ? 'selected' : ''; ?>>
                <?php echo htmlspecialchars($r['tenant_name'] . ' — ' . $r['title']); ?>
              </option>
            <?php endforeach; ?>
          </select>
        </div>
        <div class="mb-3">
          <label class="form-label">Deposit amount (optional)</label>
          <input type="number" step="0.01" min="0" name="deposit_amount" class="form-control" value="0">
        </div>
        <p class="small text-muted mb-0">A standard agreement is generated from the rental details and sent to the tenant to sign.</p>
      </div>
      <div class="modal-footer">
        <button type="button" class="btn btn-secondary" data-bs-dismiss="modal">Close</button>
        <button type="submit" class="btn btn-primary">Create &amp; send</button>
      </div>
    </form>
  </div>
</div>

<script src="https://cdn.jsdelivr.net/npm/bootstrap@5.3.0/dist/js/bootstrap.bundle.min.js"></script>
<script>
(function(){
  const canvas = document.getElementById('sigPad');
  if (!canvas) return;
  const ctx = canvas.getContext('2d');
  let drawing = false;
  function pos(e){
    const r = canvas.getBoundingClientRect();
    const src = e.touches ? e.touches[0] : e;
    return {x:(src.clientX-r.left)*(canvas.width/r.width), y:(src.clientY-r.top)*(canvas.height/r.height)};
  }
  function start(e){ drawing=true; const p=pos(e); ctx.beginPath(); ctx.moveTo(p.x,p.y); e.preventDefault(); }
  function move(e){ if(!drawing) return; const p=pos(e); ctx.lineWidth=2; ctx.lineCap='round'; ctx.strokeStyle='#111'; ctx.lineTo(p.x,p.y); ctx.stroke(); e.preventDefault(); }
  function end(){ drawing=false; }
  canvas.addEventListener('mousedown', start); canvas.addEventListener('mousemove', move); window.addEventListener('mouseup', end);
  canvas.addEventListener('touchstart', start,{passive:false}); canvas.addEventListener('touchmove', move,{passive:false}); canvas.addEventListener('touchend', end);
  document.getElementById('clearSig')?.addEventListener('click', ()=>ctx.clearRect(0,0,canvas.width,canvas.height));
  document.getElementById('dealerSignForm')?.addEventListener('submit', function(e){
    const blank = document.createElement('canvas'); blank.width=canvas.width; blank.height=canvas.height;
    if (canvas.toDataURL() === blank.toDataURL()) { e.preventDefault(); alert('Please draw your signature.'); return; }
    document.getElementById('signature_data').value = canvas.toDataURL('image/png');
  });
})();
<?php if ($preselectRental > 0 && !$viewLease): ?>
document.addEventListener('DOMContentLoaded', () => new bootstrap.Modal(document.getElementById('createLeaseModal')).show());
<?php endif; ?>
</script>
</body></html>

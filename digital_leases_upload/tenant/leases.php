<?php
require_once __DIR__ . '/../config/config.php';
require_once __DIR__ . '/../includes/rental_lease_helpers.php';

if (session_status() === PHP_SESSION_NONE) {
    session_start();
}
if (!isset($_SESSION['user_id']) || !in_array($_SESSION['user_role'] ?? '', ['user', 'tenant'], true)) {
    header('Location: ../login.php');
    exit;
}

$tenantId = (int) $_SESSION['user_id'];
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
    $error = 'Lease feature is not set up yet. Please try again later.';
}

if ($_SERVER['REQUEST_METHOD'] === 'POST' && $error === '') {
    try {
        if (($_POST['action'] ?? '') === 'sign') {
            $result = hr_lease_sign(
                $pdo,
                (int) ($_POST['lease_id'] ?? 0),
                $tenantId,
                'user',
                (string) ($_POST['signed_name'] ?? ''),
                (string) ($_POST['signature_data'] ?? '')
            );
            if (!$result['ok']) {
                $error = $result['message'] ?? 'Could not sign';
            } else {
                $success = 'Your signature was saved.';
                $lease = $result['lease'];
                if ($lease && ($lease['status'] ?? '') === 'signed') {
                    hr_lease_notify_party($pdo, $lease, 'Lease fully signed', 'The rental lease is now fully signed.', 'dealer');
                } elseif ($lease) {
                    hr_lease_notify_party($pdo, $lease, 'Tenant signed the lease', 'Please sign the lease as landlord.', 'dealer');
                }
            }
        }
    } catch (Throwable $e) {
        $error = $e->getMessage();
    }
}

$leaseIdGet = (int) ($_GET['id'] ?? 0);
if ($leaseIdGet > 0 && $error === '') {
    $viewLease = hr_lease_get($pdo, $leaseIdGet);
    if (!$viewLease || (int) $viewLease['tenant_id'] !== $tenantId) {
        $viewLease = null;
        $error = 'Lease not found.';
    }
}

$leases = [];
try {
    $stmt = $pdo->prepare(
        "SELECT id, property_title, dealer_name, rent_amount, currency, status,
                dealer_signed_at, tenant_signed_at, created_at
         FROM rental_leases WHERE tenant_id = ? ORDER BY updated_at DESC LIMIT 100"
    );
    $stmt->execute([$tenantId]);
    $leases = $stmt->fetchAll();
} catch (Throwable $e) {}

include __DIR__ . '/includes/header.php';
?>
<div class="dealer-layout d-flex">
<?php include __DIR__ . '/includes/sidebar.php'; ?>
<div class="flex-grow-1 p-4" style="margin-left:250px;">
    <h2 class="mb-4"><i class="bi bi-file-earmark-text text-warning"></i> My Leases</h2>
    <?php if ($success): ?><div class="alert alert-success"><?php echo htmlspecialchars($success); ?></div><?php endif; ?>
    <?php if ($error): ?><div class="alert alert-danger"><?php echo htmlspecialchars($error); ?></div><?php endif; ?>

    <?php if ($viewLease): ?>
        <div class="card shadow-sm border-0 mb-4">
            <div class="card-body">
                <div class="d-flex justify-content-between">
                    <h4 class="fw-bold"><?php echo htmlspecialchars($viewLease['property_title']); ?></h4>
                    <span class="badge bg-dark"><?php echo htmlspecialchars($viewLease['status']); ?></span>
                </div>
                <p class="text-muted">Landlord: <?php echo htmlspecialchars($viewLease['dealer_name']); ?></p>
                <pre class="bg-light p-3 rounded" style="white-space:pre-wrap;font-size:13px;"><?php echo htmlspecialchars($viewLease['terms_body']); ?></pre>

                <div class="row g-3 mt-2">
                    <div class="col-md-6">
                        <div class="border rounded p-3 h-100">
                            <h6>Landlord signature</h6>
                            <?php if (!empty($viewLease['dealer_signed_at'])): ?>
                                <div class="small text-muted mb-2"><?php echo htmlspecialchars($viewLease['dealer_signed_name']); ?></div>
                                <?php if (!empty($viewLease['dealer_signature_data'])): ?>
                                    <img src="<?php echo htmlspecialchars($viewLease['dealer_signature_data']); ?>" alt="Dealer signature" style="max-width:100%;height:80px;object-fit:contain;background:#fff;">
                                <?php endif; ?>
                            <?php else: ?>
                                <span class="text-muted">Waiting for landlord</span>
                            <?php endif; ?>
                        </div>
                    </div>
                    <div class="col-md-6">
                        <div class="border rounded p-3 h-100">
                            <h6>Your signature</h6>
                            <?php if (!empty($viewLease['tenant_signed_at'])): ?>
                                <div class="small text-muted mb-2"><?php echo htmlspecialchars($viewLease['tenant_signed_name']); ?> · <?php echo htmlspecialchars($viewLease['tenant_signed_at']); ?></div>
                                <?php if (!empty($viewLease['tenant_signature_data'])): ?>
                                    <img src="<?php echo htmlspecialchars($viewLease['tenant_signature_data']); ?>" alt="Tenant signature" style="max-width:100%;height:80px;object-fit:contain;background:#fff;">
                                <?php endif; ?>
                            <?php elseif ($viewLease['status'] !== 'cancelled'): ?>
                                <form method="post" id="tenantSignForm">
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
                                        <button type="submit" class="btn btn-sm btn-primary">Sign lease</button>
                                    </div>
                                </form>
                            <?php endif; ?>
                        </div>
                    </div>
                </div>
                <a href="leases.php" class="btn btn-outline-secondary mt-3">Back</a>
            </div>
        </div>
    <?php endif; ?>

    <div class="card shadow-sm border-0">
        <div class="table-responsive">
            <table class="table mb-0 align-middle">
                <thead class="bg-light">
                    <tr>
                        <th class="ps-3">Property</th>
                        <th>Landlord</th>
                        <th>Status</th>
                        <th class="text-end pe-3">Action</th>
                    </tr>
                </thead>
                <tbody>
                <?php if (empty($leases)): ?>
                    <tr><td colspan="4" class="text-center text-muted py-4">No leases yet.</td></tr>
                <?php else: foreach ($leases as $l): ?>
                    <tr>
                        <td class="ps-3 fw-semibold"><?php echo htmlspecialchars($l['property_title']); ?></td>
                        <td><?php echo htmlspecialchars($l['dealer_name']); ?></td>
                        <td><span class="badge bg-secondary"><?php echo htmlspecialchars($l['status']); ?></span></td>
                        <td class="text-end pe-3">
                            <a class="btn btn-sm btn-outline-primary" href="leases.php?id=<?php echo (int)$l['id']; ?>">
                                <?php echo empty($l['tenant_signed_at']) && $l['status'] !== 'cancelled' ? 'Review & sign' : 'View'; ?>
                            </a>
                        </td>
                    </tr>
                <?php endforeach; endif; ?>
                </tbody>
            </table>
        </div>
    </div>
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
  document.getElementById('tenantSignForm')?.addEventListener('submit', function(e){
    const blank = document.createElement('canvas'); blank.width=canvas.width; blank.height=canvas.height;
    if (canvas.toDataURL() === blank.toDataURL()) { e.preventDefault(); alert('Please draw your signature.'); return; }
    document.getElementById('signature_data').value = canvas.toDataURL('image/png');
  });
})();
</script>
</body></html>

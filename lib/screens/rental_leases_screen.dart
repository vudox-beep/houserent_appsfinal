import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/api_service.dart';
import '../../utils/app_error.dart';
import '../widgets/app_logo.dart';

/// Dealer or tenant: list + create + sign digital leases.
class RentalLeasesScreen extends StatefulWidget {
  const RentalLeasesScreen({
    super.key,
    this.isDealer = false,
    this.preselectRentalId,
  });

  final bool isDealer;
  final String? preselectRentalId;

  @override
  State<RentalLeasesScreen> createState() => _RentalLeasesScreenState();
}

class _RentalLeasesScreenState extends State<RentalLeasesScreen> {
  static const bool _tenantComingSoon = false;

  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _leases = [];
  Map<String, dynamic>? _selected;

  final List<_StrokePoint?> _points = [];
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  bool _signing = false;
  bool _isDrawingSignature = false;

  @override
  void initState() {
    super.initState();
    _prefillSignerIdentity();
    if (!widget.isDealer && _tenantComingSoon) {
      _loading = false;
      return;
    }
    _load();
    if (widget.isDealer &&
        widget.preselectRentalId != null &&
        widget.preselectRentalId!.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _promptCreate(rentalId: widget.preselectRentalId);
      });
    }
  }

  Future<void> _prefillSignerIdentity() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedName =
          (prefs.getString('user_name') ?? prefs.getString('name') ?? '').trim();
      final savedEmail =
          (prefs.getString('user_email') ?? prefs.getString('email') ?? '')
              .trim();
      if (!mounted) return;
      if (_nameCtrl.text.isEmpty && savedName.isNotEmpty) {
        _nameCtrl.text = savedName;
      }
      if (_emailCtrl.text.isEmpty && savedEmail.isNotEmpty) {
        _emailCtrl.text = savedEmail;
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ApiService.fetchRentalLeases();
      if (!mounted) return;
      setState(() {
        _leases = list;
        _loading = false;
        if (_selected != null) {
          final id = _selected!['id']?.toString();
          _selected = list.cast<Map<String, dynamic>?>().firstWhere(
                (e) => e?['id']?.toString() == id,
                orElse: () => _selected,
              );
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = AppError.userMessage(e, fallback: 'Could not load leases.');
      });
    }
  }

  Future<void> _openLease(Map<String, dynamic> lease) async {
    try {
      final full = await ApiService.fetchRentalLease(lease['id'].toString());
      if (!mounted) return;
      setState(() {
        _selected = full;
        _points.clear();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppError.userMessage(e))),
      );
    }
  }

  Future<void> _promptCreate({String? rentalId}) async {
    final hasPresetRental = rentalId != null && rentalId.trim().isNotEmpty;
    List<Map<String, dynamic>> addedTenants = [];

    if (!hasPresetRental) {
      try {
        final res = await ApiService.fetchDealerTenantsAndActivity();
        final rawList = res['tenants'];
        if (rawList is List) {
          addedTenants = rawList
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .where((t) => ((t['rental_id'] ?? t['id'] ?? '').toString().trim()).isNotEmpty)
              .toList();
        }
      } catch (_) {
        addedTenants = [];
      }
      if (!mounted) return;
    }

    String? selectedRentalId = hasPresetRental
        ? rentalId.trim()
        : (addedTenants.isNotEmpty
            ? (addedTenants.first['rental_id'] ?? addedTenants.first['id'])
                .toString()
            : null);
    final tenantEmailCtrl = TextEditingController();
    final depositCtrl = TextEditingController(text: '0');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          title: const Text(
            'Create Digital Lease',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!hasPresetRental && addedTenants.isNotEmpty) ...[
                    DropdownButtonFormField<String>(
                      value: selectedRentalId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Select Added Tenant',
                        prefixIcon: Icon(Icons.person_outline_rounded),
                      ),
                      items: addedTenants.map((t) {
                        final rId = (t['rental_id'] ?? t['id']).toString();
                        final tName = (t['tenant_name'] ?? 'Tenant').toString();
                        final tEmail =
                            (t['tenant_email'] ?? '').toString().trim();
                        final propTitle =
                            (t['property_title'] ?? 'Property').toString();
                        final label = tEmail.isNotEmpty
                            ? '$tName · $propTitle ($tEmail)'
                            : '$tName · $propTitle';
                        return DropdownMenuItem<String>(
                          value: rId,
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (val) =>
                          setDialogState(() => selectedRentalId = val),
                    ),
                    const SizedBox(height: 12),
                  ] else if (!hasPresetRental) ...[
                    TextField(
                      controller: tenantEmailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Tenant Email',
                        hintText: 'tenant@example.com',
                        prefixIcon: Icon(Icons.email_outlined),
                        helperText: 'Add a tenant first or enter their email',
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: depositCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Security Deposit (optional)',
                      prefixText: 'K ',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create & Send'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final enteredEmail = tenantEmailCtrl.text.trim();
    if ((selectedRentalId == null || selectedRentalId!.isEmpty) &&
        (enteredEmail.isEmpty || !enteredEmail.contains('@'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select an added tenant or enter a valid email.'),
        ),
      );
      return;
    }
    try {
      final res = await ApiService.createRentalLease(
        rentalId: selectedRentalId ?? '',
        tenantEmail: (selectedRentalId == null || selectedRentalId!.isEmpty)
            ? enteredEmail
            : '',
        depositAmount: double.tryParse(depositCtrl.text.trim()) ?? 0,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res['message']?.toString() ?? 'Lease created')),
      );
      await _load();
      final data = res['data'];
      if (data is Map<String, dynamic>) {
        setState(() => _selected = data);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppError.userMessage(e))),
      );
    }
  }

  Future<void> _sign() async {
    final lease = _selected;
    if (lease == null) return;
    final name = _nameCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter your full name')),
      );
      return;
    }
    if (email.isEmpty || !email.contains('@') || !email.contains('.')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid email address')),
      );
      return;
    }
    if (_points.whereType<_StrokePoint>().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Draw your signature')),
      );
      return;
    }

    setState(() => _signing = true);
    try {
      final strokes = _points
          .map((p) => p == null ? '|' : '${p.x.toStringAsFixed(1)},${p.y.toStringAsFixed(1)}')
          .join(';');
      final signatureData = 'stroke:v1:$strokes';
      final signedIdentity = '$name ($email)';

      final updated = await ApiService.signRentalLease(
        leaseId: lease['id'].toString(),
        signedName: signedIdentity,
        signatureData: signatureData,
      );
      if (!mounted) return;
      setState(() {
        _selected = updated;
        _points.clear();
        _signing = false;
        final uid = updated['id']?.toString();
        final idx = _leases.indexWhere((e) => e['id']?.toString() == uid);
        if (idx >= 0) {
          _leases[idx] = {..._leases[idx], ...updated};
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Signature saved')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _signing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppError.userMessage(e))),
      );
    }
  }

  bool get _canSign {
    final lease = _selected;
    if (lease == null) return false;
    final status = (lease['status'] ?? '').toString();
    if (status == 'cancelled' || status == 'signed') return false;
    if (widget.isDealer) {
      return (lease['dealer_signed_at'] ?? '').toString().isEmpty;
    }
    return (lease['tenant_signed_at'] ?? '').toString().isEmpty;
  }

  @override
  Widget build(BuildContext context) {
    const brown = Color(0xFF5A3D31);
    const gold = Color(0xFFFFC107);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (!widget.isDealer && _tenantComingSoon) {
      final surface = isDark ? const Color(0xFF1E1B18) : Colors.white;
      final bg = isDark ? const Color(0xFF141210) : const Color(0xFFF6F4F1);
      final muted = isDark ? Colors.white70 : Colors.black54;
      final borderColor = isDark
          ? Colors.white.withValues(alpha: 0.08)
          : Colors.black.withValues(alpha: 0.06);

      return Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          title: const Text(
            'My Leases',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
          backgroundColor: isDark ? const Color(0xFF1C1917) : brown,
          foregroundColor: Colors.white,
          elevation: 0,
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Container(
                padding: const EdgeInsets.all(26),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: borderColor),
                  boxShadow: isDark
                      ? null
                      : [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 18,
                            offset: const Offset(0, 6),
                          ),
                        ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            brown.withValues(alpha: 0.16),
                            gold.withValues(alpha: 0.24),
                          ],
                        ),
                        border: Border.all(
                          color: gold.withValues(alpha: 0.55),
                          width: 1.5,
                        ),
                      ),
                      child: Icon(
                        Icons.description_rounded,
                        size: 34,
                        color: isDark ? gold : brown,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: gold.withValues(alpha: 0.20),
                        borderRadius: BorderRadius.circular(99),
                        border: Border.all(color: gold.withValues(alpha: 0.65)),
                      ),
                      child: Text(
                        'COMING SOON',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.9,
                          color: isDark ? gold : brown,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Digital Rental Leases',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.3,
                        color: isDark ? Colors.white : const Color(0xFF1F1A17),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'We are putting the final touches on digital lease agreements so you can review, sign, and download your rental contract right inside the app.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.5,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.04)
                            : const Color(0xFFF7F5F2),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        children: [
                          _comingSoonBullet(
                            Icons.draw_rounded,
                            'Sign lease agreements securely on your phone',
                            isDark,
                          ),
                          const SizedBox(height: 9),
                          _comingSoonBullet(
                            Icons.verified_outlined,
                            'Clear rent terms, deposit & renewal dates',
                            isDark,
                          ),
                          const SizedBox(height: 9),
                          _comingSoonBullet(
                            Icons.picture_as_pdf_outlined,
                            'Keep verified copies safely in your account',
                            isDark,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () => Navigator.of(context).pop(),
                        style: FilledButton.styleFrom(
                          backgroundColor: isDark ? gold : brown,
                          foregroundColor:
                              isDark ? Colors.black87 : Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text(
                          'Back to Dashboard',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isDealer ? 'Digital leases' : 'My leases'),
        actions: [
          if (widget.isDealer)
            IconButton(
              tooltip: 'Create lease',
              onPressed: () => _promptCreate(),
              icon: const Icon(Icons.add),
            ),
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        FilledButton(onPressed: _load, child: const Text('Retry')),
                      ],
                    ),
                  ),
                )
              : _selected != null
                  ? _buildDetail(brown)
                  : _buildList(),
    );
  }

  Widget _comingSoonBullet(IconData icon, String text, bool isDark) {
    return Row(
      children: [
        Icon(
          icon,
          size: 18,
          color: isDark ? const Color(0xFFFFC107) : const Color(0xFF5A3D31),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildList() {
    if (_leases.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            widget.isDealer
                ? 'No leases yet. Create one after adding a tenant.'
                : 'No leases yet. Your landlord will send one here.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _leases.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final l = _leases[i];
          final title = (l['property_title'] ?? 'Property').toString();
          final status = (l['status'] ?? '').toString();
          final other = widget.isDealer
              ? (l['tenant_name'] ?? '').toString()
              : (l['dealer_name'] ?? '').toString();
          return ListTile(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: Colors.grey.shade300),
            ),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('$other\n$status'),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openLease(l),
          );
        },
      ),
    );
  }

  List<_StrokePoint?> _decodeStrokeSignature(String raw) {
    final cleaned = raw.replaceFirst('stroke:v1:', '').trim();
    if (cleaned.isEmpty) return const [];
    final out = <_StrokePoint?>[];
    for (final token in cleaned.split(';')) {
      final t = token.trim();
      if (t == '|') {
        out.add(null);
      } else if (t.contains(',')) {
        final parts = t.split(',');
        final x = double.tryParse(parts[0]);
        final y = double.tryParse(parts[1]);
        if (x != null && y != null) {
          out.add(_StrokePoint(x, y));
        }
      }
    }
    return out;
  }

  Widget _renderStoredSignature(String? rawData) {
    final raw = (rawData ?? '').trim();
    if (raw.isEmpty) return const SizedBox.shrink();
    if (raw.startsWith('stroke:v1:')) {
      final pts = _decodeStrokeSignature(raw);
      if (pts.isEmpty) return const SizedBox.shrink();
      return Container(
        height: 76,
        width: double.infinity,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: ClipRect(
          child: CustomPaint(
            painter: _SignaturePainter(pts),
            size: const Size(double.infinity, 64),
          ),
        ),
      );
    }
    if (raw.startsWith('data:image/png;base64,')) {
      try {
        final bytes = base64Decode(raw.substring('data:image/png;base64,'.length));
        return Container(
          height: 76,
          width: double.infinity,
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Image.memory(bytes, fit: BoxFit.contain),
        );
      } catch (_) {}
    }
    return const SizedBox.shrink();
  }

  Widget _buildDetail(Color brown) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const gold = Color(0xFFFFC107);
    final lease = _selected!;
    final terms = (lease['terms_body'] ?? '').toString();
    final verificationCode = (lease['verification_code'] ?? '').toString().trim();
    final statusRaw = (lease['status'] ?? 'draft').toString().toLowerCase();
    final isSigned = statusRaw == 'signed';
    final statusLabel = isSigned
        ? 'FULLY SIGNED'
        : statusRaw == 'pending_tenant'
            ? 'AWAITING TENANT'
            : statusRaw == 'pending_dealer'
                ? 'AWAITING LANDLORD'
                : statusRaw.toUpperCase();
    final statusColor = isSigned
        ? Colors.green.shade700
        : statusRaw == 'cancelled'
            ? Colors.red.shade600
            : Colors.orange.shade700;

    final dealerName = (lease['dealer_name'] ?? 'Landlord').toString();
    final dealerEmail = (lease['dealer_email'] ?? '').toString().trim();
    final tenantName = (lease['tenant_name'] ?? 'Tenant').toString();
    final tenantEmail = (lease['tenant_email'] ?? '').toString().trim();

    return ListView(
      physics: _isDrawingSignature
          ? const NeverScrollableScrollPhysics()
          : const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _selected = null),
            icon: const Icon(Icons.arrow_back_rounded, size: 18),
            label: const Text('All Agreements'),
          ),
        ),
        const SizedBox(height: 4),

        // Official Paper Legal Document Card
        Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF181B22) : Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : const Color(0xFFD8DFE9),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.30 : 0.06),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Document Masthead
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF202530)
                      : const Color(0xFFF8FAFC),
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(17),
                  ),
                  border: Border(
                    bottom: BorderSide(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const AppLogo(size: 32),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'RESIDENTIAL LEASE AGREEMENT',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                  color: isDark ? gold : brown,
                                ),
                              ),
                              Text(
                                'Agreement #${lease['id'] ?? ''} · HouseRent Africa',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isDark
                                      ? Colors.white60
                                      : const Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: statusColor.withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      (lease['property_title'] ?? 'Rental Property').toString(),
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 14,
                      runSpacing: 6,
                      children: [
                        Text(
                          'Rent: ${lease['currency'] ?? 'ZMW'} ${lease['rent_amount'] ?? '0'}/mo',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? gold : brown,
                          ),
                        ),
                        if ((lease['start_date'] ?? '').toString().isNotEmpty)
                          Text(
                            'Start: ${lease['start_date']}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: isDark
                                  ? Colors.white70
                                  : const Color(0xFF475569),
                            ),
                          ),
                      ],
                    ),
                    if (verificationCode.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            isSigned
                                ? Icons.verified_user_rounded
                                : Icons.shield_outlined,
                            size: 15,
                            color: isSigned
                                ? Colors.green.shade600
                                : (isDark ? gold : brown),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              isSigned
                                  ? 'Tamper-Proof Signed Record · Seal #$verificationCode'
                                  : 'Protected Document · Seal #$verificationCode',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white70
                                    : const Color(0xFF334155),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              // Parties Section (Landlord + Tenant Name & Email)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'AGREEMENT PARTIES',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'LANDLORD',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: isDark ? gold : brown,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  dealerName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                if (dealerEmail.isNotEmpty)
                                  Text(
                                    dealerEmail,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark
                                          ? Colors.white60
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.all(11),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.04)
                                  : const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'TENANT',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: isDark ? gold : brown,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  tenantName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                if (tenantEmail.isNotEmpty)
                                  Text(
                                    tenantEmail,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: isDark
                                          ? Colors.white60
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Official Terms Body
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TERMS & CONDITIONS',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF14171E)
                            : const Color(0xFFFCFDFE),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : const Color(0xFFE2E8F0),
                        ),
                      ),
                      child: Text(
                        terms,
                        style: TextStyle(
                          height: 1.55,
                          fontSize: 13,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.9)
                              : const Color(0xFF1E293B),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Signatures Block (Both Parties + Drawn Signatures)
                    Text(
                      'DIGITAL SIGNATURES',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: isDark ? Colors.white54 : const Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _sigCard(
                      label: 'Landlord Signature',
                      name: lease['dealer_signed_name']?.toString(),
                      at: lease['dealer_signed_at']?.toString(),
                      signatureData: lease['dealer_signature_data']?.toString(),
                      isDark: isDark,
                    ),
                    const SizedBox(height: 10),
                    _sigCard(
                      label: 'Tenant Signature',
                      name: lease['tenant_signed_name']?.toString(),
                      at: lease['tenant_signed_at']?.toString(),
                      signatureData: lease['tenant_signature_data']?.toString(),
                      isDark: isDark,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        if (_canSign) ...[
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF181B22) : Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : const Color(0xFFE2E8F0),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.isDealer
                      ? 'Sign Agreement as Landlord'
                      : 'Sign Agreement as Tenant',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Enter your full name, email address, and draw your signature below. It will appear on the signed agreement for both parties.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark ? Colors.white60 : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Full Name',
                    prefixIcon: Icon(Icons.person_outline_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email Address',
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Draw Your Signature',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, box) {
                    final padWidth = box.maxWidth;
                    const padHeight = 160.0;
                    void addClamped(Offset pos) {
                      final x = pos.dx.clamp(2.0, padWidth - 2.0);
                      final y = pos.dy.clamp(2.0, padHeight - 2.0);
                      _points.add(_StrokePoint(x, y));
                    }

                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) {
                        setState(() {
                          _isDrawingSignature = true;
                          addClamped(e.localPosition);
                        });
                      },
                      onPointerMove: (e) {
                        setState(() {
                          addClamped(e.localPosition);
                        });
                      },
                      onPointerUp: (_) {
                        setState(() {
                          _points.add(null);
                          _isDrawingSignature = false;
                        });
                      },
                      onPointerCancel: (_) {
                        setState(() {
                          _points.add(null);
                          _isDrawingSignature = false;
                        });
                      },
                      child: Container(
                        width: double.infinity,
                        height: padHeight,
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: _isDrawingSignature
                                ? (isDark ? gold : brown)
                                : (isDark
                                    ? Colors.white24
                                    : const Color(0xFFCBD5E1)),
                            width: _isDrawingSignature ? 1.8 : 1.4,
                          ),
                          borderRadius: BorderRadius.circular(14),
                          color: Colors.white,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(13),
                          child: Stack(
                            children: [
                              if (_points.whereType<_StrokePoint>().isEmpty)
                                const Center(
                                  child: Text(
                                    'Sign here with your finger',
                                    style: TextStyle(
                                      color: Color(0xFF94A3B8),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              Positioned(
                                left: 18,
                                right: 18,
                                bottom: 28,
                                child: Container(
                                  height: 1,
                                  color: const Color(0xFFE2E8F0),
                                ),
                              ),
                              CustomPaint(
                                painter: _SignaturePainter(_points),
                                size: Size(padWidth, padHeight),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () => setState(() => _points.clear()),
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Clear'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _signing ? null : _sign,
                        style: FilledButton.styleFrom(
                          backgroundColor: isDark ? gold : brown,
                          foregroundColor:
                              isDark ? Colors.black87 : Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: _signing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.draw_rounded, size: 18),
                        label: Text(
                          widget.isDealer
                              ? 'Sign & Send'
                              : 'Sign Agreement',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _sigCard({
    required String label,
    required String? name,
    required String? at,
    required String? signatureData,
    required bool isDark,
  }) {
    final signed = (at ?? '').isNotEmpty;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.04)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: signed
              ? Colors.green.withValues(alpha: 0.35)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : const Color(0xFFE2E8F0)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                signed ? Icons.check_circle_rounded : Icons.schedule_rounded,
                size: 18,
                color: signed ? Colors.green.shade600 : Colors.orange.shade700,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 13.5,
                  ),
                ),
              ),
              Text(
                signed ? 'Signed' : 'Pending',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: signed ? Colors.green.shade600 : Colors.orange.shade700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            signed
                ? '${name ?? ''}\nSigned on $at'
                : 'Waiting for signature',
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              color: isDark ? Colors.white70 : const Color(0xFF475569),
            ),
          ),
          if (signed) _renderStoredSignature(signatureData),
        ],
      ),
    );
  }
}

class _StrokePoint {
  _StrokePoint(this.x, this.y);
  final double x;
  final double y;
}

class _SignaturePainter extends CustomPainter {
  _SignaturePainter(this.points);
  final List<_StrokePoint?> points;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black87
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      if (a == null || b == null) continue;
      canvas.drawLine(Offset(a.x, a.y), Offset(b.x, b.y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignaturePainter oldDelegate) => true;
}

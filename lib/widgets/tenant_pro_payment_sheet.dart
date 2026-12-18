import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../screens/dealer/dealer_payment_webview_screen.dart';
import '../services/api_service.dart';

/// Native in-app Mobile Money checkout for Tenant Pro subscription.
/// Calls `/api/tenant_contact_payment.php` directly (`initiate` + `verify`)
/// with zero WebView for MTN, Airtel, and Zamtel.
class TenantProPaymentSheet extends StatefulWidget {
  const TenantProPaymentSheet({
    super.key,
    required this.userId,
    this.initialPhone = '',
    this.initialEmail = '',
    this.initialName = '',
  });

  final String userId;
  final String initialPhone;
  final String initialEmail;
  final String initialName;

  /// Opens the native payment sheet and returns `true` when Tenant Pro is active.
  static Future<bool> show({
    required BuildContext context,
    required String userId,
    String initialPhone = '',
    String initialEmail = '',
    String initialName = '',
  }) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      isDismissible: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => TenantProPaymentSheet(
        userId: userId,
        initialPhone: initialPhone,
        initialEmail: initialEmail,
        initialName: initialName,
      ),
    );
    return result == true;
  }

  @override
  State<TenantProPaymentSheet> createState() => _TenantProPaymentSheetState();
}

class _TenantProPaymentSheetState extends State<TenantProPaymentSheet> {
  static const _endpoint =
      'https://houseforrent.site/api/tenant_contact_payment.php';
  static const _brown = Color(0xFF5A3D31);
  static const _gold = Color(0xFFFFC107);

  late final TextEditingController _phoneController;
  String _operator = 'mtn';
  String _priceText = '20.00';
  bool _submitting = false;
  bool _waitingApproval = false;
  bool _checkingNow = false;
  bool _succeeded = false;
  String? _reference;
  String? _error;
  Timer? _pollTimer;
  int _pollCount = 0;

  @override
  void initState() {
    super.initState();
    _phoneController = TextEditingController(
      text: _normalizeLocalPhone(widget.initialPhone),
    );
    _guessOperator(_phoneController.text);
    _loadPrice();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _phoneController.dispose();
    super.dispose();
  }

  String _normalizeLocalPhone(String raw) {
    var digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('260') && digits.length >= 12) {
      digits = '0${digits.substring(3)}';
    } else if (digits.length == 9 &&
        (digits.startsWith('9') ||
            digits.startsWith('7') ||
            digits.startsWith('5'))) {
      digits = '0$digits';
    }
    if (digits.length > 10) {
      digits = digits.substring(0, 10);
    }
    return digits;
  }

  void _guessOperator(String phone) {
    if (phone.startsWith('096') || phone.startsWith('076')) {
      _operator = 'mtn';
    } else if (phone.startsWith('097') || phone.startsWith('077')) {
      _operator = 'airtel';
    } else if (phone.startsWith('095') || phone.startsWith('075')) {
      _operator = 'zamtel';
    }
  }

  Future<void> _loadPrice() async {
    try {
      final p = await ApiService.fetchTenantProPrice(userId: widget.userId);
      if (mounted && p.isNotEmpty) {
        setState(() => _priceText = p);
      }
    } catch (_) {}
  }

  bool get _phoneValid {
    final p = _phoneController.text.trim();
    return p.length == 10 &&
        (p.startsWith('09') || p.startsWith('07') || p.startsWith('05'));
  }

  Future<void> _initiatePayment() async {
    if (!_phoneValid || _submitting) return;
    final phone = _phoneController.text.trim();
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {
              'action': 'initiate',
              'user_id': widget.userId,
              'phone': phone,
              'operator': _operator,
              'country': 'zm',
            },
          )
          .timeout(const Duration(seconds: 30));

      Map<String, dynamic> decoded = {};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map) decoded = Map<String, dynamic>.from(raw);
      } catch (_) {}

      if (!mounted) return;

      if (decoded['has_paid'] == true || decoded['already_paid'] == true) {
        setState(() {
          _submitting = false;
          _succeeded = true;
        });
        return;
      }

      if (decoded['status'] == 'success') {
        final ref = (decoded['reference'] ?? '').toString().trim();
        if (ref.isEmpty) {
          setState(() {
            _submitting = false;
            _error = 'Payment started without a reference. Please try again.';
          });
          return;
        }
        setState(() {
          _submitting = false;
          _waitingApproval = true;
          _reference = ref;
          _pollCount = 0;
          _error = null;
        });
        _startPolling();
        return;
      }

      setState(() {
        _submitting = false;
        _waitingApproval = false;
        _error = (decoded['message'] ?? 'Could not start payment. Try again.')
            .toString();
      });
      _showPaymentFailedDialog(
        title: 'Payment Failed',
        message: (decoded['message'] ?? 'Could not start payment. Try again.')
            .toString(),
      );
    } catch (_) {
      if (!mounted) return;
      const msg = 'Connection issue. Please check your internet and try again.';
      setState(() {
        _submitting = false;
        _waitingApproval = false;
        _error = msg;
      });
      _showPaymentFailedDialog(title: 'Payment Failed', message: msg);
    }
  }

  void _showPaymentFailedDialog({
    required String title,
    required String message,
  }) {
    if (!mounted) return;
    HapticFeedback.heavyImpact();
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          contentPadding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: isDark ? 0.2 : 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.cancel_rounded,
                  color: Colors.red,
                  size: 56,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: isDark ? Colors.white70 : const Color(0xFF475569),
                ),
              ),
            ],
          ),
          actionsAlignment: MainAxisAlignment.center,
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
          actions: [
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.red.shade600,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'OK, Try Again',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollCount = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _pollCount++;
      if (_pollCount >= 22) {
        _pollTimer?.cancel();
        if (mounted && _waitingApproval && !_succeeded) {
          const msg =
              'Payment timed out or was cancelled on your phone. Please try again.';
          setState(() {
            _waitingApproval = false;
            _checkingNow = false;
            _error = msg;
          });
          _showPaymentFailedDialog(title: 'Payment Failed', message: msg);
        }
        return;
      }
      _verifyPayment(silent: true);
    });
  }

  Future<void> _verifyPayment({bool silent = false}) async {
    final ref = _reference;
    if (ref == null || ref.isEmpty || _checkingNow || _succeeded) return;
    if (!silent && mounted) {
      setState(() {
        _checkingNow = true;
        _error = null;
      });
    } else {
      _checkingNow = true;
    }

    try {
      final response = await http
          .post(
            Uri.parse(_endpoint),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {
              'action': 'verify',
              'user_id': widget.userId,
              'reference': ref,
            },
          )
          .timeout(const Duration(seconds: 20));

      Map<String, dynamic> decoded = {};
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map) decoded = Map<String, dynamic>.from(raw);
      } catch (_) {}

      if (!mounted) return;
      _checkingNow = false;

      final status = (decoded['status'] ?? '').toString().toLowerCase().trim();
      final providerStatus =
          (decoded['provider_status'] ?? decoded['payment_status'] ?? '')
              .toString()
              .toLowerCase()
              .trim();
      if (status == 'success' ||
          status == 'completed' ||
          status == 'paid' ||
          decoded['has_paid'] == true) {
        _pollTimer?.cancel();
        setState(() {
          _succeeded = true;
          _error = null;
        });
        return;
      }

      const failStatuses = {
        'failed',
        'error',
        'cancelled',
        'canceled',
        'declined',
        'rejected',
        'expired',
        'timeout',
      };
      final isCancelled =
          decoded['cancelled'] == true ||
          status == 'cancelled' ||
          status == 'canceled' ||
          providerStatus == 'cancelled' ||
          providerStatus == 'canceled';
      final isFailed =
          decoded['failed'] == true ||
          failStatuses.contains(status) ||
          failStatuses.contains(providerStatus);

      if (isFailed) {
        _pollTimer?.cancel();
        final failMsg =
            (decoded['message'] ??
                    (isCancelled
                        ? 'Payment was cancelled on your phone.'
                        : 'Payment was not completed.'))
                .toString();
        setState(() {
          _waitingApproval = false;
          _error = failMsg;
        });
        _showPaymentFailedDialog(
          title: isCancelled ? 'Payment Cancelled' : 'Payment Failed',
          message: failMsg,
        );
        return;
      }

      if (!silent) {
        setState(() {
          _error = 'Still waiting for approval on your phone. Please approve the prompt.';
        });
      }
    } catch (_) {
      _checkingNow = false;
      if (!silent && mounted) {
        setState(() {
          _error = 'Could not check status yet. Please try again in a moment.';
        });
      }
    }
  }

  Future<void> _openCardCheckout() async {
    _pollTimer?.cancel();
    final url = Uri.https('houseforrent.site', '/api/tenant_contact_payment.php', {
      'action': 'pay_page',
      'user_id': widget.userId,
      'phone': _phoneController.text.trim(),
      'email': widget.initialEmail,
      'name': widget.initialName.isNotEmpty ? widget.initialName : 'Tenant',
    }).toString();

    final paid = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => DealerPaymentWebviewScreen(url: url)),
    );
    if (!mounted) return;
    if (paid == true) {
      Navigator.of(context).pop(true);
      return;
    }
    final active = await ApiService.hasTenantProAccess(userId: widget.userId);
    if (!mounted) return;
    if (active) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          Navigator.of(context).pop(_succeeded);
        }
      },
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            20 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: _succeeded
              ? _buildSuccessState(isDark, colors)
              : _waitingApproval
                  ? _buildWaitingState(isDark, colors)
                  : _buildFormState(isDark, colors),
        ),
      ),
    );
  }

  Widget _receiptRow(
    String label,
    String value,
    ColorScheme colors, {
    bool highlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colors.onSurfaceVariant,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: highlight ? 15 : 13,
                color: highlight ? Colors.green.shade700 : colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessState(bool isDark, ColorScheme colors) {
    final phone = _phoneController.text.trim();
    final ref = (_reference ?? '').trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.green.shade700.withValues(alpha: .1),
            shape: BoxShape.circle,
          ),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.green.shade700.withValues(alpha: .16),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.check_circle_rounded,
              color: Colors.green.shade700,
              size: 46,
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Payment Successful!',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Welcome to Tenant Pro! Your 1-month access is now unlocked.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 13.5,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 18),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: .04)
                : const Color(0xFFF8F6F3),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.green.shade700.withValues(alpha: .28),
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'PAYMENT RECEIPT',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.green.shade700.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'ACTIVE',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Colors.green.shade700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 8),
              _receiptRow('Plan', 'Tenant Pro (1 Month)', colors),
              _receiptRow(
                'Amount Paid',
                'ZMW $_priceText',
                colors,
                highlight: true,
              ),
              if (phone.isNotEmpty)
                _receiptRow(
                  'Paid Via',
                  '${_operator.toUpperCase()} $phone',
                  colors,
                ),
              if (ref.isNotEmpty) _receiptRow('Reference', ref, colors),
            ],
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(Icons.arrow_forward_rounded, size: 19),
            label: const Text(
              'Continue',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.green.shade700,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStepItem(
    String label, {
    required bool done,
    required bool active,
    required ColorScheme colors,
    required bool isDark,
  }) {
    final accent = done
        ? Colors.green.shade700
        : active
            ? (isDark ? _gold : _brown)
            : colors.outlineVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: done || active ? .16 : .1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              done
                  ? Icons.check_rounded
                  : active
                      ? Icons.radio_button_checked_rounded
                      : Icons.circle_outlined,
              size: 14,
              color: accent,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: done || active ? FontWeight.w700 : FontWeight.w500,
                color: done || active
                    ? colors.onSurface
                    : colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWaitingState(bool isDark, ColorScheme colors) {
    final phone = _phoneController.text.trim();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: (isDark ? _gold : _brown).withValues(alpha: .08),
            shape: BoxShape.circle,
          ),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: (isDark ? _gold : _brown).withValues(alpha: .14),
              shape: BoxShape.circle,
            ),
            child: SizedBox(
              width: 30,
              height: 30,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: isDark ? _gold : _brown,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const Text(
          'Approve on Your Phone',
          style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          'Enter your Mobile Money PIN to complete payment.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 13.5,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: .04)
                : const Color(0xFFF8F6F3),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: .45),
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${_operator.toUpperCase()} · $phone',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _gold.withValues(alpha: .24),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'ZMW $_priceText',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 12.5,
                        color: isDark ? _gold : _brown,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Divider(height: 1),
              const SizedBox(height: 6),
              _buildStepItem(
                'Payment prompt sent to your phone',
                done: true,
                active: false,
                colors: colors,
                isDark: isDark,
              ),
              _buildStepItem(
                'Waiting for PIN approval…',
                done: false,
                active: true,
                colors: colors,
                isDark: isDark,
              ),
              _buildStepItem(
                'Tenant Pro unlocks automatically',
                done: false,
                active: false,
                colors: colors,
                isDark: isDark,
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: .12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.orange.shade800,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _checkingNow ? null : () => _verifyPayment(silent: false),
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(
              _checkingNow ? 'Checking…' : 'I’ve Approved — Check Status',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: isDark ? _gold : _brown,
              foregroundColor: isDark ? Colors.black87 : Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: () {
            _pollTimer?.cancel();
            setState(() {
              _waitingApproval = false;
              _checkingNow = false;
              _error = 'Payment was cancelled.';
            });
            _showPaymentFailedDialog(
              title: 'Payment Cancelled',
              message:
                  'You cancelled the payment. You can change the number or try again anytime.',
            );
          },
          icon: const Icon(Icons.close_rounded, color: Colors.red, size: 18),
          label: const Text(
            'Cancel Payment',
            style: TextStyle(color: Colors.red, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _perkPill(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_rounded, size: 13, color: _gold),
          const SizedBox(width: 4),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormState(bool isDark, ColorScheme colors) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Branded Gradient Plan Banner
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF422A20), _brown, Color(0xFF7A5647)],
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3.5,
                    ),
                    decoration: BoxDecoration(
                      color: _gold.withValues(alpha: .22),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: _gold.withValues(alpha: .6)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.workspace_premium_rounded,
                          size: 13,
                          color: _gold,
                        ),
                        SizedBox(width: 4),
                        Text(
                          'TENANT PRO · 1 MONTH',
                          style: TextStyle(
                            color: _gold,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  InkWell(
                    onTap: () => Navigator.of(context).pop(false),
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .14),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    'ZMW $_priceText',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                    ),
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    '/ month',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  _perkPill('Direct contacts'),
                  _perkPill('House Hunt posts'),
                  _perkPill('Private chat'),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: .04)
                : const Color(0xFFF8F6F3),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: .45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PAY WITH MOBILE MONEY',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                onChanged: (val) => setState(() {
                  _guessOperator(val.trim());
                  _error = null;
                }),
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(10),
                ],
                decoration: InputDecoration(
                  labelText: 'Mobile money number',
                  hintText: '0971234567',
                  prefixIcon: const Icon(Icons.phone_android_rounded, size: 20),
                  filled: true,
                  fillColor: colors.surface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: colors.outlineVariant.withValues(alpha: .5),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: colors.outlineVariant.withValues(alpha: .5),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: isDark ? _gold : _brown,
                      width: 1.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final item in const [
                    ('mtn', 'MTN', Color(0xFFFFCC00)),
                    ('airtel', 'Airtel', Color(0xFFE40000)),
                    ('zamtel', 'Zamtel', Color(0xFF009B3A)),
                  ]) ...[
                    if (item.$1 != 'mtn') const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: () => setState(() => _operator = item.$1),
                        borderRadius: BorderRadius.circular(14),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(
                            vertical: 10,
                            horizontal: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _operator == item.$1
                                ? item.$3.withValues(
                                    alpha: isDark ? 0.18 : 0.10,
                                  )
                                : (isDark
                                    ? const Color(0xFF181B22)
                                    : Colors.white),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: _operator == item.$1
                                  ? item.$3
                                  : (isDark
                                      ? Colors.white.withValues(alpha: 0.12)
                                      : const Color(0xFFE2E8F0)),
                              width: _operator == item.$1 ? 1.8 : 1,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildOperatorLogo(item.$1),
                              const SizedBox(height: 6),
                              Text(
                                item.$2,
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.red.shade600.withValues(alpha: .1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 17,
                  color: Colors.red.shade600,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Colors.red.shade600,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: (!_phoneValid || _submitting) ? null : _initiatePayment,
            icon: _submitting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: isDark ? Colors.black87 : Colors.white,
                    ),
                  )
                : const Icon(Icons.lock_open_rounded, size: 18),
            label: Text(
              _submitting
                  ? 'Sending PIN prompt…'
                  : 'Pay ZMW $_priceText Now',
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: isDark ? _gold : _brown,
              foregroundColor: isDark ? Colors.black87 : Colors.white,
              disabledBackgroundColor:
                  (isDark ? _gold : _brown).withValues(alpha: .32),
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(15),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.verified_user_outlined,
              size: 13.5,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 5),
            Text(
              'Instant activation · Secure Mobile Money',
              style: TextStyle(
                fontSize: 11.5,
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOperatorLogo(String operatorKey) {
    switch (operatorKey) {
      case 'mtn':
        return Container(
          width: 46,
          height: 30,
          decoration: BoxDecoration(
            color: const Color(0xFFFFCC00),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.black, width: 1.4),
            ),
            child: const Text(
              'MTN',
              style: TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.w900,
                fontSize: 10.5,
                letterSpacing: 0.4,
                height: 1.0,
              ),
            ),
          ),
        );
      case 'airtel':
        return Container(
          width: 46,
          height: 30,
          decoration: BoxDecoration(
            color: const Color(0xFFE40000),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: const Text(
            'airtel',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              fontSize: 12,
              letterSpacing: -0.3,
              height: 1.0,
            ),
          ),
        );
      case 'zamtel':
      default:
        return Container(
          width: 46,
          height: 30,
          decoration: BoxDecoration(
            color: const Color(0xFF009B3A),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: const Text(
            'zamtel',
            style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 10.5,
              letterSpacing: -0.2,
              height: 1.0,
            ),
          ),
        );
    }
  }
}

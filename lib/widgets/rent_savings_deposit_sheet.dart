import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../screens/dealer/dealer_payment_webview_screen.dart';
import '../services/activity_log_service.dart';
import '../services/api_service.dart';
import '../utils/app_error.dart';

/// Native in-app Mobile Money deposit sheet for Rent Savings.
/// Sends a direct Lenco Mobile Money PIN prompt (MTN, Airtel, Zamtel) with zero WebView,
/// polls `verify_deposit`, and shows a celebratory receipt on completion.
class RentSavingsDepositSheet extends StatefulWidget {
  const RentSavingsDepositSheet({
    super.key,
    required this.unlockDateLabel,
    required this.unlockDaysLeft,
    this.autoPayoutSummary,
  });

  final String unlockDateLabel;
  final int unlockDaysLeft;
  final String? autoPayoutSummary;

  /// Returns the updated Rent Savings summary map (or `{'completed': true}`) when paid, or `null` if cancelled.
  static Future<Map<String, dynamic>?> show({
    required BuildContext context,
    required String unlockDateLabel,
    required int unlockDaysLeft,
    String? autoPayoutSummary,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: isDark ? const Color(0xFF181B22) : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => RentSavingsDepositSheet(
        unlockDateLabel: unlockDateLabel,
        unlockDaysLeft: unlockDaysLeft,
        autoPayoutSummary: autoPayoutSummary,
      ),
    );
  }

  @override
  State<RentSavingsDepositSheet> createState() =>
      _RentSavingsDepositSheetState();
}

class _RentSavingsDepositSheetState extends State<RentSavingsDepositSheet> {
  static const _brown = Color(0xFF5A3D31);
  static const _gold = Color(0xFFFFC107);

  final _amountController = TextEditingController();
  final _phoneController = TextEditingController();

  double? _selectedAmount;
  String _operator = 'mtn';
  bool _submitting = false;
  bool _waitingApproval = false;
  bool _checkingNow = false;
  bool _succeeded = false;
  String? _reference;
  double _paidAmount = 0;
  Map<String, dynamic>? _updatedSummary;
  String? _error;
  Timer? _pollTimer;
  int _pollCount = 0;

  @override
  void dispose() {
    _pollTimer?.cancel();
    _amountController.dispose();
    _phoneController.dispose();
    super.dispose();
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

  double get _typedAmount =>
      double.tryParse(_amountController.text.trim()) ?? 0;

  bool get _phoneValid {
    final p = _phoneController.text.trim();
    return p.length == 10 &&
        (p.startsWith('09') || p.startsWith('07') || p.startsWith('05'));
  }

  String _cleanError(Object e) => AppError.userMessage(
    e,
    fallback: AppError.networkErrorMessage,
  );

  Future<void> _initiateMobileMoney() async {
    final amount = _typedAmount;
    if (amount < 1 || !_phoneValid || _submitting) return;
    final phone = _phoneController.text.trim();

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ActivityLogService.depositStarted(amount: amount);
      final res = await ApiService.depositRentSavingsMobileMoney(
        amount: amount,
        phone: phone,
        operator: _operator,
      );
      if (!mounted) return;
      final ref = (res['reference'] ?? '').toString().trim();
      if (ref.isEmpty) {
        setState(() {
          _submitting = false;
          _error = 'Deposit started without a reference. Please try again.';
        });
        return;
      }

      setState(() {
        _submitting = false;
        _waitingApproval = true;
        _reference = ref;
        _paidAmount = amount;
        _pollCount = 0;
        _error = null;
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _waitingApproval = false;
        _error = _cleanError(e);
      });
      _showPaymentFailedDialog(
        title: 'Payment Failed',
        message: _cleanError(e),
      );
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
      if (_pollCount >= 24) {
        _pollTimer?.cancel();
        if (mounted && _waitingApproval && !_succeeded) {
          setState(() {
            _waitingApproval = false;
            _checkingNow = false;
            _error =
                'Payment timed out or was cancelled on your phone. Please try again.';
          });
          _showPaymentFailedDialog(
            title: 'Payment Failed',
            message:
                'The payment prompt timed out or was cancelled on your phone. Please try again.',
          );
        }
        return;
      }
      _verifyDeposit(silent: true);
    });
  }

  Future<void> _verifyDeposit({bool silent = false}) async {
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
      final res = await ApiService.verifyRentSavingsDeposit(reference: ref);
      if (!mounted) return;
      _checkingNow = false;

      final status = (res['status'] ?? '').toString().toLowerCase().trim();
      final providerStatus =
          (res['provider_status'] ?? res['deposit_status'] ?? '')
              .toString()
              .toLowerCase()
              .trim();
      if (res['completed'] == true ||
          status == 'completed' ||
          status == 'successful' ||
          status == 'paid') {
        _pollTimer?.cancel();
        HapticFeedback.mediumImpact();
        setState(() {
          _succeeded = true;
          _error = null;
          if (res['summary'] is Map) {
            _updatedSummary = Map<String, dynamic>.from(res['summary'] as Map);
          }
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
          status == 'cancelled' ||
          status == 'canceled' ||
          providerStatus == 'cancelled' ||
          providerStatus == 'canceled';
      final isFailed =
          res['failed'] == true ||
          failStatuses.contains(status) ||
          failStatuses.contains(providerStatus);

      if (isFailed) {
        _pollTimer?.cancel();
        final failMsg =
            (res['message'] ??
                    (isCancelled
                        ? 'Payment was cancelled on your phone.'
                        : 'Payment failed or was declined.'))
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
          _error =
              'Still waiting for approval on your phone. Please enter your Mobile Money PIN.';
        });
      }
    } catch (e) {
      _checkingNow = false;
      if (!silent && mounted) {
        setState(() => _error = _cleanError(e));
      }
    }
  }

  Future<void> _openCardCheckout() async {
    final amount = _typedAmount;
    if (amount < 1 || _submitting) {
      setState(() => _error = 'Enter an amount of at least K1 first.');
      return;
    }
    _pollTimer?.cancel();
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ActivityLogService.depositStarted(amount: amount);
      final result = await ApiService.depositRentSavings(
        amount: amount,
        lockDays: widget.unlockDaysLeft,
      );
      if (!mounted) return;
      setState(() => _submitting = false);
      final paymentUrl = result['payment_url']?.toString() ?? '';
      if (paymentUrl.isEmpty) {
        setState(() => _error = 'Card checkout link was not returned.');
        return;
      }
      await ActivityLogService.paymentOpened(screen: '/rent-savings');
      final completed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => DealerPaymentWebviewScreen(url: paymentUrl),
        ),
      );
      if (!mounted) return;
      if (completed == true) {
        Navigator.of(context).pop(<String, dynamic>{'completed': true});
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = _cleanError(e);
      });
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
          Navigator.of(context).pop(
            _succeeded
                ? (_updatedSummary ?? <String, dynamic>{'completed': true})
                : null,
          );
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
                fontSize: highlight ? 15.5 : 13,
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
          'Money Saved!',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Your deposit has been added to your Rent Savings balance.',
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
                    'DEPOSIT RECEIPT',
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
                      'COMPLETED',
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
              _receiptRow(
                'Amount Saved',
                'K${_paidAmount.toStringAsFixed(2)}',
                colors,
                highlight: true,
              ),
              if (phone.isNotEmpty)
                _receiptRow(
                  'Paid Via',
                  '${_operator.toUpperCase()} $phone',
                  colors,
                ),
              _receiptRow('Unlocks On', widget.unlockDateLabel, colors),
              if (ref.isNotEmpty) _receiptRow('Reference', ref, colors),
            ],
          ),
        ),
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(
              _updatedSummary ?? <String, dynamic>{'completed': true},
            ),
            icon: const Icon(Icons.check_rounded, size: 19),
            label: const Text(
              'Done',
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
          'Enter your Mobile Money PIN to save K${_paidAmount.toStringAsFixed(2)}.',
          textAlign: TextAlign.center,
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13.5),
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
                      'K${_paidAmount.toStringAsFixed(2)}',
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
                'Mobile Money prompt sent',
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
                'Balance updates automatically',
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
            onPressed: _checkingNow ? null : () => _verifyDeposit(silent: false),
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
              message: 'You cancelled the payment. You can change the number or try again anytime.',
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

  Widget _buildFormState(bool isDark, ColorScheme colors) {
    final amount = _typedAmount;
    final canPay = amount >= 1 && _phoneValid && !_submitting;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Neat Modern Header
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF422A20), _brown],
                ),
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: _brown.withValues(alpha: 0.25),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const Icon(
                Icons.savings_rounded,
                color: _gold,
                size: 23,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Add to Rent Savings',
                    style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(
                        Icons.lock_clock_rounded,
                        size: 13,
                        color: isDark ? _gold : _brown,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Unlocks on ${widget.unlockDateLabel}',
                        style: TextStyle(
                          color: isDark
                              ? Colors.white60
                              : const Color(0xFF64748B),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            InkWell(
              onTap: () => Navigator.of(context).pop(),
              borderRadius: BorderRadius.circular(20),
              child: Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : const Color(0xFFF1F5F9),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.close_rounded,
                  color: isDark ? Colors.white70 : Colors.black87,
                  size: 18,
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),
        Divider(
          height: 1,
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFE8ECF2),
        ),
        const SizedBox(height: 16),

        // Quick Amount Selection (4 neat equal-width pills)
        Text(
          'Select Amount',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: isDark ? Colors.white70 : const Color(0xFF475569),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [20.0, 50.0, 100.0, 500.0].map((value) {
            final selected = _selectedAmount == value;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: value == 500.0 ? 0 : 8),
                child: InkWell(
                  onTap: () {
                    setState(() {
                      _selectedAmount = value;
                      _amountController.text = value.toStringAsFixed(0);
                      _error = null;
                    });
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected
                          ? (isDark ? _gold : _brown)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected
                            ? (isDark ? _gold : _brown)
                            : (isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : const Color(0xFFE2E8F0)),
                      ),
                    ),
                    child: Text(
                      'K${value.toStringAsFixed(0)}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: selected
                            ? (isDark ? Colors.black87 : Colors.white)
                            : (isDark ? Colors.white : const Color(0xFF0F172A)),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _amountController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: isDark ? Colors.white : const Color(0xFF0F172A),
          ),
          onChanged: (_) => setState(() {
            _selectedAmount = null;
            _error = null;
          }),
          decoration: InputDecoration(
            labelText: 'Custom Amount (ZMW)',
            prefixText: 'K ',
            prefixStyle: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: isDark ? _gold : _brown,
            ),
            filled: true,
            fillColor: isDark ? const Color(0xFF1E222B) : Colors.white,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : const Color(0xFFCBD5E1),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: isDark ? _gold : _brown,
                width: 1.6,
              ),
            ),
          ),
        ),

        const SizedBox(height: 14),

        // Mobile Money Section (clean white card in light mode)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E222B) : Colors.white,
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
                'PAY WITH MOBILE MONEY',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.7,
                  color: isDark ? Colors.white60 : const Color(0xFF64748B),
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
                  labelText: 'Your mobile money number',
                  hintText: '0971234567',
                  prefixIcon: const Icon(Icons.phone_android_rounded, size: 20),
                  filled: true,
                  fillColor: isDark ? const Color(0xFF181B22) : Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.12)
                          : const Color(0xFFCBD5E1),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.12)
                          : const Color(0xFFCBD5E1),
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

        if (widget.autoPayoutSummary != null &&
            widget.autoPayoutSummary!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.bolt_rounded,
                size: 15,
                color: Colors.green.shade700,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.autoPayoutSummary!,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ],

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
            onPressed: canPay ? _initiateMobileMoney : null,
            icon: _submitting
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: isDark ? Colors.black87 : Colors.white,
                    ),
                  )
                : const Icon(Icons.lock_outline_rounded, size: 18),
            label: Text(
              _submitting
                  ? 'Sending PIN prompt…'
                  : amount >= 1
                      ? 'Save K${amount.toStringAsFixed(0)} Now'
                      : 'Enter Amount & Number',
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

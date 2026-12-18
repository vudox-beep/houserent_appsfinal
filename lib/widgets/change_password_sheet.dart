import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../utils/app_error.dart';
import 'two_factor_otp_sheet.dart';

/// Bank-grade Change Password sheet:
/// 1) Verifies current password + enforces strong new password
/// 2) Sends a 6-digit email OTP
/// 3) Opens [TwoFactorOtpSheet] to confirm before updating the password.
class ChangePasswordSheet extends StatefulWidget {
  const ChangePasswordSheet({super.key});

  /// Returns `true` if password was successfully updated.
  static Future<bool> show(BuildContext context) async {
    final payload = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ChangePasswordSheet(),
    );

    if (payload == null || !context.mounted) return false;

    // Wait briefly so the password sheet completes its close animation cleanly.
    await Future<void>.delayed(const Duration(milliseconds: 240));
    if (!context.mounted) return false;

    final currentPassword = payload['current'] ?? '';
    final newPassword = payload['next'] ?? '';
    final emailMasked = payload['email_masked'] ?? '';

    final confirmed = await TwoFactorOtpSheet.show<Map<String, dynamic>>(
      context: context,
      title: 'Confirm Password Change',
      subtitle: 'Enter the 6-digit security code we sent to your email',
      emailBadge: emailMasked.isNotEmpty ? emailMasked : null,
      confirmLabel: 'Verify & Update Password',
      accentColor: const Color(0xFF5A3D31),
      icon: Icons.lock_reset_rounded,
      onConfirm: (code) => ApiService.confirmPasswordChange(
        currentPassword: currentPassword,
        newPassword: newPassword,
        code: code,
      ),
      onResend: () async {
        final res = await ApiService.requestPasswordChangeOtp(
          currentPassword: currentPassword,
          newPassword: newPassword,
        );
        return res['message']?.toString() ??
            'A new 6-digit security code was sent to your email.';
      },
    );

    return confirmed != null && confirmed['status'] == 'success';
  }

  @override
  State<ChangePasswordSheet> createState() => _ChangePasswordSheetState();
}

class _ChangePasswordSheetState extends State<ChangePasswordSheet> {
  static const _brown = Color(0xFF5A3D31);
  static const _gold = Color(0xFFFFC107);

  final _currentCtrl = TextEditingController();
  final _newCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();

  bool _hideCurrent = true;
  bool _hideNew = true;
  bool _hideConfirm = true;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _newCtrl.addListener(_refreshRules);
  }

  void _refreshRules() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _newCtrl.removeListener(_refreshRules);
    _currentCtrl.dispose();
    _newCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  bool get _hasLength => _newCtrl.text.length >= 8;
  bool get _hasLetter => RegExp(r'[A-Za-z]').hasMatch(_newCtrl.text);
  bool get _hasDigit => RegExp(r'\d').hasMatch(_newCtrl.text);

  Future<void> _sendOtp() async {
    if (_submitting) return;
    final current = _currentCtrl.text;
    final next = _newCtrl.text;
    final confirm = _confirmCtrl.text;

    if (current.isEmpty) {
      setState(() => _error = 'Please enter your current password.');
      return;
    }
    if (!_hasLength || !_hasLetter || !_hasDigit) {
      setState(
        () => _error =
            'New password must be at least 8 characters with a letter and a number.',
      );
      return;
    }
    if (next == current) {
      setState(
        () => _error = 'New password must be different from your current password.',
      );
      return;
    }
    if (next != confirm) {
      setState(() => _error = 'New passwords do not match.');
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final res = await ApiService.requestPasswordChangeOtp(
        currentPassword: current,
        newPassword: next,
      );
      if (!mounted) return;
      Navigator.of(context).pop(<String, String>{
        'current': current,
        'next': next,
        'email_masked': (res['email_masked'] ?? '').toString(),
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = AppError.userMessage(
          e,
          fallback: AppError.networkErrorMessage,
        );
      });
    }
  }

  Widget _ruleChip(String label, bool met, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: met
            ? Colors.green.withValues(alpha: 0.14)
            : (isDark
                ? Colors.white.withValues(alpha: 0.06)
                : Colors.black.withValues(alpha: 0.05)),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            met ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
            size: 13,
            color: met
                ? Colors.green
                : (isDark ? Colors.white54 : Colors.black45),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: met
                  ? Colors.green.shade700
                  : (isDark ? Colors.white70 : Colors.black54),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration({
    required String label,
    required bool isDark,
    required bool obscured,
    required VoidCallback onToggle,
  }) {
    return InputDecoration(
      labelText: label,
      filled: true,
      fillColor: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : const Color(0xFFF7F5F2),
      prefixIcon: const Icon(Icons.lock_outline_rounded, size: 20),
      suffixIcon: IconButton(
        onPressed: onToggle,
        icon: Icon(
          obscured ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          size: 20,
        ),
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(color: _gold, width: 1.8),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final surface = isDark ? const Color(0xFF1D1A18) : Colors.white;

    return Container(
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(22, 12, 22, bottomInset + 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: _submitting
                          ? null
                          : () {
                              FocusManager.instance.primaryFocus?.unfocus();
                              Navigator.of(context).pop();
                            },
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: isDark ? Colors.white60 : Colors.black45,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: _brown.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.lock_reset_rounded,
                      color: isDark ? _gold : _brown,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Change Password',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'We will email a 6-digit OTP to confirm this change',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: isDark ? Colors.white70 : Colors.black54,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _currentCtrl,
                obscureText: _hideCurrent,
                enabled: !_submitting,
                decoration: _fieldDecoration(
                  label: 'Current Password',
                  isDark: isDark,
                  obscured: _hideCurrent,
                  onToggle: () => setState(() => _hideCurrent = !_hideCurrent),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _newCtrl,
                obscureText: _hideNew,
                enabled: !_submitting,
                decoration: _fieldDecoration(
                  label: 'New Password',
                  isDark: isDark,
                  obscured: _hideNew,
                  onToggle: () => setState(() => _hideNew = !_hideNew),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _ruleChip('8+ chars', _hasLength, isDark),
                  _ruleChip('1 letter', _hasLetter, isDark),
                  _ruleChip('1 number', _hasDigit, isDark),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _confirmCtrl,
                obscureText: _hideConfirm,
                enabled: !_submitting,
                onSubmitted: (_) => _sendOtp(),
                decoration: _fieldDecoration(
                  label: 'Confirm New Password',
                  isDark: isDark,
                  obscured: _hideConfirm,
                  onToggle: () => setState(() => _hideConfirm = !_hideConfirm),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.redAccent.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.redAccent.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _submitting ? null : _sendOtp,
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.mark_email_read_outlined, size: 19),
                label: Text(
                  _submitting
                      ? 'Sending Security Code…'
                      : 'Send Verification Code',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: _brown,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

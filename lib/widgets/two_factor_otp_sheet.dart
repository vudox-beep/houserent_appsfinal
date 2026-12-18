import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/app_error.dart';

/// Modern bank-grade 6-digit OTP bottom sheet with 6 individual animated digit
/// boxes, full-code paste support, resend cooldown timer, and safe lifecycle
/// disposal so route transitions never trigger framework assertions.
class TwoFactorOtpSheet<T> extends StatefulWidget {
  const TwoFactorOtpSheet({
    super.key,
    required this.title,
    required this.subtitle,
    required this.confirmLabel,
    required this.accentColor,
    required this.icon,
    required this.onConfirm,
    this.emailBadge,
    this.onResend,
  });

  final String title;
  final String subtitle;
  final String confirmLabel;
  final Color accentColor;
  final IconData icon;
  final String? emailBadge;
  final Future<T> Function(String code) onConfirm;
  final Future<String?> Function()? onResend;

  static Future<T?> show<T>({
    required BuildContext context,
    required String title,
    required String subtitle,
    required String confirmLabel,
    required Color accentColor,
    required IconData icon,
    required Future<T> Function(String code) onConfirm,
    String? emailBadge,
    Future<String?> Function()? onResend,
    bool isDismissible = true,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      isDismissible: isDismissible,
      enableDrag: isDismissible,
      backgroundColor: Colors.transparent,
      builder: (_) => TwoFactorOtpSheet<T>(
        title: title,
        subtitle: subtitle,
        confirmLabel: confirmLabel,
        accentColor: accentColor,
        icon: icon,
        emailBadge: emailBadge,
        onConfirm: onConfirm,
        onResend: onResend,
      ),
    );
  }

  @override
  State<TwoFactorOtpSheet<T>> createState() => _TwoFactorOtpSheetState<T>();
}

class _TwoFactorOtpSheetState<T> extends State<TwoFactorOtpSheet<T>> {
  static const _gold = Color(0xFFFFC107);

  final _codeController = TextEditingController();
  final _focusNode = FocusNode();

  String? _error;
  String? _info;
  bool _submitting = false;
  bool _resending = false;
  int _resendCooldown = 30;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    _codeController.addListener(_onCodeChanged);
    if (widget.onResend != null) {
      _startCooldown();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _resendCooldown = 30);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendCooldown <= 1) {
        timer.cancel();
        setState(() => _resendCooldown = 0);
      } else {
        setState(() => _resendCooldown--);
      }
    });
  }

  void _onCodeChanged() {
    if (!mounted) return;
    setState(() {
      if (_error != null && _codeController.text.isNotEmpty) {
        _error = null;
      }
    });
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _codeController.removeListener(_onCodeChanged);
    _codeController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final code = _codeController.text.trim();
    if (code.length != 6) {
      HapticFeedback.vibrate();
      setState(() {
        _error = 'Please enter all 6 digits of your security code.';
      });
      _focusNode.requestFocus();
      return;
    }

    FocusManager.instance.primaryFocus?.unfocus();
    HapticFeedback.lightImpact();
    setState(() {
      _submitting = true;
      _error = null;
      _info = null;
    });

    try {
      final result = await widget.onConfirm(code);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(result);
    } catch (e) {
      if (!mounted) return;
      HapticFeedback.vibrate();
      setState(() {
        _submitting = false;
        _error = AppError.userMessage(
          e,
          fallback: 'Invalid or expired security code.',
        );
      });
      _focusNode.requestFocus();
    }
  }

  Future<void> _resend() async {
    if (widget.onResend == null ||
        _submitting ||
        _resending ||
        _resendCooldown > 0) {
      return;
    }
    setState(() {
      _resending = true;
      _error = null;
      _info = null;
    });
    try {
      final msg = await widget.onResend!();
      if (!mounted) return;
      _codeController.clear();
      _startCooldown();
      setState(() {
        _resending = false;
        _info = msg ?? 'A fresh 6-digit security code was sent.';
      });
      _focusNode.requestFocus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _resending = false;
        _error = AppError.userMessage(
          e,
          fallback: 'Could not resend security code.',
        );
      });
    }
  }

  Widget _buildOtpBoxes(bool isDark) {
    final text = _codeController.text;
    final hasError = _error != null;

    return GestureDetector(
      onTap: () => _focusNode.requestFocus(),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Hidden TextField captures keyboard + full 6-digit clipboard paste cleanly.
          Opacity(
            opacity: 0.01,
            child: SizedBox(
              height: 58,
              child: TextField(
                controller: _codeController,
                focusNode: _focusNode,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                maxLength: 6,
                enabled: !_submitting,
                enableSuggestions: false,
                autocorrect: false,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onSubmitted: (_) => _submit(),
                decoration: const InputDecoration(
                  counterText: '',
                  border: InputBorder.none,
                ),
              ),
            ),
          ),
          // 6 modern animated digit tiles.
          IgnorePointer(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(6, (index) {
                final filled = index < text.length;
                final isCurrent =
                    index == text.length ||
                    (text.length == 6 && index == 5);
                final digit = filled ? text[index] : '';

                final borderColor = hasError
                    ? Colors.redAccent
                    : isCurrent
                        ? _gold
                        : filled
                            ? widget.accentColor.withValues(alpha: 0.55)
                            : (isDark
                                ? Colors.white.withValues(alpha: 0.14)
                                : Colors.black.withValues(alpha: 0.10));

                final fillColor = hasError
                    ? Colors.redAccent.withValues(alpha: 0.07)
                    : filled
                        ? widget.accentColor.withValues(
                            alpha: isDark ? 0.18 : 0.08,
                          )
                        : (isDark
                            ? Colors.white.withValues(alpha: 0.05)
                            : const Color(0xFFF7F5F2));

                return Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    height: 58,
                    margin: EdgeInsets.only(
                      left: index == 0 ? 0 : (index == 3 ? 10 : 5),
                      right: index == 5 ? 0 : 0,
                    ),
                    decoration: BoxDecoration(
                      color: fillColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: borderColor,
                        width: isCurrent || hasError ? 2 : 1.2,
                      ),
                      boxShadow: isCurrent && !hasError
                          ? [
                              BoxShadow(
                                color: _gold.withValues(alpha: 0.22),
                                blurRadius: 10,
                                offset: const Offset(0, 3),
                              ),
                            ]
                          : null,
                    ),
                    alignment: Alignment.center,
                    child: filled
                        ? Text(
                            digit,
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF1F1A17),
                            ),
                          )
                        : (isCurrent && _focusNode.hasFocus
                            ? Container(
                                width: 2,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: _gold,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              )
                            : Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white24
                                      : Colors.black12,
                                  shape: BoxShape.circle,
                                ),
                              )),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final surface = isDark ? const Color(0xFF1D1A18) : Colors.white;
    final codeReady = _codeController.text.trim().length == 6;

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
              // Drag handle + close button row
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
              // Glowing shield badge
              Center(
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        widget.accentColor.withValues(alpha: 0.20),
                        _gold.withValues(alpha: 0.16),
                      ],
                    ),
                    border: Border.all(
                      color: widget.accentColor.withValues(alpha: 0.28),
                    ),
                  ),
                  child: Icon(
                    widget.icon,
                    color: isDark ? _gold : widget.accentColor,
                    size: 30,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: isDark ? Colors.white : const Color(0xFF1F1A17),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: isDark ? Colors.white70 : Colors.black54,
                ),
              ),
              if (widget.emailBadge != null &&
                  widget.emailBadge!.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.07)
                          : const Color(0xFFF3EFEA),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.mark_email_read_outlined,
                          size: 14,
                          color: isDark ? _gold : widget.accentColor,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          widget.emailBadge!,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              _buildOtpBoxes(isDark),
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
                  child: Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        size: 16,
                        color: Colors.redAccent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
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
                  ),
                ),
              ],
              if (_info != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.green.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.check_circle_outline_rounded,
                        size: 16,
                        color: Colors.green,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _info!,
                          style: const TextStyle(
                            color: Colors.green,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: codeReady
                      ? widget.accentColor
                      : widget.accentColor.withValues(alpha: 0.65),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  elevation: codeReady ? 2 : 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: _submitting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        widget.confirmLabel,
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
              if (widget.onResend != null) ...[
                const SizedBox(height: 10),
                TextButton(
                  onPressed: (_submitting || _resending || _resendCooldown > 0)
                      ? null
                      : _resend,
                  child: Text(
                    _resending
                        ? 'Sending new code…'
                        : _resendCooldown > 0
                            ? 'Resend code in ${_resendCooldown}s'
                            : 'Resend Security Code',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 13,
                    color: isDark ? Colors.white38 : Colors.black38,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Never share your security code with anyone',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark ? Colors.white38 : Colors.black38,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

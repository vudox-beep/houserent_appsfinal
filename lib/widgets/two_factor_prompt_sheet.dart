import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import '../utils/app_error.dart';
import 'two_factor_otp_sheet.dart';

/// Smart, non-intrusive bank-style prompt encouraging users to enable
/// Two-Factor Authentication (2FA). Checks live server status, never shows
/// once 2FA is enabled, and snoozes for 3 days when dismissed with "Later".
class TwoFactorPromptSheet {
  TwoFactorPromptSheet._();

  static const _snoozeDays = 3;
  static String? _checkedUserId;
  static bool _showingNow = false;

  /// Reset session guard so every fresh login checks 2FA status immediately.
  static void reset() {
    _checkedUserId = null;
    _showingNow = false;
  }

  static Future<void> maybeShow(
    BuildContext context, {
    bool isDealer = false,
  }) async {
    if (_showingNow) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final rawUserId = (prefs.getString('user_id') ?? '').trim();
      final userId = rawUserId.isNotEmpty ? rawUserId : 'current';
      if (_checkedUserId == userId) return;

      final snoozeKey = 'two_factor_prompt_snooze_$userId';
      final snoozedUntilMs = prefs.getInt(snoozeKey) ?? 0;
      if (DateTime.now().millisecondsSinceEpoch < snoozedUntilMs) {
        _checkedUserId = userId;
        return;
      }

      _showingNow = true;

      // Give the dashboard a moment to finish its first paint.
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (!context.mounted) {
        _showingNow = false;
        return;
      }

      final status = await ApiService.getTwoFactorStatus();
      _checkedUserId = userId;
      if (status['enabled'] == true) {
        _showingNow = false;
        return;
      }
      if (!context.mounted) {
        _showingNow = false;
        return;
      }

      final emailMasked = (status['email_masked'] ?? '').toString();
      final wantEnable = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (sheetCtx) => _TwoFactorPromptBody(isDealer: isDealer),
      );

      if (!context.mounted) return;

      if (wantEnable != true) {
        final nextPrompt = DateTime.now()
            .add(const Duration(days: _snoozeDays))
            .millisecondsSinceEpoch;
        await prefs.setInt(snoozeKey, nextPrompt);
        return;
      }

      // User tapped "Enable 2FA Now" — wait briefly for prompt close animation.
      await Future<void>.delayed(const Duration(milliseconds: 240));
      if (!context.mounted) return;

      final req = await ApiService.requestTwoFactorChange(enable: true);
      if (!context.mounted) return;
      final masked = (req['email_masked'] ?? emailMasked).toString();

      final confirmed = await TwoFactorOtpSheet.show<Map<String, dynamic>>(
        context: context,
        title: 'Enable Two-Factor Auth',
        subtitle: 'Enter the 6-digit security code we sent to your email',
        emailBadge: masked.isNotEmpty ? masked : null,
        confirmLabel: 'Confirm & Enable 2FA',
        accentColor: const Color(0xFF5A3D31),
        icon: Icons.verified_user_rounded,
        onConfirm: (code) => ApiService.confirmTwoFactorChange(
          enable: true,
          code: code,
        ),
        onResend: () async {
          final r = await ApiService.requestTwoFactorChange(enable: true);
          return r['message']?.toString() ??
              'A new 6-digit security code was sent to your email.';
        },
      );

      if (confirmed != null && confirmed['enabled'] == true && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Two-Factor Authentication is now protecting your account!',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        // Only show an error if the user actively clicked Enable and the call failed.
        // Silent ignore on initial status check so offline launch is never disrupted.
        final msg = AppError.userMessage(e);
        if (msg.toLowerCase().contains('too many')) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg), backgroundColor: Colors.redAccent),
          );
        }
      }
    } finally {
      _showingNow = false;
    }
  }
}

class _TwoFactorPromptBody extends StatelessWidget {
  const _TwoFactorPromptBody({required this.isDealer});

  final bool isDealer;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const brown = Color(0xFF5A3D31);
    const gold = Color(0xFFFFC107);
    final surface = isDark ? const Color(0xFF1D1A18) : Colors.white;
    final muted = isDark ? Colors.white70 : Colors.black54;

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
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Center(
                child: Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.green.withValues(alpha: 0.22),
                        gold.withValues(alpha: 0.18),
                      ],
                    ),
                    border: Border.all(
                      color: Colors.green.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Icon(
                    Icons.verified_user_rounded,
                    size: 34,
                    color: isDark ? Colors.greenAccent : Colors.green.shade700,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Protect Your Account with 2FA',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.3,
                  color: isDark ? Colors.white : const Color(0xFF1F1A17),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                isDealer
                    ? 'Add bank-grade security to your listings, leads, and payout settings with a 6-digit email code on sign-in.'
                    : 'Add bank-grade security to your Rent Savings and account with a 6-digit email code whenever someone signs in.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, height: 1.45, color: muted),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : const Color(0xFFF7F5F2),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    _bullet(
                      Icons.lock_outline_rounded,
                      'Blocks unauthorized logins even if someone knows your password',
                      isDark,
                    ),
                    const SizedBox(height: 8),
                    _bullet(
                      Icons.devices_rounded,
                      'Protects both the mobile app and the HouseRent website',
                      isDark,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () {
                  HapticFeedback.lightImpact();
                  Navigator.of(context).pop(true);
                },
                icon: const Icon(Icons.shield_rounded, size: 19),
                label: const Text(
                  'Enable 2FA Now',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: isDark ? gold : brown,
                  foregroundColor: isDark ? Colors.black87 : Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(
                  'Maybe Later',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bullet(IconData icon, String text, bool isDark) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: 17,
          color: isDark ? const Color(0xFFFFC107) : const Color(0xFF5A3D31),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : Colors.black87,
            ),
          ),
        ),
      ],
    );
  }
}

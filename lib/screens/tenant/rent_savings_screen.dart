import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/api_service.dart';
import '../../utils/app_error.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/rent_savings_deposit_sheet.dart';

class RentSavingsScreen extends StatefulWidget {
  const RentSavingsScreen({super.key});

  @override
  State<RentSavingsScreen> createState() => _RentSavingsScreenState();
}

class _RentSavingsScreenState extends State<RentSavingsScreen> {
  static const _brown = Color(0xFF5A3D31);
  static const _gold = Color(0xFFFFC107);
  // Rent Savings API is enabled.
  static const bool _featureEnabled = true;
  // Withdrawals require the emailed 6-digit code.
  static const bool _requireWithdrawOtp = true;
  static const bool _depositsEnabled = true;

  Map<String, dynamic>? _data;
  bool _loading = true;
  bool _startingDeposit = false;
  bool _workingOpen = false;
  Map<String, dynamic>? _lastWithdraw;
  String? _error;
  String _tenantName = '';
  String _txStatusFilter = 'all';
  String _txDateFilter = 'all';
  DateTimeRange? _txCustomRange;

  List<dynamic> _filterTransactions(List<dynamic> items) {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);

    return items.where((raw) {
      if (raw is! Map) return false;
      final status = (raw['status'] ?? '').toString().toLowerCase().trim();

      // 1. Status filter
      if (_txStatusFilter == 'completed') {
        if (status != 'completed' && status != 'successful' && status != 'paid') {
          return false;
        }
      } else if (_txStatusFilter == 'pending') {
        if (status != 'pending' && status != 'processing') {
          return false;
        }
      } else if (_txStatusFilter == 'failed') {
        const failSet = {
          'failed',
          'cancelled',
          'canceled',
          'rejected',
          'declined',
          'error',
          'expired',
        };
        if (!failSet.contains(status)) {
          return false;
        }
      }

      // 2. Date filter
      if (_txDateFilter != 'all') {
        final dateStr =
            (raw['created_at'] ?? raw['date'] ?? raw['updated_at'] ?? '')
                .toString()
                .trim();
        final parsed = DateTime.tryParse(dateStr.replaceFirst(' ', 'T'));
        if (parsed == null) return false;
        final txDay = DateTime(parsed.year, parsed.month, parsed.day);

        if (_txDateFilter == 'today') {
          if (txDay != todayStart) return false;
        } else if (_txDateFilter == '7d') {
          final cutoff = todayStart.subtract(const Duration(days: 6));
          if (txDay.isBefore(cutoff)) return false;
        } else if (_txDateFilter == '30d') {
          final cutoff = todayStart.subtract(const Duration(days: 29));
          if (txDay.isBefore(cutoff)) return false;
        } else if (_txDateFilter == 'custom' && _txCustomRange != null) {
          final start = DateTime(
            _txCustomRange!.start.year,
            _txCustomRange!.start.month,
            _txCustomRange!.start.day,
          );
          final end = DateTime(
            _txCustomRange!.end.year,
            _txCustomRange!.end.month,
            _txCustomRange!.end.day,
          );
          if (txDay.isBefore(start) || txDay.isAfter(end)) return false;
        }
      }

      return true;
    }).toList();
  }

  Future<void> _pickTransactionDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: DateTime(now.year + 1),
      initialDateRange: _txCustomRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 7)),
            end: now,
          ),
    );
    if (picked != null && mounted) {
      setState(() {
        _txCustomRange = picked;
        _txDateFilter = 'custom';
      });
    }
  }

  String _shortDate(DateTime d) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[d.month - 1]} ${d.day}';
  }

  double _number(dynamic value) =>
      double.tryParse(value?.toString() ?? '') ?? 0;

  String _money(dynamic value) => 'K${_number(value).toStringAsFixed(2)}';

  String _message(Object error) => AppError.userMessage(
    error,
    fallback: AppError.networkErrorMessage,
  );

  @override
  void initState() {
    super.initState();
    _loadTenantName();
    if (_featureEnabled) {
      _load();
    } else {
      _loading = false;
      _error =
          'Rent Savings is temporarily unavailable. Please try again later.';
    }
  }

  Future<void> _loadTenantName() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved =
          (prefs.getString('user_name') ?? prefs.getString('name') ?? '')
              .trim();
      if (saved.isNotEmpty && mounted) {
        setState(() => _tenantName = saved);
      }
    } catch (_) {}
  }

  Future<void> _load({bool quiet = false}) async {
    if (!_featureEnabled) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error =
              'Rent Savings is temporarily unavailable. Please try again later.';
        });
      }
      return;
    }
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final data = await ApiService.fetchRentSavings();
      if (mounted) {
        setState(() {
          _data = data;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted && !quiet) setState(() => _error = _message(error));
    } finally {
      if (mounted && !quiet) setState(() => _loading = false);
    }
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade700 : Colors.green.shade700,
      ),
    );
  }

  void _disposeLater(TextEditingController controller) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      controller.dispose();
    });
  }

  void _closeWorkingDialog() {
    if (!mounted || !_workingOpen) return;
    _workingOpen = false;
    Navigator.of(context, rootNavigator: true).pop();
  }

  void _showWorking(String text) {
    if (_workingOpen) return;
    _workingOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          contentPadding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          content: Row(
            children: [
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      _workingOpen = false;
    });
  }

  InputDecoration _sheetFieldDecoration({
    required String label,
    String? hint,
    String? prefixText,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixText: prefixText,
      filled: true,
      fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    );
  }

  Future<Map<String, dynamic>?> _moneyDetails({required String title}) async {
    final amount = TextEditingController();
    final phone = TextEditingController();
    var operator = 'mtn';
    final fee = _number(_data?['withdrawal_fee'] ?? 28.5);
    final available = _number(_data?['available_balance']);
    var verifying = false;
    String? verifiedName;
    String? verifyError;

    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final colors = Theme.of(context).colorScheme;
          final typed = double.tryParse(amount.text.trim()) ?? 0;
          final totalOut = typed > 0 ? typed + fee : 0.0;
          final phoneClean = phone.text.trim();
          final phoneValid = phoneClean.length == 10 && phoneClean.startsWith('0');
          final canContinue =
              typed > 0 && phoneValid && verifiedName != null && !verifying;

          Future<void> verifyNumber() async {
            if (!phoneValid || verifying) return;
            setSheetState(() {
              verifying = true;
              verifiedName = null;
              verifyError = null;
            });
            try {
              final res = await ApiService.verifyRentSavingsMobileAccount(
                phone: phoneClean,
                operator: operator,
              );
              final accName = (res['account_name'] ?? '').toString().trim();
              if (!sheetContext.mounted) return;
              setSheetState(() {
                verifying = false;
                if (accName.isNotEmpty) {
                  verifiedName = accName;
                  verifyError = null;
                } else {
                  verifiedName = null;
                  verifyError =
                      'Could not confirm account name for this number.';
                }
              });
            } catch (e) {
              if (!sheetContext.mounted) return;
              setSheetState(() {
                verifying = false;
                verifiedName = null;
                verifyError = _message(e);
              });
            }
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                16 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Available ${_money(available)} · Fee ${_money(fee)}',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: amount,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => setSheetState(() {}),
                    decoration: _sheetFieldDecoration(
                      label: 'Amount to receive',
                      prefixText: 'K ',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: phone,
                    keyboardType: TextInputType.phone,
                    onChanged: (_) => setSheetState(() {
                      verifiedName = null;
                      verifyError = null;
                    }),
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(10),
                    ],
                    decoration: _sheetFieldDecoration(
                      label: 'Mobile number',
                      hint: '0971234567',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      for (final item in const [
                        ('mtn', 'MTN'),
                        ('airtel', 'Airtel'),
                        ('zamtel', 'Zamtel'),
                      ]) ...[
                        if (item.$1 != 'mtn') const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: Center(child: Text(item.$2)),
                            selected: operator == item.$1,
                            selectedColor: _gold.withValues(alpha: .35),
                            showCheckmark: false,
                            labelStyle: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                            side: BorderSide(
                              color: operator == item.$1
                                  ? _gold
                                  : colors.outlineVariant,
                            ),
                            onSelected: (_) => setSheetState(() {
                              operator = item.$1;
                              verifiedName = null;
                              verifyError = null;
                            }),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (verifiedName != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF17261A)
                            : const Color(0xFFEDF7EE),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.green.shade700.withValues(alpha: .35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.verified_rounded,
                            color: Colors.green.shade700,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  verifiedName!,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                    color: isDark
                                        ? Colors.white
                                        : Colors.green.shade900,
                                  ),
                                ),
                                Text(
                                  'Verified ${operator.toUpperCase()} account • $phoneClean',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed:
                            (!phoneValid || verifying) ? null : verifyNumber,
                        icon: verifying
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.verified_user_outlined, size: 18),
                        label: Text(
                          verifying
                              ? 'Verifying account…'
                              : 'Verify mobile account',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: isDark ? _gold : _brown,
                          side: BorderSide(
                            color: phoneValid
                                ? (isDark ? _gold : _brown)
                                : colors.outlineVariant,
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ),
                    if (verifyError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        verifyError!,
                        style: TextStyle(
                          color: Colors.red.shade600,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                  if (typed > 0) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: _brown.withValues(alpha: .07),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        'Receive ${_money(typed)} · Deduct ${_money(totalOut)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: !canContinue
                          ? null
                          : () {
                              Navigator.pop(sheetContext, {
                                'amount': typed,
                                'phone': phoneClean,
                                'operator': operator,
                                'account_name': verifiedName,
                              });
                            },
                      style: FilledButton.styleFrom(
                        backgroundColor: _brown,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: _brown.withValues(alpha: .3),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Text(
                        _requireWithdrawOtp ? 'Send code' : 'Withdraw',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    _disposeLater(amount);
    _disposeLater(phone);
    return result;
  }

  ({String dateLabel, int daysLeft, bool hasFixedDate}) _resolveSharedUnlock() {
    final account = Map<String, dynamic>.from(_data?['account'] as Map? ?? {});
    final candidates = <String?>[
      _data?['shared_unlock_date']?.toString(),
      _data?['next_unlock_date']?.toString(),
      account['target_date']?.toString(),
    ];
    final today = DateUtils.dateOnly(DateTime.now());
    for (final raw in candidates) {
      if (raw == null || raw.trim().isEmpty) continue;
      final clean = raw.trim().length >= 10
          ? raw.trim().substring(0, 10)
          : raw.trim();
      final parsed = DateTime.tryParse(clean);
      if (parsed != null) {
        final dateOnly = DateUtils.dateOnly(parsed);
        final diff = dateOnly.difference(today).inDays;
        if (diff >= 1) {
          return (dateLabel: clean, daysLeft: diff, hasFixedDate: true);
        }
      }
    }
    final fallback = today.add(const Duration(days: 30));
    final formatted =
        '${fallback.year.toString().padLeft(4, '0')}-${fallback.month.toString().padLeft(2, '0')}-${fallback.day.toString().padLeft(2, '0')}';
    return (dateLabel: formatted, daysLeft: 30, hasFixedDate: false);
  }

  Future<void> _editLandlordPayout() async {
    final account = Map<String, dynamic>.from(_data?['account'] as Map? ?? {});
    final initialPhone = (account['landlord_phone'] ?? '').toString().trim();
    final initialOperatorRaw =
        (account['landlord_operator'] ?? 'mtn').toString().toLowerCase();
    final initialOperator =
        const {'mtn', 'airtel', 'zamtel'}.contains(initialOperatorRaw)
            ? initialOperatorRaw
            : 'mtn';
    final nameController = TextEditingController(
      text: (account['landlord_name'] ?? '').toString(),
    );
    final phoneController = TextEditingController(text: initialPhone);
    var operator = initialOperator;
    var autoPayout = account['auto_payout'] == true ||
        account['auto_payout'] == 1 ||
        account['auto_payout']?.toString() == '1';
    final hasExistingPhone = initialPhone.isNotEmpty;
    if (!hasExistingPhone) {
      autoPayout = true;
    }
    var verifying = false;
    String? verifiedName = hasExistingPhone && nameController.text.trim().isNotEmpty
        ? nameController.text.trim()
        : null;
    String? verifyError;

    final saved = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          final colors = Theme.of(context).colorScheme;
          final phoneClean = phoneController.text.trim();
          final phoneValid = phoneClean.length == 10 && phoneClean.startsWith('0');
          final unchangedExisting = hasExistingPhone &&
              phoneClean == initialPhone &&
              operator == initialOperator &&
              verifiedName != null;
          final needsVerify = phoneClean.isNotEmpty &&
              !unchangedExisting &&
              verifiedName == null;
          final canSave = !verifying &&
              (autoPayout
                  ? (phoneValid && !needsVerify)
                  : (phoneClean.isEmpty || (phoneValid && !needsVerify)));

          Future<void> verifyLandlordNumber() async {
            if (!phoneValid || verifying) return;
            setSheetState(() {
              verifying = true;
              verifiedName = null;
              verifyError = null;
            });
            try {
              final res = await ApiService.verifyRentSavingsMobileAccount(
                phone: phoneClean,
                operator: operator,
              );
              final accName = (res['account_name'] ?? '').toString().trim();
              if (!sheetContext.mounted) return;
              setSheetState(() {
                verifying = false;
                if (accName.isNotEmpty) {
                  verifiedName = accName;
                  verifyError = null;
                  if (nameController.text.trim().isEmpty) {
                    nameController.text = accName;
                  }
                } else {
                  verifiedName = null;
                  verifyError =
                      'Could not confirm account name for this number.';
                }
              });
            } catch (e) {
              if (!sheetContext.mounted) return;
              setSheetState(() {
                verifying = false;
                verifiedName = null;
                verifyError = _message(e);
              });
            }
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                20 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Header with icon badge & close button
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: (isDark ? _gold : _brown).withValues(
                            alpha: isDark ? .16 : .1,
                          ),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(
                          Icons.send_to_mobile_rounded,
                          color: isDark ? _gold : _brown,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Landlord Auto-Payout',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Verify mobile money before saving',
                              style: TextStyle(
                                color: colors.onSurfaceVariant,
                                fontSize: 12.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),

                  // Step 1: Recipient Mobile Money Section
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
                          'MOBILE MONEY ACCOUNT',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: phoneController,
                          keyboardType: TextInputType.phone,
                          onChanged: (_) => setSheetState(() {
                            verifiedName = null;
                            verifyError = null;
                          }),
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(10),
                          ],
                          decoration: InputDecoration(
                            labelText: 'Landlord mobile number',
                            hintText: '0971234567',
                            prefixIcon: const Icon(
                              Icons.phone_android_rounded,
                              size: 20,
                            ),
                            filled: true,
                            fillColor: colors.surface,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: colors.outlineVariant.withValues(
                                  alpha: .5,
                                ),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                color: colors.outlineVariant.withValues(
                                  alpha: .5,
                                ),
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
                              ('mtn', 'MTN', Color(0xFFD49B00)),
                              ('airtel', 'Airtel', Color(0xFFD32F2F)),
                              ('zamtel', 'Zamtel', Color(0xFF2E7D32)),
                            ]) ...[
                              if (item.$1 != 'mtn') const SizedBox(width: 8),
                              Expanded(
                                child: InkWell(
                                  onTap: () => setSheetState(() {
                                    operator = item.$1;
                                    verifiedName = null;
                                    verifyError = null;
                                  }),
                                  borderRadius: BorderRadius.circular(12),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 160),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    decoration: BoxDecoration(
                                      color: operator == item.$1
                                          ? item.$3.withValues(
                                              alpha: isDark ? .22 : .12,
                                            )
                                          : colors.surface,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: operator == item.$1
                                            ? item.$3
                                            : colors.outlineVariant.withValues(
                                                alpha: .55,
                                              ),
                                        width: operator == item.$1 ? 1.5 : 1,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Container(
                                          width: 8,
                                          height: 8,
                                          decoration: BoxDecoration(
                                            color: item.$3,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          item.$2,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize: 12.5,
                                            color: operator == item.$1
                                                ? (isDark
                                                    ? Colors.white
                                                    : item.$3)
                                                : colors.onSurface,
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
                        const SizedBox(height: 12),
                        if (verifiedName != null && phoneValid)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF17261A)
                                  : const Color(0xFFEDF7EE),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.green.shade700.withValues(
                                  alpha: .38,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: Colors.green.shade700.withValues(
                                      alpha: .15,
                                    ),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.verified_rounded,
                                    color: Colors.green.shade700,
                                    size: 18,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        verifiedName!,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 14,
                                          color: isDark
                                              ? Colors.white
                                              : Colors.green.shade900,
                                        ),
                                      ),
                                      Text(
                                        'Verified ${operator.toUpperCase()} • $phoneClean',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          )
                        else if (phoneClean.isNotEmpty) ...[
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.tonalIcon(
                              onPressed: (!phoneValid || verifying)
                                  ? null
                                  : verifyLandlordNumber,
                              icon: verifying
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.verified_user_rounded,
                                      size: 18,
                                    ),
                              label: Text(
                                verifying
                                    ? 'Verifying account…'
                                    : 'Verify Mobile Account',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    (isDark ? _gold : _brown).withValues(
                                  alpha: .14,
                                ),
                                foregroundColor: isDark ? _gold : _brown,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(13),
                                ),
                              ),
                            ),
                          ),
                          if (verifyError != null) ...[
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.red.shade600.withValues(
                                  alpha: .1,
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.error_outline_rounded,
                                    size: 16,
                                    color: Colors.red.shade600,
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Text(
                                      verifyError!,
                                      style: TextStyle(
                                        color: Colors.red.shade600,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Landlord Name Input
                  TextField(
                    controller: nameController,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Landlord name (optional)',
                      hintText: 'Auto-filled after verification',
                      prefixIcon: const Icon(
                        Icons.person_outline_rounded,
                        size: 20,
                      ),
                      filled: true,
                      fillColor: colors.surfaceContainerHighest,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),

                  const SizedBox(height: 14),

                  // Auto-send Toggle Card
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: autoPayout
                          ? Colors.green.shade700.withValues(
                              alpha: isDark ? .14 : .08,
                            )
                          : colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: autoPayout
                            ? Colors.green.shade700.withValues(alpha: .3)
                            : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: (autoPayout
                                    ? Colors.green.shade700
                                    : colors.onSurfaceVariant)
                                .withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            Icons.bolt_rounded,
                            size: 19,
                            color: autoPayout
                                ? Colors.green.shade700
                                : colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Auto-send on unlock date',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Sends unlocked rent (minus ${_money(_data?['withdrawal_fee'] ?? 28.5)} fee) automatically.',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 12,
                                  height: 1.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Switch.adaptive(
                          value: autoPayout,
                          activeTrackColor: Colors.green.shade700,
                          activeThumbColor: Colors.white,
                          onChanged: (v) => setSheetState(() => autoPayout = v),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Primary Save Button
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: !canSave
                          ? null
                          : () {
                              Navigator.pop(sheetContext, {
                                'landlord_name': nameController.text.trim(),
                                'landlord_phone': phoneClean,
                                'landlord_operator': operator,
                                'auto_payout': autoPayout,
                              });
                            },
                      icon: const Icon(Icons.check_circle_outline_rounded, size: 19),
                      label: Text(
                        autoPayout
                            ? 'Save & Enable Auto-Payout'
                            : 'Save Landlord Details',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: isDark ? _gold : _brown,
                        foregroundColor: isDark ? Colors.black87 : Colors.white,
                        disabledBackgroundColor:
                            (isDark ? _gold : _brown).withValues(alpha: .3),
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(15),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    _disposeLater(nameController);
    _disposeLater(phoneController);
    if (saved == null || !mounted) return;

    _showWorking('Saving landlord details…');
    try {
      final data = await ApiService.saveRentSavingsLandlordPayout(
        landlordName: saved['landlord_name'] as String,
        landlordPhone: saved['landlord_phone'] as String,
        landlordOperator: saved['landlord_operator'] as String,
        autoPayout: saved['auto_payout'] as bool,
      );
      _closeWorkingDialog();
      if (!mounted) return;
      setState(() => _data = data);
      _toast(
        (saved['auto_payout'] as bool)
            ? 'Landlord auto-payout saved and enabled.'
            : 'Landlord payout settings updated.',
      );
    } catch (error) {
      _closeWorkingDialog();
      _toast(_message(error), error: true);
    }
  }

  Future<void> _editGoal() async {
    final account = Map<String, dynamic>.from(_data?['account'] as Map? ?? {});
    final unlock = _resolveSharedUnlock();
    final existingTarget = DateTime.tryParse(
      (account['target_date'] ?? unlock.dateLabel).toString(),
    );
    final lockDateEditable =
        !unlock.hasFixedDate && _data?['unlock_date_locked'] != true;

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _RentGoalDialog(
        initialAmount: _number(account['rent_goal']),
        initialTarget: existingTarget,
        lockDateEditable: lockDateEditable,
      ),
    );
    if (result == null || !mounted) return;
    try {
      final data = await ApiService.setRentSavingsGoal(
        amount: result['amount'] as double,
        targetDate: lockDateEditable ? result['date'] as DateTime? : existingTarget,
      );
      if (!mounted) return;
      setState(() => _data = data);
      _toast('Your rent goal has been updated.');
    } catch (error) {
      _toast(_message(error), error: true);
    }
  }

  Future<void> _deposit() async {
    if (_startingDeposit) return;
    if (!_depositsEnabled) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.construction_outlined, color: Colors.orange, size: 40),
          title: const Text('Temporarily unavailable'),
          content: const Text(
            'Adding money to Rent Savings is under development. Please try again later.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final unlock = _resolveSharedUnlock();
    final account = Map<String, dynamic>.from(_data?['account'] as Map? ?? {});
    final autoPayoutOn = account['auto_payout'] == true ||
        account['auto_payout'] == 1 ||
        account['auto_payout']?.toString() == '1';
    final landlordPhone = (account['landlord_phone'] ?? '').toString().trim();
    final landlordOperator =
        (account['landlord_operator'] ?? '').toString().toUpperCase();
    final landlordName = (account['landlord_name'] ?? '').toString().trim();
    final autoSummary = (autoPayoutOn && landlordPhone.isNotEmpty)
        ? 'Auto-sends to ${landlordName.isNotEmpty ? landlordName : 'your landlord'} ($landlordOperator $landlordPhone) on unlock.'
        : null;

    setState(() => _startingDeposit = true);
    try {
      final result = await RentSavingsDepositSheet.show(
        context: context,
        unlockDateLabel: unlock.dateLabel,
        unlockDaysLeft: unlock.daysLeft,
        autoPayoutSummary: autoSummary,
      );
      if (!mounted || result == null) return;
      if (result.containsKey('balance')) {
        setState(() => _data = result);
      } else {
        await _load();
      }
      _toast('Money added to your Rent Savings.');
    } finally {
      if (mounted) setState(() => _startingDeposit = false);
    }
  }

  Future<void> _handleWithdrawTap({
    required double balance,
    required double availableBalance,
    required double lockedBalance,
    String? nextUnlock,
  }) async {
    if (availableBalance > 0) {
      await _withdraw();
      return;
    }

    final hasLockedFunds = lockedBalance > 0;
    final title = hasLockedFunds ? 'Funds are locked' : 'No funds available';
    final message = hasLockedFunds
        ? 'You have ${_money(balance)} saved, but only ${_money(availableBalance)} is currently available. '
              '${nextUnlock == null ? 'Your deposit is still within its lock period.' : 'Your next deposit unlocks on ${nextUnlock.length >= 10 ? nextUnlock.substring(0, 10) : nextUnlock}.'}'
        : 'Add money to Rent Savings before requesting a withdrawal.';

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(
          hasLockedFunds ? Icons.lock_clock_outlined : Icons.savings_outlined,
          color: hasLockedFunds ? Colors.orange : _gold,
          size: 44,
        ),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
          if (!hasLockedFunds)
            FilledButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                _deposit();
              },
              child: const Text('Add Money'),
            ),
        ],
      ),
    );
  }

  Future<void> _withdraw() async {
    final details = await _moneyDetails(title: 'Withdraw savings');
    if (details == null || !mounted) return;
    final amount = _number(details['amount']);
    final phone = details['phone']?.toString() ?? '';
    final operator = details['operator']?.toString() ?? 'mtn';
    if (amount <= 0 || phone.isEmpty) {
      _toast('Enter a valid amount and phone number.', error: true);
      return;
    }

    final available = _number(_data?['available_balance']);
    final fee = _number(_data?['withdrawal_fee'] ?? 28.5);
    final needed = amount + fee;
    if (available < needed) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          icon: const Icon(Icons.account_balance_wallet_outlined, size: 36),
          title: const Text(
            'Not enough balance',
            textAlign: TextAlign.center,
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
          ),
          content: Text(
            'Available ${_money(available)}\nNeeded ${_money(needed)} (incl. ${_money(fee)} fee)',
            textAlign: TextAlign.center,
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.pop(dialogContext),
                style: FilledButton.styleFrom(backgroundColor: _brown),
                child: const Text('OK'),
              ),
            ),
          ],
        ),
      );
      return;
    }

    String challengeId = '';
    String code = '';

    if (_requireWithdrawOtp) {
      _showWorking('Sending code…');
      Map<String, dynamic> otpSession;
      try {
        otpSession = await ApiService.requestRentSavingsWithdrawOtp(
          amount: amount,
          phone: phone,
          operator: operator,
        );
        _closeWorkingDialog();
      } catch (error) {
        _closeWorkingDialog();
        _toast(_message(error), error: true);
        return;
      }

      challengeId = (otpSession['challenge_id'] ?? '').toString();
      final masked = (otpSession['email_masked'] ?? 'your email').toString();
      if (challengeId.isEmpty) {
        _toast('Could not start email verification.', error: true);
        return;
      }

      final entered = await _askWithdrawOtp(maskedEmail: masked);
      if (entered == null || entered.length != 6 || !mounted) return;
      code = entered;
    }

    _showWorking('Submitting withdrawal…');
    try {
      final result = await ApiService.withdrawRentSavings(
        amount: amount,
        phone: phone,
        operator: operator,
        otpChallengeId: challengeId.isEmpty ? null : challengeId,
        otpCode: code.isEmpty ? null : code,
      );
      _closeWorkingDialog();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;

      final previousBalance = _number(_data?['balance']);
      final previousAvailable = _number(_data?['available_balance']);
      final feeNow = _number(
        result['withdrawn_fee'] ??
            result['withdrawal_fee'] ??
            _data?['withdrawal_fee'] ??
            28.5,
      );
      final deducted = _number(result['total_deducted'] ?? (amount + feeNow));

      final merged = Map<String, dynamic>.from(result);
      merged['withdrawn_amount'] = merged['withdrawn_amount'] ?? amount;
      merged['withdrawn_fee'] = feeNow;
      merged['total_deducted'] = deducted;
      merged['withdrawn_phone'] = merged['withdrawn_phone'] ?? phone;
      merged['withdrawn_operator'] = merged['withdrawn_operator'] ?? operator;
      merged['withdrawal_fee'] = feeNow;

      final apiStatus =
          (merged['withdrawal_status'] ?? '').toString().toLowerCase();
      if (apiStatus != 'failed') {
        merged['withdrawal_status'] = 'completed';
      }

      var remaining = merged['remaining_balance'] != null
          ? _number(merged['remaining_balance'])
          : (merged['balance'] != null
              ? _number(merged['balance'])
              : (previousBalance - deducted));
      var remainingAvailable = merged['remaining_available'] != null
          ? _number(merged['remaining_available'])
          : (merged['available_balance'] != null
              ? _number(merged['available_balance'])
              : (previousAvailable - deducted));
      if (remaining < 0) remaining = 0;
      if (remainingAvailable < 0) remainingAvailable = 0;

      merged['remaining_balance'] = remaining;
      merged['remaining_available'] = remainingAvailable;
      merged['balance'] = remaining;
      merged['available_balance'] = remainingAvailable;
      merged['locked_balance'] = remaining - remainingAvailable;
      if (_number(merged['locked_balance']) < 0) {
        merged['locked_balance'] = 0;
      }

      setState(() {
        _data = merged;
        _lastWithdraw = merged;
      });

      await _showWithdrawResult(
        merged,
        fallbackAmount: amount,
        fallbackPhone: phone,
        fallbackOperator: operator,
      );
      if (mounted) {
        await _load(quiet: true);
        if (mounted && _data != null) {
          setState(() {
            _lastWithdraw = {
              ...?_lastWithdraw,
              'remaining_balance': _data!['balance'],
              'remaining_available': _data!['available_balance'],
              'balance': _data!['balance'],
              'available_balance': _data!['available_balance'],
            };
          });
        }
      }
    } catch (error) {
      _closeWorkingDialog();
      if (!mounted) return;
      _toast(_message(error), error: true);
    }
  }

  Future<void> _showWithdrawResult(
    Map<String, dynamic> result, {
    required double fallbackAmount,
    required String fallbackPhone,
    required String fallbackOperator,
  }) async {
    if (!mounted) return;
    final status = (result['withdrawal_status'] ?? 'completed')
        .toString()
        .toLowerCase();
    final completed = status != 'failed';
    final amount = _number(result['withdrawn_amount'] ?? fallbackAmount);
    final fee = _number(result['withdrawn_fee'] ?? result['withdrawal_fee'] ?? 28.5);
    final totalDeducted = _number(result['total_deducted'] ?? (amount + fee));
    final phone = (result['withdrawn_phone'] ?? fallbackPhone).toString();
    final operator =
        (result['withdrawn_operator'] ?? fallbackOperator).toString().toUpperCase();
    final remaining = _number(
      result['remaining_balance'] ?? result['balance'],
    );
    final title = completed ? 'Withdrawal completed' : 'Withdrawal failed';
    final icon = completed
        ? Icons.check_circle_outline
        : Icons.error_outline;
    final iconColor = completed ? Colors.green : Colors.redAccent;

    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        icon: Icon(icon, color: iconColor, size: 40),
        title: Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _resultRow('Status', completed ? 'COMPLETED' : 'FAILED'),
            _resultRow('Received', _money(amount)),
            _resultRow('Fee', _money(fee)),
            _resultRow('Deducted', _money(totalDeducted)),
            _resultRow('Sent to', '$operator $phone'),
            const Divider(height: 18),
            _resultRow('Remaining', _money(remaining)),
          ],
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              style: FilledButton.styleFrom(backgroundColor: _brown),
              child: const Text('Done'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _resultRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Future<String?> _askWithdrawOtp({required String maskedEmail}) async {
    final digits = List<String>.filled(6, '');
    final focuses = List.generate(6, (_) => FocusNode());
    final controllers = List.generate(6, (_) => TextEditingController());
    String currentCode() => digits.join();

    final code = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final filled = currentCode().length == 6;
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            title: const Text(
              'Enter code',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Sent to $maskedEmail',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final boxW = ((constraints.maxWidth - 40) / 6).clamp(
                      36.0,
                      44.0,
                    );
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(6, (index) {
                        return Padding(
                          padding: EdgeInsets.only(left: index == 0 ? 0 : 6),
                          child: SizedBox(
                            width: boxW,
                            child: TextField(
                              controller: controllers[index],
                              focusNode: focuses[index],
                              autofocus: index == 0,
                              keyboardType: TextInputType.number,
                              textAlign: TextAlign.center,
                              maxLength: 1,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                              ),
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: InputDecoration(
                                counterText: '',
                                filled: true,
                                fillColor: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerHighest,
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: const BorderSide(
                                    color: _brown,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                              onChanged: (value) {
                                if (value.isNotEmpty) {
                                  digits[index] = value.substring(
                                    value.length - 1,
                                  );
                                  controllers[index].text = digits[index];
                                  controllers[index].selection =
                                      const TextSelection.collapsed(offset: 1);
                                  if (index < 5) {
                                    focuses[index + 1].requestFocus();
                                  } else {
                                    focuses[index].unfocus();
                                    if (currentCode().length == 6) {
                                      Navigator.pop(
                                        dialogContext,
                                        currentCode(),
                                      );
                                    }
                                  }
                                } else {
                                  digits[index] = '';
                                  if (index > 0) {
                                    focuses[index - 1].requestFocus();
                                  }
                                }
                                setDialogState(() {});
                              },
                            ),
                          ),
                        );
                      }),
                    );
                  },
                ),
              ],
            ),
            actions: [
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      onPressed: filled
                          ? () => Navigator.pop(dialogContext, currentCode())
                          : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: _brown,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('Confirm'),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );

    for (final node in focuses) {
      node.dispose();
    }
    for (final controller in controllers) {
      controller.dispose();
    }
    return code;
  }

  void _leaveScreen() {
    // Always go to the dashboard. Popping can land on /login when login used
    // Navigator.pushAndRemoveUntil and left GoRouter on the login route.
    context.go('/tenant-dashboard');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg = isDark ? const Color(0xFF0F1117) : Colors.white;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveScreen();
      },
      child: Scaffold(
        backgroundColor: scaffoldBg,
        appBar: AppBar(
          title: Row(
            children: [
              const AppLogo(size: 28),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  'Rent Savings',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                    letterSpacing: -0.2,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          centerTitle: false,
          elevation: 0,
          scrolledUnderElevation: 0,
          surfaceTintColor: Colors.transparent,
          backgroundColor: isDark ? const Color(0xFF181B22) : Colors.white,
          foregroundColor: isDark ? Colors.white : Colors.black87,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(
              height: 1,
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : const Color(0xFFE8ECF2),
            ),
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: 'Back',
            onPressed: _leaveScreen,
          ),
          actions: [
            if (!_loading && _error == null)
              IconButton(
                icon: const Icon(Icons.flag_outlined),
                tooltip: 'Edit rent goal',
                onPressed: _editGoal,
              ),
          ],
        ),
        body: RefreshIndicator(
          color: isDark ? _gold : _brown,
          onRefresh: _load,
          child: _loading
              ? Center(
                  child: CircularProgressIndicator(
                    color: isDark ? _gold : _brown,
                  ),
                )
              : _error != null
                  ? ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 80,
                      ),
                      children: [
                        Container(
                          padding: const EdgeInsets.all(28),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            borderRadius: BorderRadius.circular(22),
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant
                                  .withValues(alpha: .5),
                            ),
                          ),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(16),
                                decoration: BoxDecoration(
                                  color: _brown.withValues(alpha: .08),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.cloud_off_rounded,
                                  size: 36,
                                  color: _brown,
                                ),
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'Could not load savings',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  height: 1.4,
                                ),
                              ),
                              const SizedBox(height: 20),
                              FilledButton.icon(
                                onPressed: _load,
                                style: FilledButton.styleFrom(
                                  backgroundColor: _brown,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                icon: const Icon(Icons.refresh_rounded, size: 18),
                                label: const Text('Try Again'),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : _content(),
        ),
      ),
    );
  }

  Widget _content() {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardSurface = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final subtleBorder = isDark
        ? Colors.white.withValues(alpha: .08)
        : const Color(0xFFE8ECF2);
    final primaryButtonColor = isDark ? _gold : _brown;
    final primaryButtonForeground = isDark ? Colors.black87 : Colors.white;
    final balance = _number(_data?['balance']);
    final availableBalance = _number(_data?['available_balance']);
    final lockedBalance = _number(_data?['locked_balance']);
    final nextUnlock = _data?['next_unlock_date']?.toString();
    final account = Map<String, dynamic>.from(_data?['account'] as Map? ?? {});
    final goal = _number(account['rent_goal']);
    final targetDateRaw = account['target_date']?.toString();
    final progress = (_number(_data?['progress']) / 100).clamp(0.0, 1.0);
    final transactions = List<dynamic>.from(
      _data?['transactions'] as List? ?? [],
    );
    final days = int.tryParse(_data?['days_remaining']?.toString() ?? '');

    String motivation = 'Your future self will thank you for saving early.';
    IconData motivationIcon = Icons.savings_outlined;
    Color motivationAccent = _brown;
    if (progress >= 1) {
      motivation = 'Congratulations! You’ve reached your rent goal.';
      motivationIcon = Icons.verified_rounded;
      motivationAccent = Colors.green.shade700;
    } else if (days != null && days >= 0 && days <= 10) {
      motivation = 'Rent is due in $days days. Keep saving to stay on track!';
      motivationIcon = Icons.notifications_active_outlined;
      motivationAccent = Colors.orange.shade800;
    } else if (balance > 0) {
      motivation =
          'You’re ${_number(_data?['progress']).toStringAsFixed(0)}% of the way to your rent goal.';
      motivationIcon = Icons.trending_up_rounded;
      motivationAccent = _brown;
    }

    final formattedTargetDate =
        targetDateRaw != null && targetDateRaw.length >= 10
            ? targetDateRaw.substring(0, 10)
            : targetDateRaw;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        if (_lastWithdraw != null) ...[
          _withdrawSummaryCard(_lastWithdraw!),
          const SizedBox(height: 16),
        ],

        // Sleek Bank-Card Hero Savings Card
        ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Container(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color(0xFF2B1912),
                  Color(0xFF4F3429),
                  Color(0xFF6D4A3C),
                ],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: _gold.withValues(alpha: 0.24),
                width: 1.1,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF2B1912).withValues(
                    alpha: isDark ? 0.45 : 0.24,
                  ),
                  blurRadius: 22,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Stack(
              children: [
                // Subtle decorative ambient circles for premium card sheen
                Positioned(
                  right: -36,
                  top: -42,
                  child: Container(
                    width: 150,
                    height: 150,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          _gold.withValues(alpha: 0.20),
                          _gold.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: -45,
                  bottom: -55,
                  child: Container(
                    width: 160,
                    height: 160,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          Colors.white.withValues(alpha: 0.09),
                          Colors.white.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Top Brand + Chip + Days Left Row
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 32,
                                height: 22,
                                decoration: BoxDecoration(
                                  gradient: const LinearGradient(
                                    colors: [
                                      Color(0xFFFFDF70),
                                      Color(0xFFD49B00),
                                    ],
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Icon(
                                  Icons.memory_rounded,
                                  size: 14,
                                  color: Color(0xFF3A2318),
                                ),
                              ),
                              const SizedBox(width: 9),
                              const Text(
                                'RENT SAVINGS',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          ),
                          if (days != null && days >= 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.18),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.calendar_today_rounded,
                                    size: 11,
                                    color: _gold,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    days == 0 ? 'Due today' : '$days days left',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),

                      const SizedBox(height: 18),

                      // Balance Section
                      const Text(
                        'Total Balance',
                        style: TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _money(balance),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.7,
                          height: 1.1,
                        ),
                      ),

                      if (_lastWithdraw != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.green.shade600.withValues(alpha: .9),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            'COMPLETED • remaining ${_money(_lastWithdraw!['remaining_balance'] ?? balance)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],

                      const SizedBox(height: 16),

                      // Available & Locked Sub-tiles
                      Row(
                        children: [
                          Expanded(
                            child: _balanceDetail(
                              'Available',
                              _money(availableBalance),
                              Icons.lock_open_rounded,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _balanceDetail(
                              'Locked',
                              _money(lockedBalance),
                              Icons.lock_clock_rounded,
                            ),
                          ),
                        ],
                      ),

                      if (lockedBalance > 0 && nextUnlock != null) ...[
                        const SizedBox(height: 9),
                        Row(
                          children: [
                            Icon(
                              Icons.schedule_rounded,
                              size: 13,
                              color: _gold.withValues(alpha: .9),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Next unlock: ${nextUnlock.length >= 10 ? nextUnlock.substring(0, 10) : nextUnlock}',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ],

                      const SizedBox(height: 16),

                      // Goal Progress Bar
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${(progress * 100).toStringAsFixed(0)}% of goal',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          InkWell(
                            onTap: _editGoal,
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Goal ${_money(goal)}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Icon(
                                    Icons.edit_rounded,
                                    size: 12,
                                    color: _gold,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 6.5,
                          backgroundColor: Colors.white.withValues(alpha: .16),
                          color: _gold,
                        ),
                      ),

                      const SizedBox(height: 16),
                      Container(
                        height: 1,
                        color: Colors.white.withValues(alpha: 0.12),
                      ),
                      const SizedBox(height: 12),

                      // Embossed Cardholder Name + Target Date Footer
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'ACCOUNT HOLDER',
                                  style: TextStyle(
                                    color: Colors.white54,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.9,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  (_data?['tenant_name'] ??
                                          _data?['user_name'] ??
                                          account['tenant_name'] ??
                                          _tenantName)
                                      .toString()
                                      .trim()
                                      .isNotEmpty
                                      ? (_data?['tenant_name'] ??
                                              _data?['user_name'] ??
                                              account['tenant_name'] ??
                                              _tenantName)
                                          .toString()
                                          .trim()
                                          .toUpperCase()
                                      : 'TENANT SAVINGS',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (formattedTargetDate != null &&
                              formattedTargetDate.isNotEmpty)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                const Text(
                                  'TARGET DATE',
                                  style: TextStyle(
                                    color: Colors.white54,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.9,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  formattedTargetDate,
                                  style: const TextStyle(
                                    color: _gold,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 16),

        // Quick Actions Row
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _startingDeposit ? null : _deposit,
                icon: _startingDeposit
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: primaryButtonForeground,
                        ),
                      )
                    : const Icon(Icons.add_rounded, size: 20),
                label: Text(
                  _startingDeposit ? 'Opening…' : 'Add Money',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: primaryButtonColor,
                  foregroundColor: primaryButtonForeground,
                  disabledBackgroundColor: primaryButtonColor.withValues(
                    alpha: .55,
                  ),
                  disabledForegroundColor: primaryButtonForeground.withValues(
                    alpha: .8,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _handleWithdrawTap(
                  balance: balance,
                  availableBalance: availableBalance,
                  lockedBalance: lockedBalance,
                  nextUnlock: nextUnlock,
                ),
                icon: Icon(
                  availableBalance > 0
                      ? Icons.outbox_rounded
                      : lockedBalance > 0
                          ? Icons.lock_clock_rounded
                          : Icons.money_off_rounded,
                  size: 19,
                ),
                label: Text(
                  availableBalance > 0
                      ? 'Withdraw'
                      : lockedBalance > 0
                          ? 'Funds Locked'
                          : 'No Funds',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: cardSurface,
                  foregroundColor: isDark ? _gold : _brown,
                  side: BorderSide(
                    color: availableBalance > 0 || lockedBalance > 0
                        ? (isDark
                            ? _gold.withValues(alpha: .6)
                            : _brown.withValues(alpha: .45))
                        : colors.outlineVariant,
                    width: 1.2,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 10),

        // Subtle Fee Note & Edit Goal Shortcut
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.info_outline_rounded,
              size: 14,
              color: colors.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'A ${_money(_data?['withdrawal_fee'] ?? 28.5)} fee applies to every withdrawal.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 16),

        // Landlord Auto-Payout Card
        _landlordPayoutCard(
          account: account,
          unlockDateLabel: _resolveSharedUnlock().dateLabel,
          cardSurface: cardSurface,
          subtleBorder: subtleBorder,
          isDark: isDark,
          colors: colors,
        ),

        const SizedBox(height: 14),

        // Neat Insight / Motivation Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardSurface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: subtleBorder),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (isDark ? _gold : motivationAccent).withValues(
                    alpha: .12,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  motivationIcon,
                  color: isDark ? _gold : motivationAccent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  motivation,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                    height: 1.35,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: _editGoal,
                tooltip: 'Edit rent goal and due date',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.tune_rounded,
                  size: 20,
                  color: isDark ? _gold : _brown,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 22),

        // Activity Header
        Builder(
          builder: (context) {
            final filteredTx = _filterTransactions(transactions);
            final hasActiveFilter =
                _txStatusFilter != 'all' || _txDateFilter != 'all';
            final customLabel = _txCustomRange != null
                ? '${_shortDate(_txCustomRange!.start)} – ${_shortDate(_txCustomRange!.end)}'
                : 'Pick Dates';

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Recent Activity',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                    Row(
                      children: [
                        if (hasActiveFilter)
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _txStatusFilter = 'all';
                                _txDateFilter = 'all';
                                _txCustomRange = null;
                              });
                            },
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(
                              'Clear',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isDark ? _gold : _brown,
                              ),
                            ),
                          ),
                        if (transactions.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: (isDark ? _gold : _brown)
                                  .withValues(alpha: .1),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '${filteredTx.length} ${filteredTx.length == 1 ? 'item' : 'items'}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isDark ? _gold : _brown,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                if (transactions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1A1715)
                          : const Color(0xFFF8F7F5),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: subtleBorder),
                    ),
                    child: Column(
                      children: [
                        // 1. Segmented Status Bar (All | Completed | Pending | Failed)
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.05)
                                : const Color(0xFFEEEAE5),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              for (final tab in const [
                                (key: 'all', label: 'All', dot: null),
                                (
                                  key: 'completed',
                                  label: 'Done',
                                  dot: Color(0xFF16A34A),
                                ),
                                (
                                  key: 'pending',
                                  label: 'Pending',
                                  dot: Color(0xFFD97706),
                                ),
                                (
                                  key: 'failed',
                                  label: 'Failed',
                                  dot: Color(0xFFDC2626),
                                ),
                              ])
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () => setState(
                                      () => _txStatusFilter = tab.key,
                                    ),
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 160),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                        horizontal: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: _txStatusFilter == tab.key
                                            ? (isDark ? _gold : _brown)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(9),
                                        boxShadow: _txStatusFilter == tab.key
                                            ? [
                                                BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.12),
                                                  blurRadius: 6,
                                                  offset: const Offset(0, 2),
                                                ),
                                              ]
                                            : null,
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (tab.dot != null) ...[
                                            Container(
                                              width: 6,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                color: _txStatusFilter ==
                                                        tab.key
                                                    ? (isDark
                                                        ? Colors.black87
                                                        : Colors.white)
                                                    : tab.dot,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                          ],
                                          Flexible(
                                            child: Text(
                                              tab.label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: _txStatusFilter ==
                                                        tab.key
                                                    ? (isDark
                                                        ? Colors.black87
                                                        : Colors.white)
                                                    : (isDark
                                                        ? Colors.white70
                                                        : Colors.black87),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        // 2. Compact Date Filter Row + Calendar Range Button
                        Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  for (final d in const [
                                    (key: 'all', label: 'All'),
                                    (key: 'today', label: 'Today'),
                                    (key: '7d', label: '7D'),
                                    (key: '30d', label: '30D'),
                                  ])
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: InkWell(
                                        onTap: () => setState(() {
                                          _txDateFilter = d.key;
                                          if (d.key == 'all') {
                                            _txCustomRange = null;
                                          }
                                        }),
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: _txDateFilter == d.key
                                                ? (isDark
                                                    ? _gold.withValues(
                                                        alpha: 0.18,
                                                      )
                                                    : _brown.withValues(
                                                        alpha: 0.12,
                                                      ))
                                                : Colors.transparent,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: _txDateFilter == d.key
                                                  ? (isDark ? _gold : _brown)
                                                  : subtleBorder,
                                            ),
                                          ),
                                          child: Text(
                                            d.label,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: _txDateFilter == d.key
                                                  ? (isDark ? _gold : _brown)
                                                  : (isDark
                                                      ? Colors.white70
                                                      : Colors.black87),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            InkWell(
                              onTap: _pickTransactionDateRange,
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: _txDateFilter == 'custom'
                                      ? (isDark ? _gold : _brown)
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : Colors.white),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: _txDateFilter == 'custom'
                                        ? (isDark ? _gold : _brown)
                                        : subtleBorder,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.calendar_month_rounded,
                                      size: 14,
                                      color: _txDateFilter == 'custom'
                                          ? (isDark
                                              ? Colors.black87
                                              : Colors.white)
                                          : (isDark ? _gold : _brown),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      _txDateFilter == 'custom'
                                          ? customLabel
                                          : 'Date',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: _txDateFilter == 'custom'
                                            ? (isDark
                                                ? Colors.black87
                                                : Colors.white)
                                            : (isDark
                                                ? Colors.white
                                                : Colors.black87),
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
                ],
                const SizedBox(height: 12),

                if (transactions.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 32,
                    ),
                    decoration: BoxDecoration(
                      color: cardSurface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: subtleBorder),
                    ),
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: (isDark ? _gold : _brown)
                                .withValues(alpha: .1),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.savings_outlined,
                            size: 36,
                            color: isDark ? _gold : _brown,
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'No savings activity yet',
                          style: TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Every small deposit brings you closer to paying your rent on time.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 13.5,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (filteredTx.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 26,
                    ),
                    decoration: BoxDecoration(
                      color: cardSurface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: subtleBorder),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          Icons.filter_list_off_rounded,
                          size: 32,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'No matching transactions',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _txStatusFilter = 'all';
                              _txDateFilter = 'all';
                              _txCustomRange = null;
                            });
                          },
                          child: Text(
                            'Reset Filters',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: isDark ? _gold : _brown,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  ...filteredTx.map(_transactionTile),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _landlordPayoutCard({
    required Map<String, dynamic> account,
    required String unlockDateLabel,
    required Color cardSurface,
    required Color subtleBorder,
    required bool isDark,
    required ColorScheme colors,
  }) {
    final landlordName = (account['landlord_name'] ?? '').toString().trim();
    final landlordPhone = (account['landlord_phone'] ?? '').toString().trim();
    final landlordOp =
        (account['landlord_operator'] ?? '').toString().trim().toUpperCase();
    final autoPayout = account['auto_payout'] == true ||
        account['auto_payout'] == 1 ||
        account['auto_payout']?.toString() == '1';
    final hasLandlord = landlordPhone.isNotEmpty;

    final formattedPhone = landlordPhone.length == 10
        ? '${landlordPhone.substring(0, 3)} ${landlordPhone.substring(3, 6)} ${landlordPhone.substring(6)}'
        : landlordPhone;

    if (!hasLandlord) {
      return _GlowingAutoPayoutCard(
        isDark: isDark,
        isActive: false,
        onTap: _editLandlordPayout,
        child: Row(
          children: [
            _GlowingCircleIcon(
              icon: Icons.send_to_mobile_rounded,
              accent: isDark ? _gold : _brown,
              isDark: isDark,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Landlord Auto-Payout',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Auto-send unlocked rent directly to your landlord',
                    style: TextStyle(
                      color: isDark ? Colors.white70 : const Color(0xFF475569),
                      fontSize: 12.2,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 13,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                color: isDark ? _gold : _brown,
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: (isDark ? _gold : _brown).withValues(alpha: 0.3),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Text(
                'Set Up',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.black87 : Colors.white,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final statusColor =
        autoPayout ? const Color(0xFF10B981) : Colors.orange.shade700;
    final initial = landlordName.isNotEmpty
        ? landlordName.substring(0, 1).toUpperCase()
        : 'L';

    return _GlowingAutoPayoutCard(
      isDark: isDark,
      isActive: autoPayout,
      onTap: _editLandlordPayout,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    'Landlord Auto-Payout',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14.5,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: statusColor.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: statusColor.withValues(alpha: 0.7),
                                blurRadius: 6,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          autoPayout ? 'Active' : 'Paused',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: statusColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: (isDark ? _gold : _brown).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Edit',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isDark ? _gold : _brown,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: autoPayout
                        ? const [Color(0xFF059669), Color(0xFF10B981)]
                        : const [Color(0xFF422A20), _brown],
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: (autoPayout ? const Color(0xFF10B981) : _brown)
                          .withValues(alpha: 0.35),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                alignment: Alignment.center,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            landlordName.isNotEmpty
                                ? landlordName
                                : 'Verified Landlord',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          Icons.verified_rounded,
                          size: 16,
                          color: Colors.green.shade600,
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      landlordOp.isNotEmpty
                          ? '$landlordOp · $formattedPhone'
                          : formattedPhone,
                      style: TextStyle(
                        color: isDark
                            ? Colors.white70
                            : const Color(0xFF475569),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: subtleBorder),
          const SizedBox(height: 9),
          Row(
            children: [
              Icon(
                autoPayout
                    ? Icons.schedule_rounded
                    : Icons.pause_circle_outline_rounded,
                size: 14,
                color: autoPayout ? statusColor : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  autoPayout
                      ? 'Auto-sends unlocked rent on $unlockDateLabel'
                      : 'Auto-send paused · tap Edit to enable',
                  style: TextStyle(
                    color: isDark ? Colors.white70 : const Color(0xFF475569),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _withdrawSummaryCard(Map<String, dynamic> result) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final status =
        (result['withdrawal_status'] ?? 'completed').toString().toLowerCase();
    final completed = status == 'completed';
    final amount = _number(result['withdrawn_amount']);
    final fee =
        _number(result['withdrawn_fee'] ?? result['withdrawal_fee'] ?? 28.5);
    final totalDeducted = _number(result['total_deducted'] ?? (amount + fee));
    final phone = (result['withdrawn_phone'] ?? '').toString();
    final operator =
        (result['withdrawn_operator'] ?? '').toString().toUpperCase();
    final remaining = _number(
      result['remaining_balance'] ?? result['balance'] ?? _data?['balance'],
    );
    final accent = completed ? Colors.green.shade700 : Colors.orange.shade800;
    final bg = isDark
        ? (completed ? const Color(0xFF17261A) : const Color(0xFF2B2214))
        : (completed ? const Color(0xFFEDF7EE) : const Color(0xFFFFF8E5));

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: .28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                completed ? Icons.check_circle_rounded : Icons.hourglass_top,
                color: accent,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  completed
                      ? 'Withdrawal completed'
                      : 'Withdrawal ${status.toUpperCase()}',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14.5,
                    color: isDark ? Colors.white : accent,
                  ),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _lastWithdraw = null),
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '${_money(amount)} sent to $operator $phone',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Deducted: ${_money(totalDeducted)}',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                'Remaining: ${_money(remaining)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13.5,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _balanceDetail(String label, String value, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .11),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: .14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: _gold, size: 15),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _transactionTile(dynamic raw) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final cardSurface = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final subtleBorder = isDark
        ? Colors.white.withValues(alpha: .08)
        : Colors.black.withValues(alpha: .06);

    final item = Map<String, dynamic>.from(raw as Map);
    final deposit = item['type'] == 'deposit';
    final isAutoLandlord =
        !deposit && (item['payment_method']?.toString() ?? '') == 'auto-landlord-payout';
    final status = (item['status']?.toString() ?? 'pending').toLowerCase();
    final fee = _number(item['fee']);
    final phone = item['phone']?.toString() ?? '';
    final operator = (item['operator']?.toString() ?? '').toUpperCase();
    final statusColor = status == 'completed'
        ? Colors.green.shade700
        : status == 'failed'
            ? Colors.red.shade600
            : Colors.orange.shade700;
    final typeAccent = deposit
        ? Colors.green.shade700
        : isAutoLandlord
            ? Colors.indigo.shade600
            : Colors.orange.shade800;

    final subtitleParts = <String>[
      item['created_at']?.toString() ?? '',
      if (!deposit && phone.isNotEmpty)
        '${isAutoLandlord ? 'Landlord ' : 'To '}${operator.isNotEmpty ? '$operator ' : ''}$phone',
      if (fee > 0) 'K${fee.toStringAsFixed(2)} fee',
      if (deposit && item['lock_until'] != null)
        'Locked until ${item['lock_until'].toString().length >= 10 ? item['lock_until'].toString().substring(0, 10) : item['lock_until']}',
    ].where((part) => part.trim().isNotEmpty).join(' • ');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: subtleBorder),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: typeAccent.withValues(alpha: isDark ? .18 : .1),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              deposit
                  ? Icons.south_west_rounded
                  : isAutoLandlord
                      ? Icons.send_to_mobile_rounded
                      : Icons.north_east_rounded,
              color: typeAccent,
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deposit
                      ? 'Savings Deposit'
                      : isAutoLandlord
                          ? 'Auto-Sent to Landlord'
                          : 'Withdrawal',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                ),
                if (subtitleParts.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitleParts,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${deposit ? '+' : '-'}${_money(_number(item['amount']) + (deposit ? 0 : fee))}',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14.5,
                  color: typeAccent,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: isDark ? .2 : .1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  status.toUpperCase(),
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.3,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RentGoalDialog extends StatefulWidget {
  const _RentGoalDialog({
    required this.initialAmount,
    required this.initialTarget,
    this.lockDateEditable = false,
  });

  final double initialAmount;
  final DateTime? initialTarget;
  final bool lockDateEditable;

  @override
  State<_RentGoalDialog> createState() => _RentGoalDialogState();
}

class _RentGoalDialogState extends State<_RentGoalDialog> {
  late final TextEditingController _amountController;
  DateTime? _target;
  String? _amountError;

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(
      text: widget.initialAmount.toStringAsFixed(0),
    );
    _target = widget.initialTarget;
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _chooseDate() async {
    if (!widget.lockDateEditable) return;
    final today = DateUtils.dateOnly(DateTime.now());
    var initialDate = _target ?? today.add(const Duration(days: 30));
    if (initialDate.isBefore(today)) initialDate = today;
    final picked = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: today,
      lastDate: today.add(const Duration(days: 730)),
    );
    if (picked != null && mounted) setState(() => _target = picked);
  }

  void _save() {
    final parsed = double.tryParse(_amountController.text.trim());
    if (parsed == null || parsed <= 0) {
      setState(() => _amountError = 'Enter a rent goal greater than K0.');
      return;
    }
    Navigator.of(
      context,
    ).pop(<String, dynamic>{'amount': parsed, 'date': _target});
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dateText = _target == null
        ? 'Choose rent due date'
        : '${_target!.day}/${_target!.month}/${_target!.year}';

    return AlertDialog(
      scrollable: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: const Text(
        'Set your rent goal',
        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 19),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _amountController,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) {
              if (_amountError != null) setState(() => _amountError = null);
            },
            decoration: InputDecoration(
              labelText: 'Rent goal (K)',
              prefixText: 'K ',
              errorText: _amountError,
              filled: true,
              fillColor: colors.surfaceContainerHighest,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (widget.lockDateEditable)
            InkWell(
              onTap: _chooseDate,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.event_rounded,
                      size: 20,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        dateText,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: _target == null
                              ? colors.onSurfaceVariant
                              : colors.onSurface,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: colors.surfaceContainerHighest.withValues(alpha: .7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 19,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Unlock date: $dateText',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Unlock date is fixed and cannot be edited.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF5A3D31),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: const Text('Save Goal'),
        ),
      ],
    );
  }
}

class _GlowingAutoPayoutCard extends StatefulWidget {
  const _GlowingAutoPayoutCard({
    required this.isDark,
    required this.isActive,
    required this.onTap,
    required this.child,
  });

  final bool isDark;
  final bool isActive;
  final VoidCallback onTap;
  final Widget child;

  @override
  State<_GlowingAutoPayoutCard> createState() => _GlowingAutoPayoutCardState();
}

class _GlowingAutoPayoutCardState extends State<_GlowingAutoPayoutCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final primaryOrb = widget.isActive
        ? const Color(0xFF10B981)
        : const Color(0xFFFFC107);
    final secondaryOrb = widget.isActive
        ? const Color(0xFFFFC107)
        : const Color(0xFF8D5B4C);
    final thirdOrb = widget.isActive
        ? const Color(0xFF34D399)
        : const Color(0xFFF59E0B);

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final angle = _controller.value * 2 * math.pi;
        final dx1 = math.cos(angle) * 34;
        final dy1 = math.sin(angle) * 18;
        final dx2 = math.sin(angle * 0.9) * 38;
        final dy2 = math.cos(angle * 0.9) * 16;
        final pulse = 0.85 + 0.25 * math.sin(angle * 2);

        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: BorderRadius.circular(20),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Container(
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1B1816) : Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: primaryOrb.withValues(alpha: isDark ? 0.32 : 0.38),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: primaryOrb.withValues(
                        alpha: (isDark ? 0.14 : 0.12) * pulse,
                      ),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Stack(
                  children: [
                    // Moving glowing orb 1 (top-right orbit)
                    Positioned(
                      right: -18 + dx1,
                      top: -26 + dy1,
                      child: Transform.scale(
                        scale: pulse,
                        child: Container(
                          width: 115,
                          height: 115,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [
                                primaryOrb.withValues(
                                  alpha: isDark ? 0.34 : 0.26,
                                ),
                                primaryOrb.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Moving glowing orb 2 (bottom-left orbit)
                    Positioned(
                      left: -24 + dx2,
                      bottom: -30 + dy2,
                      child: Container(
                        width: 105,
                        height: 105,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              secondaryOrb.withValues(
                                alpha: isDark ? 0.28 : 0.20,
                              ),
                              secondaryOrb.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Subtle accent orb 3 (center-right glow)
                    Positioned(
                      right: 52 - dx2 * 0.5,
                      bottom: -24 - dy1 * 0.5,
                      child: Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              thirdOrb.withValues(
                                alpha: isDark ? 0.24 : 0.16,
                              ),
                              thirdOrb.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Foreground card content
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: child,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _GlowingCircleIcon extends StatelessWidget {
  const _GlowingCircleIcon({
    required this.icon,
    required this.accent,
    required this.isDark,
  });

  final IconData icon;
  final Color accent;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent.withValues(alpha: isDark ? 0.18 : 0.12),
        border: Border.all(
          color: accent.withValues(alpha: 0.45),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.28),
            blurRadius: 12,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Icon(icon, size: 21, color: accent),
    );
  }
}

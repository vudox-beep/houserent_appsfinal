import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../services/api_service.dart';
import '../../services/firebase_messaging_service.dart';
import '../../utils/app_error.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/change_password_sheet.dart';
import '../../widgets/skeleton_loader.dart';
import '../../widgets/two_factor_otp_sheet.dart';
import '../../widgets/two_factor_prompt_sheet.dart';
import '../home_screen.dart'; // Import PropertyCard from home_screen.dart
import '../notifications_screen.dart';
import 'tenant_hunt_chat_screen.dart';
import 'tenant_rent_support_screen.dart';
import '../rental_leases_screen.dart';

const List<String> _monthNames = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

DateTime? _tryParseDate(dynamic value) {
  if (value == null) return null;
  final raw = value.toString().trim();
  if (raw.isEmpty) return null;

  final direct = DateTime.tryParse(raw);
  if (direct != null) return direct;

  // Handles values like "Apr 05, 2026".
  final parts = raw.split(',');
  if (parts.length == 2) {
    final left = parts[0].trim().split(RegExp(r'\s+'));
    final year = int.tryParse(parts[1].trim());
    if (left.length == 2 && year != null) {
      const shortMonths = <String>[
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      final monthIndex = shortMonths.indexOf(left[0]);
      final day = int.tryParse(left[1]);
      if (monthIndex >= 0 && day != null) {
        return DateTime(year, monthIndex + 1, day);
      }
    }
  }

  return null;
}

String _formatDate(DateTime date) =>
    '${_monthNames[date.month - 1]} ${date.day}, ${date.year}';

String _calculateNextDueDate(Map<String, dynamic>? rental) {
  if (rental == null) return '--';

  final parsedApiDue = _tryParseDate(rental['next_due_date']);
  if (parsedApiDue != null) {
    return _formatDate(parsedApiDue);
  }

  final rawApiDue = rental['next_due_date']?.toString().trim();
  if (rawApiDue != null && rawApiDue.isNotEmpty) {
    return rawApiDue;
  }

  final now = DateTime.now();
  final start = _tryParseDate(rental['start_date']) ?? now;
  final startDay = start.day;

  final latestPayment = rental['latest_payment'];
  if (latestPayment is Map<String, dynamic>) {
    final monthYearRaw = latestPayment['month_year']?.toString().trim() ?? '';
    final monthYearParts = monthYearRaw.split(RegExp(r'\s+'));
    if (monthYearParts.length == 2) {
      final year = int.tryParse(monthYearParts[1]);
      final monthName = monthYearParts[0];
      final monthIndex = _monthNames.indexWhere((m) => m == monthName);
      if (year != null && monthIndex >= 0) {
        var monthsPaid =
            int.tryParse('${latestPayment['months_paid'] ?? ''}') ?? 0;
        if (monthsPaid < 1) {
          final paidAmount =
              double.tryParse('${latestPayment['amount'] ?? ''}') ?? 0;
          final rentAmount =
              double.tryParse(
                '${rental['rent_amount'] ?? rental['price'] ?? ''}',
              ) ??
              0;
          if (rentAmount > 0) {
            monthsPaid = (paidAmount / rentAmount).round();
          }
          if (monthsPaid < 1) monthsPaid = 1;
        }

        final monthBase = DateTime(year, monthIndex + 1, 1);
        final dueBase = DateTime(
          monthBase.year,
          monthBase.month + monthsPaid,
          1,
        );
        final lastDay = DateTime(dueBase.year, dueBase.month + 1, 0).day;
        final due = DateTime(
          dueBase.year,
          dueBase.month,
          startDay <= lastDay ? startDay : lastDay,
        );
        return _formatDate(due);
      }
    }
  }

  // Fallback to next cycle using rental start day.
  var dueYear = now.year;
  var dueMonth = now.month;
  if (now.day > startDay) {
    dueMonth += 1;
    if (dueMonth > 12) {
      dueMonth = 1;
      dueYear += 1;
    }
  }
  final daysInMonth = DateTime(dueYear, dueMonth + 1, 0).day;
  final dueDay = startDay <= daysInMonth ? startDay : daysInMonth;
  return _formatDate(DateTime(dueYear, dueMonth, dueDay));
}

class TenantDashboard extends StatefulWidget {
  final int initialTabIndex;

  const TenantDashboard({super.key, this.initialTabIndex = 0});

  @override
  State<TenantDashboard> createState() => _TenantDashboardState();
}

class _TenantDashboardState extends State<TenantDashboard> {
  int _selectedIndex = 0;
  int _unreadNotifications = 0;

  static final List<Widget> _widgetOptions = <Widget>[
    const _TenantOverviewTab(),
    const _TenantRentalsTab(),
    const _TenantPaymentsTab(),
    const _TenantSavedTab(),
    const _TenantProfileTab(),
    const TenantHuntChatScreen(embedded: true),
    const NotificationsScreen(embedded: true),
  ];

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialTabIndex;
    _loadUnreadCount();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _showRentSavingsIntro();
      if (mounted) {
        await TwoFactorPromptSheet.maybeShow(context, isDealer: false);
      }
    });
  }

  Future<void> _showRentSavingsIntro() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('rent_savings_intro_seen_v1') == true || !mounted) return;
    await prefs.setBool('rent_savings_intro_seen_v1', true);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(
          Icons.savings_outlined,
          size: 46,
          color: Color(0xFF5A3D31),
        ),
        title: const Text('💰 New: Rent Savings'),
        content: const Text(
          'Do you often spend the money you planned to use for rent?\n\n'
          'Save it inside HouseRent Africa instead. Track your progress, receive reminders, and always be ready when rent is due.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Maybe Later'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              context.push('/rent-savings');
            },
            child: const Text('Start Saving Now'),
          ),
        ],
      ),
    );
  }

  Future<void> _loadUnreadCount() async {
    try {
      final notifs = await ApiService.fetchNotifications();
      if (mounted) {
        setState(() {
          _unreadNotifications = notifs.where((n) => n['is_read'] == 0).length;
        });
      }
    } catch (_) {}
  }

  @override
  void didUpdateWidget(TenantDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTabIndex != oldWidget.initialTabIndex) {
      setState(() {
        _selectedIndex = widget.initialTabIndex;
      });
    }
  }

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  Future<void> _logout() async {
    await FirebaseMessagingService.unregisterCurrentDevice();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('token');
    await prefs.remove('role');
    if (context.mounted) {
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final compactTopBar = MediaQuery.sizeOf(context).width < 520;
    final onAlerts = _selectedIndex == 6;
    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0F1117) : Colors.white,
      // Alerts tab provides its own logo AppBar.
      appBar: onAlerts
          ? null
          : AppBar(
              backgroundColor: isDark ? const Color(0xFF181B22) : Colors.white,
              foregroundColor: isDark ? Colors.white : Colors.black87,
              surfaceTintColor: Colors.transparent,
              shadowColor: Colors.transparent,
              scrolledUnderElevation: 0,
              elevation: 0,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(1),
                child: Container(
                  height: 1,
                  color: isDark
                      ? Colors.white.withOpacity(0.08)
                      : const Color(0xFFE8ECF2),
                ),
              ),
              title: Row(
                children: [
                  const AppLogo(size: 30),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'Tenant Dashboard',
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
              actions: [
                if (!compactTopBar)
                  IconButton(
                    icon: const Icon(Icons.home),
                    tooltip: 'Home',
                    onPressed: () => context.go('/home'),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: Badge(
                    label: Text('$_unreadNotifications'),
                    isLabelVisible: _unreadNotifications > 0,
                    offset: const Offset(-4, 4),
                    child: IconButton(
                      icon: const Icon(Icons.notifications_outlined),
                      tooltip: 'Notifications',
                      onPressed: () => setState(() => _selectedIndex = 6),
                    ),
                  ),
                ),
                if (compactTopBar)
                  PopupMenuButton<String>(
                    tooltip: 'More actions',
                    onSelected: (value) {
                      if (value == 'home') {
                        context.go('/home');
                      } else if (value == 'logout') {
                        _logout();
                      }
                    },
                    itemBuilder: (context) => const [
                      PopupMenuItem(
                        value: 'home',
                        child: ListTile(
                          leading: Icon(Icons.home_outlined),
                          title: Text('Home'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                      PopupMenuItem(
                        value: 'logout',
                        child: ListTile(
                          leading: Icon(Icons.logout),
                          title: Text('Log out'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.logout),
                    tooltip: 'Log out',
                    onPressed: _logout,
                  ),
              ],
            ),
      body: _widgetOptions.elementAt(_selectedIndex),
      bottomNavigationBar: _buildModernBottomBar(context),
    );
  }

  Widget _buildModernBottomBar(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final activeColor = isDark ? brandGold : Colors.black87;
    final inactiveColor = isDark ? Colors.white54 : Colors.black54;
    final barSurface = isDark ? const Color(0xFF181B22) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    final navItems = <({
      IconData icon,
      IconData activeIcon,
      String label,
      int badgeCount,
    })>[
      (
        icon: Icons.grid_view_outlined,
        activeIcon: Icons.grid_view_rounded,
        label: 'Home',
        badgeCount: 0,
      ),
      (
        icon: Icons.key_outlined,
        activeIcon: Icons.key_rounded,
        label: 'Rentals',
        badgeCount: 0,
      ),
      (
        icon: Icons.account_balance_wallet_outlined,
        activeIcon: Icons.account_balance_wallet_rounded,
        label: 'Pay',
        badgeCount: 0,
      ),
      (
        icon: Icons.favorite_border_rounded,
        activeIcon: Icons.favorite_rounded,
        label: 'Saved',
        badgeCount: 0,
      ),
      (
        icon: Icons.person_outline_rounded,
        activeIcon: Icons.person_rounded,
        label: 'Profile',
        badgeCount: 0,
      ),
      (
        icon: Icons.forum_outlined,
        activeIcon: Icons.forum_rounded,
        label: 'Chat',
        badgeCount: 0,
      ),
      (
        icon: Icons.notifications_none_rounded,
        activeIcon: Icons.notifications_rounded,
        label: 'Alerts',
        badgeCount: _unreadNotifications,
      ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: barSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: borderColor, width: 1)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
            blurRadius: 18,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
          child: Row(
            children: List.generate(navItems.length, (index) {
              final item = navItems[index];
              final selected = _selectedIndex == index;
              final iconWidget = Icon(
                selected ? item.activeIcon : item.icon,
                size: selected ? 22 : 20,
                color: selected ? activeColor : inactiveColor,
              );

              return Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _onItemTapped(index);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 2,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? activeColor.withValues(alpha: isDark ? 0.16 : 0.10)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        item.badgeCount > 0
                            ? Badge(
                                label: Text(
                                  item.badgeCount > 99
                                      ? '99+'
                                      : '${item.badgeCount}',
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                backgroundColor: Colors.redAccent,
                                child: iconWidget,
                              )
                            : iconWidget,
                        const SizedBox(height: 3),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: selected ? activeColor : inactiveColor,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

class _TenantOverviewTab extends StatefulWidget {
  const _TenantOverviewTab();

  @override
  State<_TenantOverviewTab> createState() => _TenantOverviewTabState();
}

class _TenantOverviewTabState extends State<_TenantOverviewTab> {
  Map<String, dynamic>? _profile;
  List<dynamic> _rentals = [];
  List<dynamic> _payments = [];
  bool _isLoading = true;
  bool _isPro = false;

  @override
  void initState() {
    super.initState();
    _loadDashboardData();
  }

  Future<void> _loadDashboardData() async {
    try {
      final profile = await ApiService.getProfile();
      final rentals = await ApiService.fetchMyRentals();
      final payments = await ApiService.fetchPaymentHistory();

      bool isPro = profile['is_pro'] == true;
      try {
        final userId = profile['id']?.toString() ?? '';
        if (userId.isNotEmpty) {
          final response = await http.post(
            Uri.parse(
              'https://houseforrent.site/api/tenant_contact_payment.php',
            ),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {'action': 'get_status', 'user_id': userId},
          );
          if (response.statusCode == 200) {
            final decoded = jsonDecode(response.body);
            if (decoded['status'] == 'success' && decoded['has_paid'] == true) {
              isPro = true;
            }
          }
        }
      } catch (pe) {
        // Suppress
      }

      if (mounted) {
        setState(() {
          _profile = profile;
          _rentals = rentals;
          _payments = payments;
          _isPro = isPro;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const SkeletonTenantOverview();
    }

    final userName = _profile?['name'] ?? 'Tenant';
    final userEmail = _profile?['email'] ?? 'your email';

    final hasRental = _rentals.isNotEmpty;
    final currentRental = hasRental
        ? _rentals.first['title'] ?? 'Active Rental'
        : 'None';

    final nextDueDate = hasRental
        ? _calculateNextDueDate(_rentals.first as Map<String, dynamic>?)
        : '--';
    final lastPayment = _payments.isNotEmpty
        ? 'ZMW ${_payments.first['amount']}'
        : '--';

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg = isDark ? const Color(0xFF0F1117) : Colors.white;
    final cardSurface = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final subtleBorder = isDark
        ? Colors.white.withValues(alpha: .08)
        : Colors.black.withValues(alpha: .06);
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final firstInitial =
        userName.toString().trim().isNotEmpty
            ? userName.toString().trim().substring(0, 1).toUpperCase()
            : 'T';

    return Container(
      color: scaffoldBg,
      child: RefreshIndicator(
        color: brandBrown,
        onRefresh: _loadDashboardData,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Clean Greeting Header
              Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFF422A20), brandBrown],
                      ),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      firstInitial,
                      style: const TextStyle(
                        color: brandGold,
                        fontWeight: FontWeight.w800,
                        fontSize: 19,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Welcome back,',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white60 : Colors.black54,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          userName.toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1A1A1A),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isPro)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: brandGold.withValues(alpha: .18),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: brandGold.withValues(alpha: .7),
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.verified_rounded,
                            size: 14,
                            color: Color(0xFFD4A000),
                          ),
                          SizedBox(width: 4),
                          Text(
                            'PRO',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 11.5,
                              color: Color(0xFFD4A000),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),

              const SizedBox(height: 18),

              // Featured Rent Savings Hero Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF422A20), brandBrown, Color(0xFF7A5647)],
                  ),
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: brandBrown.withValues(alpha: isDark ? .32 : .2),
                      blurRadius: 18,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: const Icon(
                            Icons.savings_rounded,
                            color: brandGold,
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'RENT SAVINGS',
                                style: TextStyle(
                                  color: brandGold,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                ),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Save for Rent, Stress Less',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 18.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Keep your rent money separate, build your balance gradually, and auto-pay your landlord when it unlocks.',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 13.5,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: () => context.push('/rent-savings'),
                        style: FilledButton.styleFrom(
                          backgroundColor: brandGold,
                          foregroundColor: const Color(0xFF2B1B14),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                        label: const Text(
                          'Open Rent Savings',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14.5,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Quick Actions Row (Digital Leases & Support/Disputes)
              Row(
                children: [
                  Expanded(
                    child: _buildQuickActionTile(
                      context: context,
                      title: 'Digital Leases',
                      subtitle: 'View & sign',
                      icon: Icons.description_outlined,
                      accent: brandBrown,
                      cardSurface: cardSurface,
                      subtleBorder: subtleBorder,
                      isDark: isDark,
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const RentalLeasesScreen(isDealer: false),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildQuickActionTile(
                      context: context,
                      title: 'Rent Support',
                      subtitle: 'Issues & disputes',
                      icon: Icons.build_circle_outlined,
                      accent: Colors.orange.shade800,
                      cardSurface: cardSurface,
                      subtleBorder: subtleBorder,
                      isDark: isDark,
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const TenantRentSupportScreen(),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // Rental Snapshot Section
              const Text(
                'Rental Summary',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 10),

              LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 600;
                  final cards = [
                    _buildInfoCard(
                      context,
                      'Current Rental',
                      currentRental,
                      Icons.home_rounded,
                      brandBrown.withValues(alpha: isDark ? .22 : .1),
                      isDark ? brandGold : brandBrown,
                    ),
                    _buildInfoCard(
                      context,
                      'Next Due Date',
                      nextDueDate,
                      Icons.calendar_today_rounded,
                      Colors.orange.withValues(alpha: isDark ? .2 : .12),
                      Colors.orange.shade700,
                    ),
                    _buildInfoCard(
                      context,
                      'Last Payment',
                      lastPayment,
                      Icons.account_balance_wallet_rounded,
                      Colors.green.withValues(alpha: isDark ? .2 : .12),
                      Colors.green.shade700,
                    ),
                  ];

                  if (isWide) {
                    return Row(
                      children: [
                        for (int i = 0; i < cards.length; i++) ...[
                          if (i > 0) const SizedBox(width: 12),
                          Expanded(child: cards[i]),
                        ],
                      ],
                    );
                  }
                  return Column(
                    children: [
                      cards[0],
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: cards[1]),
                          const SizedBox(width: 10),
                          Expanded(child: cards[2]),
                        ],
                      ),
                    ],
                  );
                },
              ),

              if (!hasRental) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isDark
                        ? Colors.lightBlue.withValues(alpha: .1)
                        : const Color(0xFFEEF7FD),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Colors.lightBlue.withValues(
                        alpha: isDark ? .28 : .25,
                      ),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: isDark
                            ? Colors.lightBlueAccent
                            : const Color(0xFF0277BD),
                        size: 22,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'No Active Rental Linked',
                              style: TextStyle(
                                fontWeight: FontWeight.w800,
                                color: isDark
                                    ? Colors.lightBlueAccent
                                    : const Color(0xFF01579B),
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text.rich(
                              TextSpan(
                                text:
                                    'Ask your landlord to add you using your email: ',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.35,
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.blueGrey.shade800,
                                ),
                                children: [
                                  TextSpan(
                                    text: userEmail.toString(),
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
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
                ),
              ],

              const SizedBox(height: 18),

              // Services Section
              const Text(
                'Services',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 10),

              // HouseRent Shifts Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: const Color(0xFF171A1E),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .08),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: brandGold.withValues(alpha: .15),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.local_shipping_rounded,
                            color: brandGold,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'HouseRent Shifts',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Request a truck or van for moving, agree on a price, and track your shift live.',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => context.push('/moving'),
                            style: FilledButton.styleFrom(
                              backgroundColor: brandGold,
                              foregroundColor: const Color(0xFF14171A),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                            label: const Text(
                              'Book Shift',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => context.push('/moving/my-shifts'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: brandGold,
                              side: BorderSide(
                                color: brandGold.withValues(alpha: .65),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.receipt_long_rounded, size: 17),
                            label: const Text(
                              'My Shifts',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // House Hunt Chat Card (Clean Surface Style)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: cardSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: subtleBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(9),
                          decoration: BoxDecoration(
                            color: (isDark ? brandGold : brandBrown)
                                .withValues(alpha: .12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.forum_rounded,
                            color: isDark ? brandGold : brandBrown,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'House Hunt Chat',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Encrypted private messages with landlords and agents about your House Hunt posts.',
                      style: TextStyle(
                        color: isDark ? Colors.white60 : Colors.black54,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () {
                              final dash = context.findAncestorStateOfType<
                                  _TenantDashboardState>();
                              if (dash != null) {
                                dash._onItemTapped(5);
                              } else {
                                context.push('/tenant-hunt-chat');
                              }
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: isDark ? brandGold : brandBrown,
                              foregroundColor:
                                  isDark ? Colors.black87 : Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.forum_outlined, size: 17),
                            label: const Text(
                              'Messages',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => context.push('/tenant-requests'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: isDark ? brandGold : brandBrown,
                              side: BorderSide(
                                color: (isDark ? brandGold : brandBrown)
                                    .withValues(alpha: .45),
                              ),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.campaign_outlined, size: 17),
                            label: const Text(
                              'House Hunt',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 22),

              // Recent Payments Section
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Recent Payments',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      final state = context
                          .findAncestorStateOfType<_TenantDashboardState>();
                      if (state != null) {
                        state.setState(() {
                          state._selectedIndex = 2; // Payments tab index
                        });
                      }
                    },
                    style: TextButton.styleFrom(
                      foregroundColor: isDark ? brandGold : brandBrown,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    child: const Text(
                      'View History',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              if (_payments.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 28,
                  ),
                  decoration: BoxDecoration(
                    color: cardSurface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: subtleBorder),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.receipt_long_outlined,
                        size: 34,
                        color: isDark ? Colors.white38 : Colors.black26,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'No recent payments yet.',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                )
              else
                ..._payments.take(5).map((payment) {
                  final status =
                      (payment['status'] ?? 'pending').toString().toLowerCase();
                  final statusColor = status == 'approved' || status == 'completed'
                      ? Colors.green.shade700
                      : status == 'rejected' || status == 'failed'
                          ? Colors.red.shade600
                          : Colors.orange.shade700;
                  final created = payment['created_at']?.toString() ?? '';
                  final dateLabel = created.length >= 10
                      ? created.substring(0, 10)
                      : (created.isNotEmpty ? created : 'N/A');

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cardSurface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: subtleBorder),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: statusColor.withValues(
                              alpha: isDark ? .18 : .1,
                            ),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            payment['proof_file'] != null
                                ? Icons.description_rounded
                                : Icons.payments_outlined,
                            color: statusColor,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                (payment['month_year'] ?? 'Rent Payment')
                                    .toString(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Uploaded $dateLabel',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isDark
                                      ? Colors.white54
                                      : Colors.black54,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${payment['currency'] ?? 'ZMW'} ${payment['amount'] ?? '0.00'}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(
                                  alpha: isDark ? .2 : .1,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                status.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuickActionTile({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color accent,
    required Color cardSurface,
    required Color subtleBorder,
    required bool isDark,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: cardSurface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: subtleBorder),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? .2 : .1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildInfoCard(
    BuildContext context,
    String title,
    String value,
    IconData icon,
    Color bgColor,
    Color iconColor,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1B18) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: .08)
              : Colors.black.withValues(alpha: .06),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isDark ? Colors.white54 : Colors.black54,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TenantRentalsTab extends StatefulWidget {
  const _TenantRentalsTab();

  @override
  State<_TenantRentalsTab> createState() => _TenantRentalsTabState();
}

class _TenantRentalsTabState extends State<_TenantRentalsTab> {
  List<dynamic> _rentals = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadRentals();
  }

  Future<void> _loadRentals() async {
    try {
      final rentals = await ApiService.fetchMyRentals();
      if (mounted) {
        setState(() {
          _rentals = rentals;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_isLoading) {
      return const SkeletonTenantRentals();
    }

    if (_rentals.isEmpty) {
      return Container(
        color: isDark ? const Color(0xFF121212) : Colors.white,
        child: Center(
          child: Text(
            'You have no active rentals.',
            style: TextStyle(
              fontSize: 18,
              color: isDark ? Colors.white54 : Colors.black54,
            ),
          ),
        ),
      );
    }

    return Container(
      color: isDark ? const Color(0xFF121212) : Colors.white,
      child: ListView.builder(
        padding: const EdgeInsets.all(24.0),
        itemCount: _rentals.length,
        itemBuilder: (context, index) {
          final rentalRaw = _rentals[index];
          final rental = rentalRaw is Map
              ? Map<String, dynamic>.from(rentalRaw)
              : <String, dynamic>{};
          final latestPayment = rental['latest_payment'];

          final dueDate = _calculateNextDueDate(rental);
          final status =
              latestPayment != null && latestPayment['status'] == 'completed'
              ? 'Paid'
              : 'Due';

          return Card(
            elevation: 2,
            margin: const EdgeInsets.only(bottom: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        rental['title'] ?? 'Property Title',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: status == 'Paid'
                              ? (isDark
                                    ? Colors.green.withOpacity(0.2)
                                    : Colors.green.shade50)
                              : (isDark
                                    ? Colors.red.withOpacity(0.2)
                                    : Colors.red.shade50),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: status == 'Paid' ? Colors.green : Colors.red,
                          ),
                        ),
                        child: Text(
                          status,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: status == 'Paid' ? Colors.green : Colors.red,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.location_on,
                        size: 16,
                        color: isDark ? Colors.white54 : Colors.black54,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        rental['location'] ?? 'Location',
                        style: TextStyle(
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16.0),
                    child: Divider(),
                  ),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 16,
                    runSpacing: 16,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Monthly Rent',
                            style: TextStyle(
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'ZMW ${rental['rent_amount'] ?? rental['price'] ?? 0}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Next Due Date',
                            style: TextStyle(
                              color: isDark ? Colors.white54 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            dueDate,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ],
                      ),
                      ElevatedButton(
                        onPressed: status == 'Paid'
                            ? null
                            : () {
                                // Implement pay rent flow by switching to payments tab
                                final state = context
                                    .findAncestorStateOfType<
                                      _TenantDashboardState
                                    >();
                                if (state != null) {
                                  state.setState(() {
                                    state._selectedIndex =
                                        2; // Payments tab index
                                  });
                                }
                              },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: status == 'Paid'
                              ? Colors.grey
                              : const Color(0xFFFFC107),
                          foregroundColor: Colors.black87,
                        ),
                        child: Text(
                          status == 'Paid' ? 'Paid' : 'Pay Rent',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1E1E1E)
                          : Colors.grey.shade50,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.person,
                          color: isDark ? Colors.white54 : Colors.black54,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Landlord: ${rental['landlord_name'] ?? 'N/A'}',
                          style: TextStyle(
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.phone, color: Colors.blue),
                          onPressed: () {},
                          tooltip: 'Call Landlord',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TenantPaymentsTab extends StatefulWidget {
  const _TenantPaymentsTab();

  @override
  State<_TenantPaymentsTab> createState() => _TenantPaymentsTabState();
}

class _TenantPaymentsTabState extends State<_TenantPaymentsTab> {
  List<dynamic> _payments = [];
  List<dynamic> _premiumContacts = [];
  Map<String, dynamic>? _rentalInfo;
  bool _isLoading = true;
  String? _selectedProofImagePath;

  @override
  void initState() {
    super.initState();
    _loadPayments();
  }

  Future<void> _loadPayments() async {
    try {
      final data = await ApiService.fetchTenantDashboardData();

      // Fetch Premium Contact History directly from dashboard to avoid touching api_service heavily
      List<dynamic> premiumData = [];
      try {
        final profile = await ApiService.getProfile();
        final userId = profile['id']?.toString() ?? '';
        final response = await http.post(
          Uri.parse('https://houseforrent.site/api/tenant_contact_payment.php'),
          headers: {'Content-Type': 'application/x-www-form-urlencoded'},
          body: {'action': 'history', 'user_id': userId},
        );
        if (response.statusCode == 200) {
          final decoded = jsonDecode(response.body);
          if (decoded['status'] == 'success') {
            premiumData = decoded['data'] ?? [];
          }
        }
      } catch (pe) {
        // Suppressed premium contacts fetch error
      }

      if (mounted) {
        setState(() {
          _payments = data['payment_history'] ?? [];
          _premiumContacts = premiumData;
          _rentalInfo = data['rental_info'] is Map
              ? Map<String, dynamic>.from(data['rental_info'] as Map)
              : null;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _showMakePaymentDialog(BuildContext context) async {
    // Show a loading dialog while fetching rentals
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: CircularProgressIndicator(color: Color(0xFFFFC107)),
      ),
    );

    try {
      // Instead of relying solely on the specific backend 'rental_info' structure that might be failing,
      // let's fetch the user's active rentals directly to populate the form
      final data = await ApiService.fetchTenantDashboardData();
      final rentalInfo = data['rental_info'];
      final rentalsList = await ApiService.fetchMyRentals();

      if (!context.mounted) return;
      Navigator.pop(context); // Close loading dialog

      if (rentalsList.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No active rental found to make a payment for.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      // Use the first active rental for the form
      final activeRental = rentalsList.first;

      String selectedRentalId = activeRental['id']?.toString() ?? '';
      String amount =
          (activeRental['rent_amount'] ?? activeRental['price'] ?? '0')
              .toString();

      // Auto-calculate the next month for the default Month/Year value
      final now = DateTime.now();
      const monthNames = [
        'January',
        'February',
        'March',
        'April',
        'May',
        'June',
        'July',
        'August',
        'September',
        'October',
        'November',
        'December',
      ];
      int nextMonthIndex = now.day > 5 ? now.month : now.month - 1;
      int year = now.year;
      if (nextMonthIndex == 12) {
        nextMonthIndex = 0;
        year++;
      }
      String monthYear = '${monthNames[nextMonthIndex]} $year';

      String paymentMethod = 'Bank Transfer';

      // Generate a 16-digit reference number (e.g. 1774380755123456)
      String generateRef() {
        String timestamp = DateTime.now().millisecondsSinceEpoch
            .toString(); // 13 digits
        String random = (100 + (DateTime.now().microsecond % 900))
            .toString(); // 3 digits
        return timestamp + random;
      }

      String referenceNumber =
          (activeRental['payment_reference'] ??
                  rentalInfo?['payment_reference'] ??
                  '')
              .toString()
              .trim();
      if (referenceNumber.isEmpty) {
        referenceNumber = generateRef();
      }

      // Extract dealer payment details
      String dealerBankName = rentalInfo?['bank_name'] ?? 'Not provided';
      String dealerBankAccount = rentalInfo?['bank_account'] ?? 'Not provided';
      String dealerMobileMoney = rentalInfo?['dealer_phone'] ?? 'Not provided';

      _selectedProofImagePath = null;
      bool isSubmitting = false;

      showDialog(
        context: context,
        builder: (context) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return StatefulBuilder(
            builder: (context, setDialogState) {
              return Dialog(
                backgroundColor: isDark
                    ? const Color(0xFF2C2C2C)
                    : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Container(
                  width: 500,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF2C2C2C) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Make a Payment',
                              style: TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF1F2937),
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                Icons.close,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                              onPressed: () => Navigator.pop(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Rental Property',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: isDark
                                          ? Colors.white70
                                          : const Color(0xFF4B5563),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue:
                                        activeRental['title'] ??
                                        'Unknown Property',
                                    readOnly: true,
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                    decoration: InputDecoration(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 14,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: isDark
                                              ? Colors.white12
                                              : Colors.grey.shade300,
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: isDark
                                              ? Colors.white12
                                              : Colors.grey.shade300,
                                        ),
                                      ),
                                      filled: true,
                                      fillColor: isDark
                                          ? const Color(0xFF1E1E1E)
                                          : Colors.grey.shade100,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Reference No.',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: isDark
                                          ? Colors.white70
                                          : const Color(0xFF4B5563),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue: referenceNumber,
                                    readOnly: true,
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                    decoration: InputDecoration(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 14,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: isDark
                                              ? Colors.white12
                                              : Colors.grey.shade300,
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: isDark
                                              ? Colors.white12
                                              : Colors.grey.shade300,
                                        ),
                                      ),
                                      filled: true,
                                      fillColor: isDark
                                          ? const Color(0xFF1E1E1E)
                                          : Colors.grey.shade100,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Amount (ZMW)',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: isDark
                                          ? Colors.white70
                                          : const Color(0xFF4B5563),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue: amount,
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                    decoration: InputDecoration(
                                      prefixText: 'K ',
                                      prefixStyle: TextStyle(
                                        color: isDark
                                            ? Colors.white54
                                            : Colors.black54,
                                      ),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 14,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: isDark
                                              ? Colors.white12
                                              : Colors.grey.shade300,
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: isDark
                                              ? Colors.white12
                                              : Colors.grey.shade300,
                                        ),
                                      ),
                                      filled: true,
                                      fillColor: isDark
                                          ? const Color(0xFF1E1E1E)
                                          : Colors.white,
                                    ),
                                    keyboardType: TextInputType.number,
                                    onChanged: (val) => amount = val,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Month/Year',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF4B5563),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    initialValue: monthYear,
                                    decoration: InputDecoration(
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 14,
                                          ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: Colors.grey.shade300,
                                        ),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: Colors.grey.shade300,
                                        ),
                                      ),
                                    ),
                                    onChanged: (val) => monthYear = val,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Payment Method',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF4B5563),
                          ),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          value: paymentMethod,
                          decoration: InputDecoration(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(
                                color: Colors.grey.shade300,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(
                                color: Colors.grey.shade300,
                              ),
                            ),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'Bank Transfer',
                              child: Text('Bank Transfer'),
                            ),
                            DropdownMenuItem(
                              value: 'Mobile Money',
                              child: Text('Mobile Money'),
                            ),
                            DropdownMenuItem(
                              value: 'Cash',
                              child: Text('Cash'),
                            ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setDialogState(() {
                                paymentMethod = value;
                              });
                            }
                          },
                        ),
                        const SizedBox(height: 16),
                        // Show Dealer Payment Info based on selection
                        if (paymentMethod != 'Cash') ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.blue.shade50,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.blue.shade200),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Payment Instructions',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.blue,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                if (paymentMethod == 'Bank Transfer') ...[
                                  Text('Bank: $dealerBankName'),
                                  Text('Account: $dealerBankAccount'),
                                ] else if (paymentMethod == 'Mobile Money') ...[
                                  Text(
                                    'Mobile Money Number: $dealerMobileMoney',
                                  ),
                                ],
                                const SizedBox(height: 8),
                                const Text(
                                  'Please use the Reference No. above as your payment reference.',
                                  style: TextStyle(
                                    fontStyle: FontStyle.italic,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'Upload Proof of Payment (Image/PDF)',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF4B5563),
                            ),
                          ),
                          const SizedBox(height: 8),
                          InkWell(
                            onTap: () async {
                              FilePickerResult? result = await FilePicker
                                  .platform
                                  .pickFiles(
                                    type: FileType.custom,
                                    allowedExtensions: [
                                      'jpg',
                                      'jpeg',
                                      'png',
                                      'pdf',
                                    ],
                                  );
                              if (result != null) {
                                setDialogState(() {
                                  _selectedProofImagePath =
                                      result.files.single.path;
                                });
                              }
                            },
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: Colors.grey.shade400,
                                  style: BorderStyle.solid,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.grey.shade50,
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.upload_file,
                                    color: Colors.blue.shade400,
                                    size: 32,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    _selectedProofImagePath != null
                                        ? _selectedProofImagePath!
                                              .split('\\')
                                              .last
                                              .split('/')
                                              .last
                                        : 'Tap to select file',
                                    style: TextStyle(
                                      color: _selectedProofImagePath != null
                                          ? Colors.green
                                          : Colors.black54,
                                    ),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 32),
                        ] else ...[
                          const SizedBox(height: 16),
                        ],
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton(
                            onPressed: isSubmitting
                                ? null
                                : () async {
                                    if (paymentMethod != 'Cash' &&
                                        _selectedProofImagePath == null) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                            'Please upload a proof of payment',
                                          ),
                                        ),
                                      );
                                      return;
                                    }

                                    setDialogState(() => isSubmitting = true);
                                    try {
                                      final res =
                                          await ApiService.uploadTenantProof(
                                            selectedRentalId,
                                            monthYear,
                                            amount,
                                            paymentMethod,
                                            referenceNumber,
                                            _selectedProofImagePath,
                                          );
                                      if (context.mounted) {
                                        Navigator.pop(context);
                                        if (res['status'] == 'success') {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Payment submitted successfully!',
                                              ),
                                              backgroundColor: Colors.green,
                                            ),
                                          );
                                          _loadPayments();
                                        } else {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                res['message'] ??
                                                    'Failed to submit payment',
                                              ),
                                              backgroundColor: Colors.red,
                                            ),
                                          );
                                        }
                                      }
                                    } catch (e) {
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              AppError.userMessage(
                                                e,
                                                fallback:
                                                    'Unable to submit payment right now.',
                                              ),
                                            ),
                                            backgroundColor: Colors.red,
                                          ),
                                        );
                                        setDialogState(
                                          () => isSubmitting = false,
                                        );
                                      }
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF5A3D31),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: isSubmitting
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text(
                                    'Submit Payment',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
        },
      );
    } catch (e) {
      if (!context.mounted) return;
      Navigator.pop(context); // Close loading dialog
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(
              e,
              fallback: 'Unable to load rental information.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const SkeletonTenantTable();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final secondaryTextColor = colors.onSurfaceVariant;
    final bankPaymentId = (_rentalInfo?['payment_reference'] ?? '')
        .toString()
        .trim();

    final scaffoldBg = isDark ? const Color(0xFF0F1117) : Colors.white;
    final cardSurface = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final subtleBorder = isDark
        ? Colors.white.withValues(alpha: .08)
        : Colors.black.withValues(alpha: .06);
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);

    return Container(
      color: scaffoldBg,
      child: RefreshIndicator(
        color: brandBrown,
        onRefresh: _loadPayments,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
          children: [
            // Header
            const Text(
              'Payment History',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Track your rent payments, upload proof, or open a support case.',
              style: TextStyle(color: secondaryTextColor, fontSize: 13),
            ),
            const SizedBox(height: 16),

            // Primary Action Buttons Row
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: FilledButton.icon(
                    onPressed: () => _showMakePaymentDialog(context),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text(
                      'Make Payment',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: isDark ? brandGold : brandBrown,
                      foregroundColor: isDark ? Colors.black87 : Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const TenantRentSupportScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.support_agent_rounded, size: 18),
                    label: const Text(
                      'Help',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: cardSurface,
                      foregroundColor: isDark ? brandGold : brandBrown,
                      side: BorderSide(
                        color: (isDark ? brandGold : brandBrown)
                            .withValues(alpha: .4),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // Bank Payment ID Card
            if (bankPaymentId.isNotEmpty) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: cardSurface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: (isDark ? brandGold : brandBrown)
                        .withValues(alpha: .28),
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (isDark ? brandGold : brandBrown)
                            .withValues(alpha: isDark ? .16 : .1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.account_balance_rounded,
                        color: isDark ? brandGold : brandBrown,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'BANK PAYMENT ID',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                          const SizedBox(height: 3),
                          SelectableText(
                            bankPaymentId,
                            style: const TextStyle(
                              fontSize: 17.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Use as your bank transfer reference.',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: bankPaymentId));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Bank payment ID copied.'),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text(
                        'Copy',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: isDark ? brandGold : brandBrown,
                        backgroundColor: (isDark ? brandGold : brandBrown)
                            .withValues(alpha: .1),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],

            // Premium Contact Access Section
            if (_premiumContacts.isNotEmpty) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Tenant Pro Access',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: brandGold.withValues(alpha: .18),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${_premiumContacts.length}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFD4A000),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              ..._premiumContacts.map((premium) {
                final status =
                    (premium['status'] ?? 'pending').toString().toLowerCase();
                final statusColor = (status == 'active' ||
                        status == 'successful' ||
                        status == 'approved' ||
                        status == 'completed')
                    ? Colors.green.shade700
                    : status == 'failed'
                        ? Colors.red.shade600
                        : Colors.orange.shade700;
                final created = premium['created_at']?.toString() ?? '';
                final dateText = created.length >= 10
                    ? created.substring(0, 10)
                    : (created.isNotEmpty ? created : 'N/A');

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
                          color: Colors.amber.withValues(
                            alpha: isDark ? .18 : .14,
                          ),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.star_rounded,
                          color: Color(0xFFD4A000),
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Tenant Pro Subscription',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${premium['payment_type'] ?? 'Payment'}${premium['operator'] != null ? ' (${premium['operator']})' : ''} • $dateText',
                              style: TextStyle(
                                color: secondaryTextColor,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            'ZMW ${premium['amount_paid'] ?? '5.00'}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(
                                alpha: isDark ? .2 : .1,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              status.toUpperCase(),
                              style: TextStyle(
                                color: statusColor,
                                fontWeight: FontWeight.w800,
                                fontSize: 9.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 18),
            ],

            // Rent Payments Section
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Rent Payments',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                if (_payments.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: (isDark ? brandGold : brandBrown)
                          .withValues(alpha: .1),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${_payments.length} ${_payments.length == 1 ? 'record' : 'records'}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isDark ? brandGold : brandBrown,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),

            if (_payments.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 34,
                ),
                decoration: BoxDecoration(
                  color: cardSurface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: subtleBorder),
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(15),
                      decoration: BoxDecoration(
                        color: (isDark ? brandGold : brandBrown)
                            .withValues(alpha: .1),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.receipt_long_rounded,
                        size: 34,
                        color: isDark ? brandGold : brandBrown,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'No rent payments yet',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Tap Make Payment above to pay rent or upload your proof of payment.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: secondaryTextColor,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              )
            else
              ..._payments.map((payment) {
                final status =
                    (payment['status'] ?? 'pending').toString().toLowerCase();
                final statusColor =
                    status == 'approved' || status == 'completed'
                        ? Colors.green.shade700
                        : status == 'rejected' || status == 'failed'
                            ? Colors.red.shade600
                            : Colors.orange.shade700;
                final created = payment['created_at']?.toString() ?? '';
                final dateText = created.length >= 10
                    ? created.substring(0, 10)
                    : (created.isNotEmpty ? created : 'N/A');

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
                          color: statusColor.withValues(
                            alpha: isDark ? .18 : .1,
                          ),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(
                          Icons.receipt_long_rounded,
                          color: statusColor,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (payment['property_title'] ?? 'Property Rent')
                                  .toString(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${payment['month_year'] ?? 'N/A'} • ${payment['payment_method'] ?? 'Payment'}',
                              style: TextStyle(
                                color: secondaryTextColor,
                                fontSize: 12.5,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Date: $dateText',
                              style: TextStyle(
                                color: secondaryTextColor,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${payment['currency'] ?? 'ZMW'} ${payment['amount'] ?? '0.00'}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withValues(
                                alpha: isDark ? .2 : .1,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              status.toUpperCase(),
                              style: TextStyle(
                                color: statusColor,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _TenantSavedTab extends StatefulWidget {
  const _TenantSavedTab();

  @override
  State<_TenantSavedTab> createState() => _TenantSavedTabState();
}

class _TenantSavedTabState extends State<_TenantSavedTab> {
  List<dynamic> _saved = [];
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    try {
      final saved = await ApiService.fetchFavorites();
      if (mounted) {
        setState(() {
          _saved = saved;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = AppError.userMessage(
            e,
            fallback: 'Unable to load saved properties.',
          );
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const SkeletonTenantRentals();
    }

    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Saved Properties',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Your favorite listings.',
                      style: TextStyle(
                        fontSize: 14,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                ElevatedButton.icon(
                  onPressed: () {
                    context.go('/home');
                  },
                  icon: const Icon(Icons.search, size: 18),
                  label: const Text(
                    'Browse More',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFFC107),
                    foregroundColor: Colors.black87,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    elevation: 0,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            if (_errorMessage != null)
              Expanded(
                child: Center(
                  child: Text(
                    _errorMessage!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              )
            else if (_saved.isEmpty)
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardColor,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.05),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                    border: Border.all(
                      color: isDark ? Colors.white12 : Colors.grey.shade100,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.favorite_border,
                        size: 64,
                        color: Colors.grey.shade400,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'No saved properties yet',
                        style: TextStyle(
                          fontSize: 20,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Start browsing and save properties you like!',
                        style: TextStyle(
                          color: colors.onSurfaceVariant.withValues(alpha: .8),
                        ),
                      ),
                      const SizedBox(height: 24),
                      ElevatedButton(
                        onPressed: () {
                          context.go('/home');
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFFC107),
                          foregroundColor: Colors.black87,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          elevation: 0,
                        ),
                        child: const Text(
                          'Browse Properties',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: GridView.builder(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: MediaQuery.of(context).size.width > 800
                        ? 4
                        : (MediaQuery.of(context).size.width > 500 ? 3 : 2),
                    childAspectRatio: MediaQuery.of(context).size.width < 400
                        ? 0.52
                        : 0.60, // Further reduced aspect ratio to fix bottom overflow completely
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  itemCount: _saved.length,
                  itemBuilder: (context, index) {
                    // Map the API output to the format PropertyCard expects
                    final property = Map<String, dynamic>.from(_saved[index]);

                    // Convert formatted URL strings back into a list format if needed for PropertyCard fallback
                    // But since PropertyCard now correctly parses `main_image` directly, we don't need to do much!
                    if (property['main_image'] != null) {
                      // Clean up any literal backticks if they exist
                      String mainImg = property['main_image'].toString().trim();
                      property['main_image'] = mainImg.replaceAll('`', '');
                    }

                    return PropertyCard(
                      property: property,
                      isFeatured: property['is_featured']?.toString() == '1',
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TenantProfileTab extends StatefulWidget {
  const _TenantProfileTab();

  @override
  State<_TenantProfileTab> createState() => _TenantProfileTabState();
}

class _TenantProfileTabState extends State<_TenantProfileTab> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _phoneController = TextEditingController();

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isPro = false;
  bool _twoFactorEnabled = false;
  bool _twoFactorBusy = false;
  String _twoFactorEmailMasked = '';
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _fetchProfile();
  }

  Future<void> _fetchProfile() async {
    try {
      final data = await ApiService.getProfile();

      bool isPro = data['is_pro'] == true;
      try {
        final userId = data['id']?.toString() ?? '';

        if (userId.isNotEmpty) {
          final response = await http.post(
            Uri.parse(
              'https://houseforrent.site/api/tenant_contact_payment.php',
            ),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {'action': 'get_status', 'user_id': userId},
          );
          if (response.statusCode == 200) {
            final decoded = jsonDecode(response.body);
            if (decoded['status'] == 'success' && decoded['has_paid'] == true) {
              isPro = true;
            }
          }
        }
      } catch (pe) {
        // Suppress
      }

      bool twoFactorEnabled = _twoFactorEnabled;
      String twoFactorEmailMasked = _twoFactorEmailMasked;
      try {
        final tfa = await ApiService.getTwoFactorStatus();
        twoFactorEnabled = tfa['enabled'] == true;
        twoFactorEmailMasked = (tfa['email_masked'] ?? '').toString();
      } catch (_) {
        // Keep defaults if 2FA endpoint is not yet uploaded or offline.
      }

      if (mounted) {
        setState(() {
          _nameController.text = data['name']?.toString() ?? '';
          _emailController.text = data['email']?.toString() ?? '';
          _phoneController.text = data['phone']?.toString() ?? '';
          _isPro = isPro;
          _twoFactorEnabled = twoFactorEnabled;
          _twoFactorEmailMasked = twoFactorEmailMasked;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = AppError.userMessage(
            e,
            fallback: 'Unable to load profile details.',
          );
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _saveProfile() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSaving = true;
    });

    try {
      await ApiService.updateProfile(
        _nameController.text,
        _phoneController.text,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Profile updated successfully!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppError.userMessage(e, fallback: 'Failed to update profile.'),
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _toggleTwoFactor(bool enable) async {
    if (_twoFactorBusy) return;
    setState(() => _twoFactorBusy = true);
    try {
      final res = await ApiService.requestTwoFactorChange(enable: enable);
      if (!mounted) return;
      final masked = (res['email_masked'] ?? _twoFactorEmailMasked).toString();
      if (masked.isNotEmpty) {
        setState(() => _twoFactorEmailMasked = masked);
      }
      setState(() => _twoFactorBusy = false);
      await _showTwoFactorConfirmSheet(enable: enable, emailMasked: masked);
    } catch (e) {
      if (!mounted) return;
      setState(() => _twoFactorBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: AppError.networkErrorMessage),
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _showTwoFactorConfirmSheet({
    required bool enable,
    required String emailMasked,
  }) async {
    final targetEmail =
        emailMasked.isNotEmpty ? emailMasked : _emailController.text.trim();

    final res = await TwoFactorOtpSheet.show<Map<String, dynamic>>(
      context: context,
      title: enable ? 'Enable Two-Factor Auth' : 'Turn Off Two-Factor Auth',
      subtitle: 'Enter the 6-digit security code we sent to your email',
      emailBadge: targetEmail,
      confirmLabel: enable ? 'Confirm & Enable 2FA' : 'Confirm & Turn Off',
      accentColor: enable ? const Color(0xFF5A3D31) : Colors.orange.shade800,
      icon: enable ? Icons.verified_user_rounded : Icons.shield_outlined,
      onConfirm: (code) => ApiService.confirmTwoFactorChange(
        enable: enable,
        code: code,
      ),
    );

    if (res != null && mounted) {
      setState(() {
        _twoFactorEnabled = res['enabled'] == true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ??
                (enable
                    ? 'Two-Factor Authentication enabled.'
                    : 'Two-Factor Authentication turned off.'),
          ),
          backgroundColor: enable ? Colors.green : Colors.orange,
        ),
      );
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const SkeletonProfile();
    }

    if (_errorMessage != null) {
      return Center(
        child: Text(_errorMessage!, style: const TextStyle(color: Colors.red)),
      );
    }

    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final scaffoldBg = isDark ? const Color(0xFF0F1117) : Colors.white;
    final cardSurface = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final subtleBorder = isDark
        ? Colors.white.withValues(alpha: .08)
        : Colors.black.withValues(alpha: .06);
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final displayName = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : 'Tenant';
    final initial = displayName.substring(0, 1).toUpperCase();

    return Container(
      color: scaffoldBg,
      child: RefreshIndicator(
        color: brandBrown,
        onRefresh: _fetchProfile,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Profile Hero Header Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFF422A20),
                            brandBrown,
                            Color(0xFF7A5647),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: brandBrown.withValues(
                              alpha: isDark ? .32 : .2,
                            ),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: .16),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: brandGold.withValues(alpha: .75),
                                width: 2,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              initial,
                              style: const TextStyle(
                                color: brandGold,
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _emailController.text.trim(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _isPro
                                        ? brandGold.withValues(alpha: .22)
                                        : Colors.white.withValues(alpha: .14),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: _isPro
                                          ? brandGold
                                          : Colors.white24,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        _isPro
                                            ? Icons.verified_rounded
                                            : Icons.person_outline_rounded,
                                        size: 13,
                                        color: _isPro
                                            ? brandGold
                                            : Colors.white70,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        _isPro
                                            ? 'TENANT PRO'
                                            : 'STANDARD ACCOUNT',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.5,
                                          color: _isPro
                                              ? brandGold
                                              : Colors.white,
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
                    ),

                    const SizedBox(height: 18),

                    // Account Details Form Card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: cardSurface,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: subtleBorder),
                        boxShadow: isDark
                            ? null
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.03),
                                  blurRadius: 14,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: brandBrown.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  Icons.badge_outlined,
                                  size: 20,
                                  color: isDark ? brandGold : brandBrown,
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Account Details',
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text(
                                      'Your personal contact information',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isDark
                                            ? Colors.white60
                                            : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Full Name',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white70 : Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 7),
                          TextFormField(
                            controller: _nameController,
                            textCapitalization: TextCapitalization.words,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Enter your full name',
                              hintStyle: TextStyle(
                                fontWeight: FontWeight.w400,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                              prefixIcon: Icon(
                                Icons.person_outline_rounded,
                                size: 20,
                                color: isDark ? brandGold : brandBrown,
                              ),
                              filled: true,
                              fillColor: isDark
                                  ? Colors.white.withValues(alpha: 0.05)
                                  : const Color(0xFFF8F6F3),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: subtleBorder),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: isDark ? brandGold : brandBrown,
                                  width: 1.6,
                                ),
                              ),
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: Colors.redAccent,
                                ),
                              ),
                              focusedErrorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: Colors.redAccent,
                                  width: 1.6,
                                ),
                              ),
                            ),
                            validator: (value) => value == null || value.isEmpty
                                ? 'Please enter your name'
                                : null,
                          ),
                          const SizedBox(height: 15),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Email Address',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color:
                                      isDark ? Colors.white70 : Colors.black87,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.green.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.verified_rounded,
                                      size: 12,
                                      color: Colors.green,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'Verified',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.green.shade700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 7),
                          TextFormField(
                            controller: _emailController,
                            readOnly: true,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                            decoration: InputDecoration(
                              prefixIcon: Icon(
                                Icons.mail_outline_rounded,
                                size: 20,
                                color: isDark ? Colors.white54 : Colors.black45,
                              ),
                              suffixIcon: Icon(
                                Icons.lock_outline_rounded,
                                size: 17,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                              filled: true,
                              fillColor: isDark
                                  ? Colors.white.withValues(alpha: 0.03)
                                  : const Color(0xFFF2EFEA),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: subtleBorder),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: subtleBorder),
                              ),
                            ),
                          ),
                          const SizedBox(height: 15),
                          Text(
                            'Phone Number',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white70 : Colors.black87,
                            ),
                          ),
                          const SizedBox(height: 7),
                          TextFormField(
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                            ),
                            decoration: InputDecoration(
                              hintText: 'e.g. 0971234567',
                              hintStyle: TextStyle(
                                fontWeight: FontWeight.w400,
                                color: isDark ? Colors.white38 : Colors.black38,
                              ),
                              prefixIcon: Icon(
                                Icons.phone_outlined,
                                size: 20,
                                color: isDark ? brandGold : brandBrown,
                              ),
                              filled: true,
                              fillColor: isDark
                                  ? Colors.white.withValues(alpha: 0.05)
                                  : const Color(0xFFF8F6F3),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 14,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(color: subtleBorder),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide(
                                  color: isDark ? brandGold : brandBrown,
                                  width: 1.6,
                                ),
                              ),
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: Colors.redAccent,
                                ),
                              ),
                              focusedErrorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: const BorderSide(
                                  color: Colors.redAccent,
                                  width: 1.6,
                                ),
                              ),
                            ),
                            validator: (value) => value == null || value.isEmpty
                                ? 'Please enter your phone number'
                                : null,
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _isSaving ? null : _saveProfile,
                              icon: _isSaving
                                  ? SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: isDark
                                            ? Colors.black87
                                            : Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.check_rounded, size: 19),
                              label: Text(
                                _isSaving ? 'Saving…' : 'Save Changes',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    isDark ? brandGold : brandBrown,
                                foregroundColor:
                                    isDark ? Colors.black87 : Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 15,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Account Security — Two-Factor Authentication (2FA) Card
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: cardSurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _twoFactorEnabled
                              ? Colors.green.withValues(alpha: 0.35)
                              : subtleBorder,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: (_twoFactorEnabled
                                          ? Colors.green
                                          : brandBrown)
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  _twoFactorEnabled
                                      ? Icons.verified_user_rounded
                                      : Icons.security_rounded,
                                  color: _twoFactorEnabled
                                      ? Colors.green
                                      : (isDark ? brandGold : brandBrown),
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Two-Factor Auth (2FA)',
                                      style: TextStyle(
                                        fontSize: 15.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _twoFactorEnabled
                                          ? 'Bank-level login protection is active'
                                          : 'Add a 6-digit email code on sign-in',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: isDark
                                            ? Colors.white60
                                            : Colors.black54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: _twoFactorEnabled
                                      ? Colors.green.withValues(alpha: 0.15)
                                      : Colors.grey.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  _twoFactorEnabled ? 'Protected' : 'Off',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: _twoFactorEnabled
                                        ? Colors.green.shade700
                                        : (isDark
                                            ? Colors.white70
                                            : Colors.black54),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'When enabled, signing in requires both your password and a one-time 6-digit code sent to your email. Even if someone learns your password, they cannot access your account or Rent Savings.',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.45,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 14),
                          SizedBox(
                            width: double.infinity,
                            child: _twoFactorEnabled
                                ? OutlinedButton.icon(
                                    onPressed: _twoFactorBusy
                                        ? null
                                        : () => _toggleTwoFactor(false),
                                    icon: _twoFactorBusy
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.lock_open_rounded,
                                            size: 18,
                                          ),
                                    label: Text(
                                      _twoFactorBusy
                                          ? 'Sending code…'
                                          : 'Turn Off Two-Factor Auth',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.orange.shade800,
                                      side: BorderSide(
                                        color: Colors.orange.withValues(
                                          alpha: 0.5,
                                        ),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 13,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                  )
                                : FilledButton.icon(
                                    onPressed: _twoFactorBusy
                                        ? null
                                        : () => _toggleTwoFactor(true),
                                    icon: _twoFactorBusy
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.verified_user_rounded,
                                            size: 18,
                                          ),
                                    label: Text(
                                      _twoFactorBusy
                                          ? 'Sending code…'
                                          : 'Enable Two-Factor Auth',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.green.shade700,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 13,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                  ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Change Password (OTP-Protected) Card
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: cardSurface,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: subtleBorder),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: brandBrown.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.lock_reset_rounded,
                              color: isDark ? brandGold : brandBrown,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Password Security',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Update your password with 6-digit email OTP',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? Colors.white60
                                        : Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed: () async {
                              final updated = await ChangePasswordSheet.show(
                                context,
                              );
                              if (updated && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Your password has been updated securely.',
                                    ),
                                    backgroundColor: Colors.green,
                                  ),
                                );
                              }
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: isDark ? brandGold : brandBrown,
                              foregroundColor:
                                  isDark ? Colors.black87 : Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text(
                              'Change',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

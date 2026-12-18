import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/session_storage.dart';

import '../services/api_service.dart';
import '../utils/app_error.dart';
import '../widgets/app_logo.dart';
import '../widgets/nav_badges.dart';

class PublicNotificationsScreen extends StatefulWidget {
  const PublicNotificationsScreen({super.key});

  @override
  State<PublicNotificationsScreen> createState() =>
      _PublicNotificationsScreenState();
}

class _PublicNotificationsScreenState extends State<PublicNotificationsScreen> {
  bool _isLoggedIn = false;
  bool _isCheckingAuth = true;
  String _userRole = 'tenant';
  int _houseHuntBadgeCount = 0;

  List<dynamic> _notifications = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _checkAuthAndLoad();
    _loadHouseHuntBadge();
  }

  Future<void> _loadHouseHuntBadge() async {
    final count = await ApiService.fetchTenantRequestsCount();
    if (!mounted) return;
    setState(() => _houseHuntBadgeCount = count);
  }

  Future<void> _checkAuthAndLoad() async {
    final prefs = await SharedPreferences.getInstance();
    final token = (await SessionStorage.getToken()).trim();
    final loggedIn = token.isNotEmpty;
    final role = (prefs.getString('role') ?? 'tenant').trim();

    if (!mounted) return;
    setState(() {
      _isLoggedIn = loggedIn;
      _userRole = role.isEmpty ? 'tenant' : role;
      _isCheckingAuth = false;
    });

    if (loggedIn) {
      await _loadNotifications();
    }
  }

  Future<void> _loadNotifications() async {
    if (!_isLoggedIn) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final data = await ApiService.fetchNotifications();
      if (!mounted) return;
      setState(() {
        _notifications = data;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = AppError.userMessage(
          e,
          fallback: 'Unable to load notifications.',
        );
      });
    }
  }

  Future<void> _markAllRead() async {
    try {
      await ApiService.markAllNotificationsRead();
      if (!mounted) return;
      setState(() {
        for (var n in _notifications) {
          n['is_read'] = 1;
        }
      });
    } catch (_) {}
  }

  Future<void> _markRead(dynamic notif) async {
    if (notif['is_read'] == 1) return;
    try {
      await ApiService.markNotificationRead(notif['id'].toString());
      if (!mounted) return;
      setState(() => notif['is_read'] = 1);
    } catch (_) {}
  }

  Color _typeColor(String type) {
    switch (type) {
      case 'success':
        return const Color(0xFF22C55E);
      case 'warning':
        return const Color(0xFFF59E0B);
      case 'danger':
        return const Color(0xFFEF4444);
      default:
        return const Color(0xFF0EA5E9);
    }
  }

  IconData _typeIcon(String type) {
    switch (type) {
      case 'success':
        return Icons.check_circle_outline;
      case 'warning':
        return Icons.warning_amber_outlined;
      case 'danger':
        return Icons.error_outline;
      default:
        return Icons.info_outline;
    }
  }

  String _formatDate(String raw) {
    try {
      final dt = DateTime.parse(raw).toLocal();
      final now = DateTime.now();
      final diff = now.difference(dt);
      if (diff.inMinutes < 1) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
      if (diff.inHours < 24) return '${diff.inHours}h ago';
      if (diff.inDays < 7) return '${diff.inDays}d ago';
      return '${dt.day}/${dt.month}/${dt.year}';
    } catch (_) {
      return raw.length > 10 ? raw.substring(0, 10) : raw;
    }
  }

  void _onBottomTapped(int index) {
    if (index == 0) {
      context.go('/home');
      return;
    }
    if (index == 1) {
      if (!_isLoggedIn) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please login to view saved properties'),
          ),
        );
        context.go('/login');
        return;
      }
      if (_userRole == 'dealer') {
        context.go('/dealer-dashboard');
      } else {
        context.go('/tenant-dashboard', extra: {'tab': 4});
      }
      return;
    }
    if (index == 2) {
      context.go('/tenant-requests');
      return;
    }
    if (index == 3) return; // Alerts — current
    if (!_isLoggedIn) {
      context.go('/login');
      return;
    }
    if (_userRole == 'dealer') {
      context.go('/dealer-dashboard');
    } else {
      context.go('/tenant-dashboard', extra: {'tab': 4});
    }
  }

  BottomNavigationBar _buildBottomBar() {
    final unreadCount = _notifications.where((n) => n['is_read'] == 0).length;
    return BottomNavigationBar(
      currentIndex: 3,
      type: BottomNavigationBarType.fixed,
      elevation: 16,
      onTap: _onBottomTapped,
      items: [
        const BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
        const BottomNavigationBarItem(
          icon: Icon(Icons.favorite_border),
          activeIcon: Icon(Icons.favorite),
          label: 'Saved',
        ),
        BottomNavigationBarItem(
          icon: NavBadgeIcon(
            icon: Icons.campaign_outlined,
            activeIcon: Icons.campaign,
            active: false,
            count: _houseHuntBadgeCount,
          ),
          activeIcon: NavBadgeIcon(
            icon: Icons.campaign_outlined,
            activeIcon: Icons.campaign,
            active: true,
            count: _houseHuntBadgeCount,
          ),
          label: 'House Request',
        ),
        BottomNavigationBarItem(
          icon: NavBadgeIcon(
            icon: Icons.notifications_none,
            activeIcon: Icons.notifications,
            active: false,
            count: unreadCount,
          ),
          activeIcon: NavBadgeIcon(
            icon: Icons.notifications_none,
            activeIcon: Icons.notifications,
            active: true,
            count: unreadCount,
          ),
          label: 'Alerts',
        ),
        const BottomNavigationBarItem(
          icon: Icon(Icons.person_outline),
          activeIcon: Icon(Icons.person),
          label: 'Profile',
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final unreadCount = _notifications.where((n) => n['is_read'] == 0).length;

    if (_isCheckingAuth) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (!_isLoggedIn) {
      return Scaffold(
        backgroundColor: const Color(0xFFF6F5F2),
        appBar: AppBar(
          backgroundColor: const Color(0xFF5A3D31),
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: false,
          title: const AppBrand(textColor: Colors.white, logoSize: 30, fontSize: 17),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20, color: Colors.white),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/home');
              }
            },
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxWidth: 380),
              padding: const EdgeInsets.all(26),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFEAE5E0)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.05),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFC107).withOpacity(0.18),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.notifications_active_rounded,
                      size: 34,
                      color: Color(0xFF5A3D31),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Sign in to view your alerts',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1E1A18),
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Get instant property updates, landlord replies, and rent savings notices in one place.',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: Color(0xFF6B6560),
                      height: 1.4,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () => context.go('/login'),
                      icon: const Icon(Icons.login_rounded, size: 18),
                      label: const Text(
                        'Sign In',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF5A3D31),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        bottomNavigationBar: _buildBottomBar(),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF6F5F2),
      appBar: AppBar(
        backgroundColor: const Color(0xFF5A3D31),
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        title: const AppBrand(textColor: Colors.white, logoSize: 30, fontSize: 17),
        actions: [
          if (unreadCount > 0)
            TextButton(
              onPressed: _markAllRead,
              child: const Text(
                'Read all',
                style: TextStyle(
                  color: Color(0xFFFFC107),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white),
            onPressed: _loadNotifications,
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFFFFC107)),
            )
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.cloud_off, size: 64, color: Colors.grey),
                    const SizedBox(height: 16),
                    const Text(
                      'Could not load notifications',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.black54,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: _loadNotifications,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFFFC107),
                        foregroundColor: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : _notifications.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.notifications_none,
                    size: 80,
                    color: Colors.grey.shade300,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No notifications yet',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade500,
                    ),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _loadNotifications,
              child: ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: _notifications.length,
                itemBuilder: (context, index) {
                  final notif = _notifications[index];
                  final isRead = notif['is_read'] == 1;
                  final type = (notif['type'] ?? 'info').toString();
                  final color = _typeColor(type);
                  final icon = _typeIcon(type);
                  final title = (notif['title'] ?? 'Notification').toString();
                  final message = (notif['message'] ?? '').toString();
                  final date = _formatDate(
                    (notif['created_at'] ?? '').toString(),
                  );

                  return GestureDetector(
                    onTap: () => _markRead(notif),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: isRead
                              ? Colors.grey.shade200
                              : color.withOpacity(0.35),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.04),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: color.withOpacity(0.12),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(icon, color: color),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  style: TextStyle(
                                    fontWeight: isRead
                                        ? FontWeight.w600
                                        : FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  message,
                                  style: const TextStyle(
                                    color: Colors.black87,
                                    height: 1.35,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  date,
                                  style: const TextStyle(
                                    color: Colors.black54,
                                    fontSize: 12,
                                  ),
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
            ),
      bottomNavigationBar: _buildBottomBar(),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import '../utils/app_error.dart';
import '../widgets/app_logo.dart';
import '../widgets/nav_badges.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key, this.embedded = false});

  /// When true (dashboard tab), parent already has top/bottom chrome.
  final bool embedded;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  static const _blue = Color(0xFF0084FF);
  static const _yellow = Color(0xFFFFC107);
  static const _brown = Color(0xFF5A3D31);
  static const _brownDark = Color(0xFF422A20);

  List<dynamic> _notifications = [];
  bool _isLoading = true;
  String? _error;
  String _userRole = 'tenant';
  int _houseHuntBadgeCount = 0;
  String _filter = 'all'; // 'all' | 'unread' | 'replies'

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final prefs = await SharedPreferences.getInstance();
    _userRole = (prefs.getString('role') ?? 'tenant').toLowerCase().trim();
    if (_userRole == 'user') _userRole = 'tenant';
    _loadNotifications();
    if (!widget.embedded) {
      final count = await ApiService.fetchTenantRequestsCount();
      if (mounted) setState(() => _houseHuntBadgeCount = count);
    }
  }

  Future<void> _loadNotifications() async {
    try {
      setState(() {
        _isLoading = true;
        _error = null;
      });
      final data = await ApiService.fetchNotifications();
      if (mounted) {
        setState(() {
          _notifications = data;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error = AppError.userMessage(
            e,
            fallback: 'Unable to load notifications.',
          );
        });
      }
    }
  }

  Future<void> _markAllRead() async {
    try {
      await ApiService.markAllNotificationsRead();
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
      setState(() => notif['is_read'] = 1);
    } catch (_) {}
  }

  Future<void> _openNotification(dynamic notif) async {
    await _markRead(notif);
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _NotificationCommentsSheet(
        notification: Map<String, dynamic>.from(notif as Map),
        onCommentCountChanged: (count) {
          setState(() => notif['comment_count'] = count);
        },
      ),
    );
  }

  Color _typeColor(String type) {
    switch (type) {
      case 'success':
        return const Color(0xFF31A24C);
      case 'warning':
        return const Color(0xFFF7B928);
      case 'danger':
        return const Color(0xFFFA383E);
      default:
        return _blue;
    }
  }

  IconData _typeIcon(String type) {
    switch (type) {
      case 'success':
        return Icons.check_circle;
      case 'warning':
        return Icons.warning_rounded;
      case 'danger':
        return Icons.error_rounded;
      default:
        return Icons.campaign_rounded;
    }
  }

  String _formatDate(String raw) {
    try {
      final dt = DateTime.parse(raw).toLocal();
      final now = DateTime.now();
      final diff = now.difference(dt);
      if (diff.inMinutes < 1) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m';
      if (diff.inHours < 24) return '${diff.inHours}h';
      if (diff.inDays < 7) return '${diff.inDays}d';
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
      if (_userRole == 'dealer' ||
          _userRole == 'agent' ||
          _userRole == 'company') {
        context.go('/dealer-dashboard');
      } else {
        context.go('/tenant-dashboard', extra: {'tab': 3});
      }
      return;
    }
    if (index == 2) {
      context.go('/tenant-requests');
      return;
    }
    if (index == 3) return; // Alerts — current
    if (_userRole == 'dealer' ||
        _userRole == 'agent' ||
        _userRole == 'company') {
      context.go('/dealer-dashboard');
    } else {
      context.go('/tenant-dashboard', extra: {'tab': 4});
    }
  }

  Widget _buildBottomBar(int unreadCount) {
    return BottomNavigationBar(
      currentIndex: 3,
      type: BottomNavigationBarType.fixed,
      elevation: 16,
      selectedItemColor: _brown,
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

  String _typeLabel(String type) {
    switch (type) {
      case 'success':
        return 'Success';
      case 'warning':
        return 'Notice';
      case 'danger':
        return 'Important';
      default:
        return 'Update';
    }
  }

  List<dynamic> get _filteredNotifications {
    if (_filter == 'unread') {
      return _notifications.where((n) => n['is_read'] == 0).toList();
    }
    if (_filter == 'replies') {
      return _notifications
          .where((n) => (int.tryParse('${n['comment_count'] ?? 0}') ?? 0) > 0)
          .toList();
    }
    return _notifications;
  }

  Widget _buildFilterChip({
    required String keyValue,
    required String label,
    required bool isDark,
    int? count,
  }) {
    final selected = _filter == keyValue;
    return ChoiceChip(
      label: Text(
        count != null && count > 0 ? '$label ($count)' : label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
          color: selected
              ? Colors.white
              : (isDark ? Colors.white70 : _brown),
        ),
      ),
      selected: selected,
      showCheckmark: false,
      selectedColor: _brown,
      backgroundColor: isDark ? const Color(0xFF1F1F23) : Colors.white,
      side: BorderSide(
        color: selected
            ? _brown
            : (isDark ? Colors.white12 : const Color(0xFFE5DDD8)),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      onSelected: (_) => setState(() => _filter = keyValue),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF121212) : const Color(0xFFF6F5F2);
    final cardBg = isDark ? const Color(0xFF1D1D20) : Colors.white;
    final unreadCardBg = isDark ? const Color(0xFF26221C) : const Color(0xFFFFFBF0);
    final titleColor = isDark ? Colors.white : const Color(0xFF1E1A18);
    final muted = isDark ? Colors.white60 : const Color(0xFF6B6560);
    final unreadCount = _notifications.where((n) => n['is_read'] == 0).length;
    final visibleList = _filteredNotifications;

    // Logo top bar always. Bottom bar only when opened as its own page
    // (dashboard tabs already provide a bottom bar).
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: isDark ? const Color(0xFF1E1E1E) : _brown,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        automaticallyImplyLeading: !widget.embedded,
        leading: widget.embedded
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                onPressed: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/home');
                  }
                },
              ),
        title: AppBrand(
          textColor: isDark ? _yellow : Colors.white,
          logoSize: 30,
          fontSize: 17,
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh alerts',
            onPressed: _loadNotifications,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      bottomNavigationBar:
          widget.embedded ? null : _buildBottomBar(unreadCount),
      body: RefreshIndicator(
        color: _brown,
        onRefresh: _loadNotifications,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // Neat Hero Summary Card
            SliverToBoxAdapter(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [_brownDark, _brown],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: _brown.withOpacity(0.18),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: _yellow.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.notifications_active_rounded,
                        color: _yellow,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Alerts & Updates',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            unreadCount > 0
                                ? '$unreadCount unread alert${unreadCount == 1 ? '' : 's'} waiting'
                                : 'You are all caught up',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.white.withOpacity(0.82),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (unreadCount > 0)
                      TextButton.icon(
                        onPressed: _markAllRead,
                        style: TextButton.styleFrom(
                          backgroundColor: _yellow,
                          foregroundColor: _brownDark,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                        ),
                        icon: const Icon(Icons.done_all_rounded, size: 16),
                        label: const Text(
                          'Read all',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Filter Pills
            if (!_isLoading && _error == null && _notifications.isNotEmpty)
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
                  child: Row(
                    children: [
                      _buildFilterChip(
                        keyValue: 'all',
                        label: 'All',
                        count: _notifications.length,
                        isDark: isDark,
                      ),
                      const SizedBox(width: 8),
                      _buildFilterChip(
                        keyValue: 'unread',
                        label: 'Unread',
                        count: unreadCount,
                        isDark: isDark,
                      ),
                      const SizedBox(width: 8),
                      _buildFilterChip(
                        keyValue: 'replies',
                        label: 'With Replies',
                        isDark: isDark,
                      ),
                    ],
                  ),
                ),
              ),

            if (_isLoading)
              const SliverFillRemaining(
                child: Center(child: CircularProgressIndicator(color: _brown)),
              )
            else if (_error != null)
              SliverFillRemaining(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: _brown.withOpacity(0.08),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.cloud_off_rounded,
                            size: 34,
                            color: muted,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Couldn’t load alerts',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 17,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: muted, fontSize: 13),
                        ),
                        const SizedBox(height: 18),
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: _brown,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 11,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(24),
                            ),
                          ),
                          onPressed: _loadNotifications,
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (visibleList.isEmpty)
              SliverFillRemaining(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 76,
                          height: 76,
                          decoration: BoxDecoration(
                            color: _yellow.withOpacity(0.16),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.notifications_none_rounded,
                            size: 38,
                            color: _brown,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          _filter == 'unread'
                              ? 'No unread alerts'
                              : _filter == 'replies'
                                  ? 'No alerts with replies yet'
                                  : 'No alerts yet',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Announcements, booking updates, and replies will appear here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: muted, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 28),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final notif = visibleList[index];
                      final isRead = notif['is_read'] == 1;
                      final type = (notif['type'] ?? 'info').toString();
                      final color = _typeColor(type);
                      final icon = _typeIcon(type);
                      final typeLabel = _typeLabel(type);
                      final date = _formatDate(notif['created_at'] ?? '');
                      final comments =
                          int.tryParse('${notif['comment_count'] ?? 0}') ?? 0;
                      final title = (notif['title'] ?? '').toString().trim();
                      final message =
                          (notif['message'] ?? '').toString().trim();

                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: isRead ? cardBg : unreadCardBg,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isRead
                                ? (isDark
                                    ? Colors.white10
                                    : const Color(0xFFEAE5E0))
                                : _yellow.withOpacity(0.65),
                            width: isRead ? 1 : 1.3,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(
                                isDark ? 0.18 : 0.04,
                              ),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Material(
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _openNotification(notif),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Container(
                                        width: 44,
                                        height: 44,
                                        decoration: BoxDecoration(
                                          color: color.withOpacity(0.13),
                                          borderRadius:
                                              BorderRadius.circular(13),
                                        ),
                                        child: Icon(
                                          icon,
                                          size: 22,
                                          color: color,
                                        ),
                                      ),
                                      if (!isRead)
                                        Positioned(
                                          right: -2,
                                          top: -2,
                                          child: Container(
                                            width: 11,
                                            height: 11,
                                            decoration: BoxDecoration(
                                              color: _yellow,
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: isRead
                                                    ? cardBg
                                                    : unreadCardBg,
                                                width: 2,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                title.isEmpty
                                                    ? 'HouseRent Update'
                                                    : title,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontWeight: isRead
                                                      ? FontWeight.w700
                                                      : FontWeight.w800,
                                                  fontSize: 14.5,
                                                  color: titleColor,
                                                  height: 1.25,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              date,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: !isRead ? _brown : muted,
                                                fontWeight: !isRead
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (message.isNotEmpty) ...[
                                          const SizedBox(height: 5),
                                          Text(
                                            message,
                                            maxLines: 3,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              color: muted,
                                              height: 1.38,
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 3,
                                              ),
                                              decoration: BoxDecoration(
                                                color: color.withOpacity(0.10),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                typeLabel,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: color,
                                                ),
                                              ),
                                            ),
                                            const Spacer(),
                                            Icon(
                                              Icons.chat_bubble_outline_rounded,
                                              size: 14,
                                              color: muted,
                                            ),
                                            const SizedBox(width: 4),
                                            Text(
                                              comments > 0
                                                  ? '$comments ${comments == 1 ? 'reply' : 'replies'}'
                                                  : 'Reply',
                                              style: TextStyle(
                                                color: muted,
                                                fontWeight: FontWeight.w700,
                                                fontSize: 12,
                                              ),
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
                        ),
                      );
                    },
                    childCount: visibleList.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NotificationCommentsSheet extends StatefulWidget {
  final Map<String, dynamic> notification;
  final ValueChanged<int> onCommentCountChanged;

  const _NotificationCommentsSheet({
    required this.notification,
    required this.onCommentCountChanged,
  });

  @override
  State<_NotificationCommentsSheet> createState() =>
      _NotificationCommentsSheetState();
}

class _NotificationCommentsSheetState
    extends State<_NotificationCommentsSheet> {
  static const _blue = Color(0xFF0084FF);

  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  List<dynamic> _comments = [];
  bool _loading = true;
  bool _sending = false;
  String? _error;
  String? _replyToId;
  String? _replyToName;
  String? _replyPreview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final id = widget.notification['id'].toString();
      final comments = await ApiService.fetchNotificationComments(id);
      if (!mounted) return;
      setState(() {
        _comments = comments;
        _loading = false;
      });
      widget.onCommentCountChanged(comments.length);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = AppError.userMessage(e, fallback: 'Could not load comments.');
      });
    }
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final created = await ApiService.addNotificationComment(
        notificationId: widget.notification['id'].toString(),
        comment: text,
        parentId: _replyToId,
      );
      if (!mounted) return;
      setState(() {
        _comments = [..._comments, created];
        _controller.clear();
        _replyToId = null;
        _replyToName = null;
        _replyPreview = null;
        _sending = false;
      });
      widget.onCommentCountChanged(_comments.length);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: 'Failed to post comment.'),
          ),
        ),
      );
    }
  }

  void _setReply(Map c, String displayName) {
    HapticFeedback.selectionClick();
    setState(() {
      _replyToId = c['id']?.toString();
      _replyToName = displayName;
      _replyPreview = c['comment']?.toString();
    });
    _focus.requestFocus();
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  String _timeLabel(dynamic raw) {
    try {
      final dt = DateTime.parse(raw.toString()).toLocal();
      final diff = DateTime.now().difference(dt);
      if (diff.inMinutes < 1) return 'now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m';
      if (diff.inHours < 24) return '${diff.inHours}h';
      if (diff.inDays < 7) return '${diff.inDays}d';
      return '${dt.day}/${dt.month}';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final title = widget.notification['title']?.toString() ?? 'Notification';
    final message = widget.notification['message']?.toString() ?? '';
    final sheetBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final muted = isDark ? Colors.white54 : const Color(0xFF65676B);
    final titleColor = isDark ? Colors.white : const Color(0xFF050505);

    // Parent comment lookup for nested reply labels
    final byId = <String, Map>{};
    for (final c in _comments) {
      if (c is Map) byId['${c['id']}'] = c;
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Container(
        height: MediaQuery.of(context).size.height * 0.86,
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: isDark ? Colors.white24 : Colors.grey.shade300,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Comments',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: titleColor,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, color: muted),
                  ),
                ],
              ),
            ),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.06)
                    : const Color(0xFFF0F2F5),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: titleColor,
                      fontSize: 15,
                    ),
                  ),
                  if (message.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      message,
                      style: TextStyle(color: muted, height: 1.35),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: _blue),
                    )
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!, textAlign: TextAlign.center),
                              TextButton(
                                onPressed: _load,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : _comments.isEmpty
                          ? Center(
                              child: Text(
                                'No comments yet — be the first',
                                style: TextStyle(color: muted),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                              itemCount: _comments.length,
                              itemBuilder: (context, index) {
                                final c = Map<String, dynamic>.from(
                                  _comments[index] as Map,
                                );
                                final isAdmin =
                                    (c['is_admin']?.toString() == '1') ||
                                    ((c['role']?.toString() ?? '')
                                            .toLowerCase() ==
                                        'admin');
                                final displayName = c['name']
                                            ?.toString()
                                            .trim()
                                            .isNotEmpty ==
                                        true
                                    ? c['name'].toString()
                                    : 'User';
                                final parentId = c['parent_id']?.toString();
                                final parent = (parentId != null &&
                                        parentId.isNotEmpty &&
                                        parentId != '0')
                                    ? byId[parentId]
                                    : null;
                                final parentName = parent?['name']?.toString();
                                final time = _timeLabel(c['created_at']);

                                return Padding(
                                  padding: EdgeInsets.only(
                                    left: parent != null ? 36 : 0,
                                    bottom: 12,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      CircleAvatar(
                                        radius: parent != null ? 14 : 18,
                                        backgroundColor: isAdmin
                                            ? const Color(0xFF31A24C)
                                            : _blue,
                                        foregroundColor: Colors.white,
                                        child: Text(
                                          _initials(displayName),
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            fontSize:
                                                parent != null ? 10 : 12,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Container(
                                              width: double.infinity,
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                12,
                                                8,
                                                12,
                                                8,
                                              ),
                                              decoration: BoxDecoration(
                                                color: isDark
                                                    ? const Color(0xFF3A3B3C)
                                                    : const Color(0xFFF0F2F5),
                                                borderRadius:
                                                    BorderRadius.circular(16),
                                              ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Flexible(
                                                        child: Text(
                                                          displayName,
                                                          style: TextStyle(
                                                            fontWeight:
                                                                FontWeight
                                                                    .w800,
                                                            fontSize: 13.5,
                                                            color: titleColor,
                                                          ),
                                                        ),
                                                      ),
                                                      if (isAdmin) ...[
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 6,
                                                            vertical: 1,
                                                          ),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: const Color(
                                                              0xFF31A24C,
                                                            ),
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              8,
                                                            ),
                                                          ),
                                                          child: const Text(
                                                            'Admin',
                                                            style: TextStyle(
                                                              color:
                                                                  Colors.white,
                                                              fontSize: 10,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w800,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  if (parentName != null &&
                                                      parentName
                                                          .isNotEmpty) ...[
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      'Replying to $parentName',
                                                      style: TextStyle(
                                                        color: _blue,
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                  ],
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    c['comment']?.toString() ??
                                                        '',
                                                    style: TextStyle(
                                                      color: titleColor,
                                                      height: 1.35,
                                                      fontSize: 14.5,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(height: 4),
                                            Row(
                                              children: [
                                                if (time.isNotEmpty) ...[
                                                  Text(
                                                    time,
                                                    style: TextStyle(
                                                      color: muted,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                  Text(
                                                    '  ·  ',
                                                    style:
                                                        TextStyle(color: muted),
                                                  ),
                                                ],
                                                GestureDetector(
                                                  onTap: () => _setReply(
                                                    c,
                                                    displayName,
                                                  ),
                                                  child: Text(
                                                    'Reply',
                                                    style: TextStyle(
                                                      color: muted,
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
            if (_replyToId != null)
              Container(
                color: sheetBg,
                padding: const EdgeInsets.fromLTRB(14, 8, 6, 0),
                child: Row(
                  children: [
                    Container(
                      width: 3,
                      height: 34,
                      decoration: BoxDecoration(
                        color: _blue,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Replying to ${_replyToName ?? ''}',
                            style: const TextStyle(
                              color: _blue,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                          Text(
                            (_replyPreview ?? '').toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: muted),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() {
                        _replyToId = null;
                        _replyToName = null;
                        _replyPreview = null;
                      }),
                      icon: Icon(Icons.close, color: muted),
                    ),
                  ],
                ),
              ),
            SafeArea(
              top: false,
              child: Container(
                color: sheetBg,
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        focusNode: _focus,
                        minLines: 1,
                        maxLines: 4,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: 'Write a comment…',
                          filled: true,
                          fillColor: isDark
                              ? const Color(0xFF3A3B3C)
                              : const Color(0xFFF0F2F5),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Material(
                      color: _blue,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _sending ? null : _send,
                        child: Padding(
                          padding: const EdgeInsets.all(11),
                          child: _sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(
                                  Icons.send_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

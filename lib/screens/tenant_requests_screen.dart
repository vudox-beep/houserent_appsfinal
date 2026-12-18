import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../services/session_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/api_service.dart';
import '../services/firebase_messaging_service.dart';
import '../services/notification_service.dart';
import '../utils/app_error.dart';
import '../widgets/nav_badges.dart';
import '../widgets/skeleton_loader.dart';
import 'dealer/agent_request_chat_screen.dart';
import '../widgets/tenant_pro_payment_sheet.dart';
import 'tenant/tenant_hunt_chat_screen.dart';

class TenantRequestsScreen extends StatefulWidget {
  const TenantRequestsScreen({super.key});

  @override
  State<TenantRequestsScreen> createState() => _TenantRequestsScreenState();
}

class _TenantRequestsScreenState extends State<TenantRequestsScreen> {
  static const String _blockedUsersKey = 'tenant_blocked_users_v1';
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  List<dynamic> _requests = [];
  bool _isLoading = true;
  bool _isPosting = false;
  bool _postSuccess = false;
  String _currentUserId = '';
  Map<String, String> _blockedUsers = {};

  Map<String, dynamic>? _topViewedProperty;
  bool _isLoadingTrending = false;

  String _selectedPropertyType = 'Any';
  String _selectedLocation = 'Any';
  final TextEditingController _budgetController = TextEditingController();

  final List<String> _propertyTypes = [
    'Any',
    'House',
    'Apartment',
    'Boarding Houses',
    'Commercial',
    'Land',
  ];

  // Supabase Channel
  RealtimeChannel? _supabaseChannel;
  bool _isRealtimeConnected = false;

  bool _isLoggedIn = false;
  bool _isCheckingAuth = true;
  String _userRole = '';
  int _houseHuntBadgeCount = 0;
  int _unreadNotifications = 0;
  String _dynamicPrice = '5.00';

  @override
  void initState() {
    super.initState();
    _loadAuthStatus();
    _loadHouseHuntBadgeCount();
    _loadUnreadNotifications();
    _loadBlockedUsers();
    _loadTopViewedProperty();
    _initData();
    _fetchDynamicPrice();
    FirebaseMessagingService.syncToken();
  }

  Future<void> _fetchDynamicPrice() async {
    final price = await ApiService.fetchTenantProPrice(
      userId: _currentUserId.isEmpty ? '0' : _currentUserId,
    );
    if (!mounted) return;
    setState(() => _dynamicPrice = price);
  }

  Future<String?> _fetchHouseHuntChatPrice() async {
    try {
      final userId = _currentUserId.isNotEmpty ? _currentUserId : 'dummy_user';
      final response = await http.get(
        Uri.parse(
          'https://houseforrent.site/api/tenant_contact_payment.php?action=pay_page&user_id=$userId',
        ),
      );
      if (response.statusCode != 200) return null;
      final match = RegExp(r'ZMW\s+([\d.]+)').firstMatch(response.body);
      return match?.group(1);
    } catch (_) {
      return null;
    }
  }

  String? _propertyImageUrl(Map<String, dynamic> property) {
    final main = property['main_image']?.toString().trim();
    if (main != null && main.isNotEmpty) {
      return main.replaceAll('`', '').trim();
    }
    final images = property['images'];
    if (images is List && images.isNotEmpty) {
      final first = images.first;
      if (first is Map && first['url'] != null) {
        return first['url'].toString().replaceAll('`', '').trim();
      }
      if (first is String) {
        var imagePath = first.replaceAll('`', '').trim();
        if (imagePath.isEmpty) return null;
        if (imagePath.startsWith('http')) return imagePath;
        if (imagePath.startsWith('/')) imagePath = imagePath.substring(1);
        if (imagePath.startsWith('assets/'))
          return 'https://houseforrent.site/$imagePath';
        if (imagePath.startsWith('uploads/'))
          return 'https://houseforrent.site/php_backend/api/$imagePath';
        return 'https://houseforrent.site/assets/$imagePath';
      }
    }
    return null;
  }

  int _propertyViews(Map<String, dynamic> property) {
    final raw =
        property['views'] ?? property['view_count'] ?? property['views_count'];
    return int.tryParse(raw?.toString() ?? '') ?? 0;
  }

  Future<void> _loadTopViewedProperty() async {
    if (!mounted) return;
    setState(() {
      _isLoadingTrending = true;
    });
    try {
      final properties = await ApiService.fetchProperties();
      Map<String, dynamic>? best;
      var bestViews = -1;
      for (final p in properties) {
        if (p is! Map) continue;
        final map = Map<String, dynamic>.from(p);
        final type = (map['property_type'] ?? map['type'] ?? '')
            .toString()
            .toLowerCase();
        if (type.contains('salon') ||
            type.contains('gadget') ||
            type.contains('mechanic') ||
            type.contains('other_service')) {
          continue;
        }
        final v = _propertyViews(map);
        if (v > bestViews) {
          best = map;
          bestViews = v;
        }
      }
      if (!mounted) return;
      setState(() {
        _topViewedProperty = best;
        _isLoadingTrending = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoadingTrending = false;
      });
    }
  }

  Widget _buildTrendingHouseCard() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_isLoadingTrending) {
      return Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? Colors.white12 : Colors.grey.shade200,
          ),
        ),
        child: Row(
          children: const [
            SkeletonBox(
              width: 92,
              height: 68,
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonBox(
                    height: 16,
                    width: 180,
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                  ),
                  SizedBox(height: 8),
                  SkeletonBox(
                    height: 13,
                    width: 120,
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final property = _topViewedProperty;
    if (property == null) return const SizedBox.shrink();

    final id = (property['id'] ?? property['property_id'] ?? '')
        .toString()
        .trim();
    if (id.isEmpty) return const SizedBox.shrink();

    final title = (property['title'] ?? 'Trending house').toString();
    final location = (property['city'] != null && property['country'] != null)
        ? '${property['city']}, ${property['country']}'
        : (property['location'] ?? '').toString();
    final currency = (property['currency'] ?? 'ZMW').toString();
    final price = (property['price'] ?? '').toString();
    final views = _propertyViews(property);
    final imageUrl = _propertyImageUrl(property);

    return GestureDetector(
      onTap: () => context.push('/property/$id'),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? Colors.white12 : Colors.grey.shade200,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 92,
                height: 68,
                color: isDark ? const Color(0xFF2C2C2C) : Colors.grey.shade200,
                child: imageUrl == null
                    ? Icon(
                        Icons.home,
                        color: isDark ? Colors.white54 : Colors.black45,
                      )
                    : Image.network(
                        imageUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stack) => Icon(
                          Icons.broken_image,
                          color: isDark ? Colors.white54 : Colors.black45,
                        ),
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
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(
                            0xFFFFC107,
                          ).withValues(alpha: isDark ? 0.22 : 0.18),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Trending',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFFFFC107),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.visibility,
                            size: 14,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '$views',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 14,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    location.isEmpty
                        ? '$currency $price'
                        : '$location • $currency $price',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white60 : Colors.black54,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadBlockedUsers() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_blockedUsersKey) ?? const <String>[];
    final map = <String, String>{};
    for (final item in raw) {
      final parts = item.split('::');
      if (parts.isEmpty) continue;
      final id = parts[0].trim();
      if (id.isEmpty) continue;
      final label = parts.length > 1
          ? parts.sublist(1).join('::').trim()
          : 'Blocked user';
      map[id] = label.isEmpty ? 'Blocked user' : label;
    }
    if (!mounted) return;
    setState(() {
      _blockedUsers = map;
    });
  }

  Future<void> _saveBlockedUsers() async {
    final prefs = await SharedPreferences.getInstance();
    final list =
        _blockedUsers.entries.map((e) => '${e.key}::${e.value}').toList()
          ..sort();
    await prefs.setStringList(_blockedUsersKey, list);
  }

  bool _isBlockedUserId(String userId) {
    final id = userId.trim();
    if (id.isEmpty) return false;
    return _blockedUsers.containsKey(id);
  }

  Future<void> _loadAuthStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final token = await SessionStorage.getToken();
    if (mounted) {
      setState(() {
        _isLoggedIn = token != null && token.isNotEmpty;
        _userRole = prefs.getString('role') ?? '';
        _isCheckingAuth = false;
      });
      if (!_isLoggedIn) {
        // If not logged in, wait a moment and then redirect or show popup
        // Or we can just let the UI handle it by showing a login prompt
      }
    }
  }

  Future<void> _loadHouseHuntBadgeCount() async {
    final count = await ApiService.fetchTenantRequestsCount();
    if (mounted) {
      setState(() {
        _houseHuntBadgeCount = count;
      });
    }
  }

  Future<void> _loadUnreadNotifications() async {
    try {
      final notifs = await ApiService.fetchNotifications();
      if (mounted) {
        setState(() {
          _unreadNotifications = notifs.where((n) => n['is_read'] == 0).length;
        });
      }
    } catch (_) {}
  }

  Widget _buildHouseHuntIcon({required bool active, Color? iconColor}) {
    return NavBadgeIcon(
      icon: Icons.campaign_outlined,
      activeIcon: Icons.campaign,
      active: active,
      count: _houseHuntBadgeCount,
      color: iconColor,
    );
  }

  Widget _buildNotificationIcon({required bool active}) {
    return NavBadgeIcon(
      icon: Icons.notifications_outlined,
      activeIcon: Icons.notifications,
      active: active,
      count: _unreadNotifications,
    );
  }

  Future<void> _initData() async {
    final prefs = await SharedPreferences.getInstance();
    // Cache the user ID locally so we know which messages are "ours"
    _currentUserId = prefs.getString('user_id') ?? '';

    await _loadRequests();

    // SETUP SUPABASE REALTIME BROADCAST
    try {
      final supabase = Supabase.instance.client;
      _supabaseChannel = supabase.channel('public-requests');
      _supabaseChannel!
          .onBroadcast(
            event: 'new-request',
            callback: (payload) {
              if (!mounted) return;
              if (_isBlockedUserId(payload['user_id']?.toString() ?? ''))
                return;

              // Check if it's already in our list (to prevent duplicates from the sender)
              final existingIds = _requests
                  .map((r) => r['id'].toString())
                  .toSet();
              if (!existingIds.contains(payload['id'].toString())) {
                setState(() {
                  _requests.insert(0, payload);
                });
                _scrollToTop();
              }
            },
          )
          .onBroadcast(
            event: 'new-comment',
            callback: (payload) {
              if (!mounted) return;
              if (_isBlockedUserId(payload['user_id']?.toString() ?? '')) {
                return;
              }

              final requestId = payload['request_id']?.toString() ?? '';
              if (requestId.isEmpty) return;

              setState(() {
                for (final req in _requests) {
                  if (req['id']?.toString() != requestId) continue;

                  final currentCount =
                      int.tryParse(req['comment_count']?.toString() ?? '0') ?? 0;
                  req['comment_count'] = currentCount + 1;
                  if (req['comments'] == null) {
                    req['comments'] = <dynamic>[];
                  }
                  final comments = List<dynamic>.from(req['comments'] as List);
                  final commentIds = comments
                      .map((c) => c['id']?.toString() ?? '')
                      .toSet();
                  final newCommentId = payload['id']?.toString() ?? '';
                  if (newCommentId.isNotEmpty &&
                      !commentIds.contains(newCommentId)) {
                    comments.insert(0, payload);
                    req['comments'] = comments;
                  }
                  break;
                }
              });

              // Instant WhatsApp-style pop for the person being replied to /
              // request owner (works even when FCM is delayed).
              _maybeShowCommentReplyPop(
                Map<String, dynamic>.from(payload),
                requestId,
              );
            },
          )
          .onBroadcast(
            event: 'delete-comment',
            callback: (payload) {
              if (!mounted) return;
              final requestId = payload['request_id']?.toString() ?? '';
              final commentId = payload['id']?.toString() ?? '';
              if (requestId.isEmpty || commentId.isEmpty) return;
              setState(() {
                for (final req in _requests) {
                  if (req['id']?.toString() != requestId) continue;
                  final comments = (req['comments'] is List)
                      ? List<dynamic>.from(req['comments'] as List)
                      : <dynamic>[];
                  comments.removeWhere((c) {
                    if (c is! Map) return false;
                    final id = c['id']?.toString() ?? '';
                    final parent = c['parent_id']?.toString() ?? '';
                    return id == commentId || parent == commentId;
                  });
                  req['comments'] = comments;
                  req['comment_count'] = comments.length;
                  break;
                }
              });
            },
          )
          .subscribe((status, [error]) {
            if (!mounted) return;
            setState(() {
              _isRealtimeConnected =
                  status == RealtimeSubscribeStatus.subscribed;
            });
          });
    } catch (_) {}
  }

  @override
  void dispose() {
    _messageController.dispose();
    _budgetController.dispose();
    _scrollController.dispose();
    _supabaseChannel?.unsubscribe();
    super.dispose();
  }

  Future<void> _loadRequests({bool isPolling = false}) async {
    if (!mounted) return;
    if (!isPolling && _requests.isEmpty) {
      setState(() => _isLoading = true);
    }
    try {
      final data = await ApiService.fetchTenantRequests();
      final filtered = <dynamic>[];
      for (final r in data) {
        if (r is! Map) continue;
        final map = Map<String, dynamic>.from(r);
        if (_isBlockedUserId(map['user_id']?.toString() ?? '')) continue;
        filtered.add(map);
      }
      filtered.sort((a, b) {
        DateTime parseCreated(dynamic raw) {
          final s = (raw ?? '').toString().trim().replaceFirst(' ', 'T');
          return DateTime.tryParse(s) ?? DateTime.fromMillisecondsSinceEpoch(0);
        }

        return parseCreated(b['created_at']).compareTo(parseCreated(a['created_at']));
      });
      if (!mounted) return;
      setState(() {
        _requests = filtered;
        _isLoading = false;
        if (filtered.isNotEmpty) {
          _houseHuntBadgeCount = filtered.length;
        }
      });
      if (!isPolling) {
        _scrollToTop();
        _loadHouseHuntBadgeCount();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      if (!isPolling && _requests.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Could not load requests. Pull to retry.'),
            action: SnackBarAction(
              label: 'Retry',
              onPressed: () => _loadRequests(),
            ),
          ),
        );
      }
    }
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  String _relativeTime(String? raw) {
    try {
      final dt = DateTime.parse(raw ?? '').toLocal();
      final diff = DateTime.now().difference(dt);
      if (diff.inSeconds < 45) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m';
      if (diff.inHours < 24) return '${diff.inHours}h';
      if (diff.inDays < 7) return '${diff.inDays}d';
      return '${dt.day}/${dt.month}/${dt.year}';
    } catch (_) {
      return (raw ?? '').toString();
    }
  }

  Future<bool> _hasPaidTenantAccess() async {
    if (_currentUserId.isEmpty) return false;
    try {
      return await ApiService.hasTenantProAccess(userId: _currentUserId);
    } catch (_) {
      return false;
    }
  }

  bool get _isClientRole {
    final r = _userRole.toLowerCase().trim();
    return r.isEmpty || r == 'user' || r == 'tenant';
  }

  Future<bool> _ensureHouseHuntAccess() async {
    if (!_isClientRole || await _hasPaidTenantAccess()) return true;
    return _showHouseRequestPaymentPrompt(forChatOnly: true);
  }

  /// Clients (and anyone) can open encrypted private chat about a hunt post.
  Future<void> _openPrivateHuntChat(Map<String, dynamic> req) async {
    if (!_isLoggedIn) {
      context.push('/login');
      return;
    }
    final requestId = int.tryParse('${req['id'] ?? 0}') ?? 0;
    final ownerId = int.tryParse('${req['user_id'] ?? 0}') ?? 0;
    if (requestId < 1 || ownerId < 1) return;
    if (ownerId.toString() == _currentUserId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Open Messages to reply in your chats.')),
      );
      return;
    }

    // Same Tenant Pro paywall as posting — clients must be subscribed.
    if (_isClientRole) {
      final unlocked = await _ensureHouseHuntAccess();
      if (!unlocked || !mounted) return;
    }

    final peerName = () {
      final name = (req['name'] ?? '').toString().trim();
      if (name.isNotEmpty) return name;
      final role = (req['role'] ?? '').toString();
      return role.isNotEmpty ? role : 'House Hunt';
    }();
    final title = (req['message'] ?? 'House Hunt').toString().trim();

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AgentRequestChatScreen(
          requestId: requestId,
          title: title.isNotEmpty ? title : 'House Hunt',
          peerName: peerName,
          peerUserId: ownerId,
          onPaymentRequired: () async {
            await _showHouseRequestPaymentPrompt(forChatOnly: true);
          },
        ),
      ),
    );
  }

  /// [forChatOnly] = unlock inbox without auto-posting a House Request after pay.
  Future<bool> _showHouseRequestPaymentPrompt({bool forChatOnly = false}) async {
    // Refresh the same live Tenant Pro price used on property details so the
    // prompt always reflects the current admin setting.
    final chatPrice = forChatOnly ? await _fetchHouseHuntChatPrice() : null;
    if (!forChatOnly) await _fetchDynamicPrice();
    if (!mounted) return false;
    final priceToShow = chatPrice ?? _dynamicPrice;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        final primaryText = isDark ? Colors.white : Colors.black87;
        final secondaryText = isDark ? Colors.white70 : Colors.black54;

        Widget benefit(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            children: [
              const Icon(Icons.check_circle, color: Colors.green, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(text, style: TextStyle(color: primaryText)),
              ),
            ],
          ),
        );

        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF1F1F1F) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            forChatOnly ? 'Unlock House Hunt chat' : 'Post a House Request',
            style: TextStyle(fontWeight: FontWeight.bold, color: primaryText),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF3A3000)
                      : const Color(0xFFFFF3CD),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFFC107)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.campaign, color: Color(0xFFFFC107)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Tenant Pro: ZMW $priceToShow / month',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: primaryText,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                forChatOnly
                    ? 'Same Tenant Pro plan as posting. After you pay, encrypted chat opens automatically.'
                    : 'Subscribe for 1 month to publish House Requests, unlock encrypted chat, and listing contacts.',
                style: TextStyle(color: secondaryText, height: 1.4),
              ),
              const SizedBox(height: 12),
              benefit('Post House Requests and get replies'),
              benefit('Encrypted private chat with landlords & agents'),
              benefit('The same subscription unlocks listing contacts'),
              benefit('Valid for 1 month — renew when it expires'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text('Cancel', style: TextStyle(color: secondaryText)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFFC107),
                foregroundColor: Colors.black87,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text(
                'Subscribe · 1 Month',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (proceed != true || !mounted) return false;

    try {
      final profile = await ApiService.getProfile();
      _currentUserId =
          profile['id']?.toString() ??
          profile['user']?['id']?.toString() ??
          _currentUserId;
      if (!mounted) return false;
      final paidResult = await TenantProPaymentSheet.show(
        context: context,
        userId: _currentUserId,
        initialPhone: profile['phone']?.toString() ?? '',
        initialEmail: profile['email']?.toString() ?? '',
        initialName: profile['name']?.toString() ?? 'Tenant',
      );

      if (!mounted) return false;
      var paid = paidResult == true;
      if (!paid) {
        for (var i = 0; i < 4; i++) {
          paid = await _hasPaidTenantAccess();
          if (paid) break;
          await Future.delayed(Duration(milliseconds: 700 * (i + 1)));
        }
      }
      if (paid) {
        if (!forChatOnly) {
          await _sendRequest(paymentConfirmed: true);
        }
        return true;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              forChatOnly
                  ? 'Payment is not confirmed yet. Complete payment to open chat.'
                  : 'Payment is not confirmed yet. Complete the ZMW $_dynamicPrice payment to post your request.',
            ),
          ),
        );
      }
      return false;
    } catch (e) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Unable to open payment right now.')),
      );
      return false;
    }
  }

  Future<void> _sendRequest({bool paymentConfirmed = false}) async {
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    if (_currentUserId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please login to post a request.')),
      );
      context.push('/login');
      return;
    }

    if (!paymentConfirmed) {
      // The existing tenant payment also unlocks House Requests, so users who
      // already paid for contact access do not pay a second time.
      if (await _hasPaidTenantAccess()) {
        await _sendRequest(paymentConfirmed: true);
        return;
      }
      await _showHouseRequestPaymentPrompt();
      return;
    }

    try {
      if (mounted) {
        setState(() {
          _isPosting = true;
          _postSuccess = false;
        });
      }

      final newRequest = await ApiService.addTenantRequest(
        text,
        _selectedPropertyType,
        _selectedLocation,
        _budgetController.text.trim(),
      );
      if (!mounted) return;

      _messageController.clear();
      _budgetController.clear();

      HapticFeedback.mediumImpact();
      setState(() {
        _requests.insert(0, newRequest);
        _postSuccess = true;
      });
      _scrollToTop();
      _loadHouseHuntBadgeCount();
      _loadUnreadNotifications();

      await Future<void>.delayed(const Duration(milliseconds: 1100));
      if (mounted) {
        setState(() {
          _isPosting = false;
          _postSuccess = false;
        });
      }

      await NotificationService.showPushNotification(
        id: 'house_hunt_post_${newRequest['id']}',
        title: 'Your house request is live',
        body: 'Everyone can now see your post on House Hunt.',
        data: {
          'type': 'house_hunt',
          'request_id': newRequest['id']?.toString() ?? '',
          'route': '/tenant-requests',
        },
      );

      // BROADCAST TO SUPABASE
      try {
        // Only broadcast if we just created it (avoid double add if we also listen to our own broadcasts)
        Supabase.instance.client
            .channel('public-requests')
            .sendBroadcastMessage(event: 'new-request', payload: newRequest);
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isPosting = false;
        _postSuccess = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: AppError.networkErrorMessage),
          ),
        ),
      );
    }
  }

  Future<void> _confirmAndBlockUser({
    required String userId,
    required String label,
  }) async {
    final id = userId.trim();
    if (id.isEmpty) return;
    if (id == _currentUserId.trim()) return;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Block user'),
        content: Text(
          'Block $label?\n\nYou will no longer see their posts or comments in House Request.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Block'),
          ),
        ],
      ),
    );

    if (proceed != true) return;

    setState(() {
      _blockedUsers[id] = label;
      _requests.removeWhere((r) => r['user_id']?.toString().trim() == id);
    });
    await _saveBlockedUsers();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('User blocked')));
  }

  Future<void> _showBlockedUsersDialog() async {
    await showDialog<void>(
      context: context,
      builder: (context) {
        final entries = _blockedUsers.entries.toList()
          ..sort((a, b) => a.value.compareTo(b.value));
        return AlertDialog(
          title: Text('Blocked users (${entries.length})'),
          content: SizedBox(
            width: 420,
            child: entries.isEmpty
                ? const Text('No blocked users.')
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: entries.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final e = entries[index];
                      return ListTile(
                        dense: true,
                        title: Text(
                          e.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          e.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            Navigator.of(context).pop();
                            setState(() => _blockedUsers.remove(e.key));
                            await _saveBlockedUsers();
                            if (!mounted) return;
                            await _loadRequests();
                          },
                        ),
                      );
                    },
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  void _showCreatePostDialog() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        String tempType = _selectedPropertyType;
        String tempLoc = _selectedLocation;
        TextEditingController tempBudget = TextEditingController(
          text: _budgetController.text,
        );
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Container(
                margin: const EdgeInsets.all(16),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E1E1E)
                      : Colors.white.withOpacity(0.95), // Glass-like white
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.1),
                      blurRadius: 20,
                      spreadRadius: 5,
                    ),
                  ],
                  border: Border.all(
                    color: isDark ? Colors.white12 : Colors.white,
                    width: 1.5,
                  ),
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 5,
                          margin: const EdgeInsets.only(bottom: 20),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.grey[700] : Colors.grey[300],
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                      Text(
                        'Create Request',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'What are you looking for? Tenants, landlords, and dealers can respond to you.',
                        style: TextStyle(
                          fontSize: 14,
                          color: isDark ? Colors.white70 : Colors.grey[600],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Message Input
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF2C2C2C)
                              : Colors.grey[100],
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark ? Colors.white12 : Colors.grey[200]!,
                          ),
                        ),
                        child: TextField(
                          controller: _messageController,
                          maxLines: 4,
                          minLines: 2,
                          style: TextStyle(
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            hintText:
                                'E.g., I am looking for a 2 bedroom house in Lusaka...',
                            hintStyle: TextStyle(
                              color: isDark ? Colors.white38 : Colors.grey[500],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),

                      Text(
                        'Optional Tags',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white70 : Colors.grey[800],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Property Type Dropdown
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 0,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF2C2C2C)
                              : Colors.grey[100],
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark ? Colors.white12 : Colors.grey[200]!,
                          ),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: tempType,
                            isExpanded: true,
                            dropdownColor: isDark
                                ? const Color(0xFF2C2C2C)
                                : Colors.white,
                            icon: Icon(
                              Icons.keyboard_arrow_down,
                              color: isDark ? Colors.white54 : Colors.grey[600],
                            ),
                            items: _propertyTypes
                                .map(
                                  (t) => DropdownMenuItem(
                                    value: t,
                                    child: Text(
                                      t,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w500,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (val) =>
                                setModalState(() => tempType = val!),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Location Field
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 0,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF2C2C2C)
                              : Colors.grey[100],
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark ? Colors.white12 : Colors.grey[200]!,
                          ),
                        ),
                        child: TextFormField(
                          initialValue: tempLoc == 'Any' ? '' : tempLoc,
                          style: TextStyle(
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            hintText: 'Location (e.g. Lusaka)',
                            hintStyle: TextStyle(
                              color: isDark ? Colors.white38 : Colors.grey[500],
                            ),
                            icon: Icon(
                              Icons.location_on_outlined,
                              color: isDark ? Colors.white54 : Colors.grey[500],
                              size: 20,
                            ),
                          ),
                          onChanged: (val) =>
                              tempLoc = val.isEmpty ? 'Any' : val,
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Budget Field
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 0,
                        ),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF2C2C2C)
                              : Colors.grey[100],
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDark ? Colors.white12 : Colors.grey[200]!,
                          ),
                        ),
                        child: TextFormField(
                          controller: tempBudget,
                          keyboardType: TextInputType.number,
                          style: TextStyle(
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            hintText: 'Max Budget (Optional)',
                            hintStyle: TextStyle(
                              color: isDark ? Colors.white38 : Colors.grey[500],
                            ),
                            icon: Text(
                              'K',
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white54
                                    : Colors.grey[500],
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),

                      // Action Buttons
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(context),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                side: BorderSide(
                                  color: isDark
                                      ? Colors.white24
                                      : Colors.grey[300]!,
                                ),
                              ),
                              child: Text(
                                'Cancel',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.grey[800],
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFFFC107),
                                foregroundColor: Colors.black87,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: () async {
                                setState(() {
                                  _selectedPropertyType = tempType;
                                  _selectedLocation = tempLoc;
                                  _budgetController.text = tempBudget.text;
                                });
                                Navigator.pop(context);
                                await _sendRequest();
                              },
                              child: const Text(
                                'Post',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ),
                        ],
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
  }

  Widget _buildRequestsSkeletonList() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListView.builder(
      padding: const EdgeInsets.only(top: 8),
      itemCount: 4,
      itemBuilder: (context, index) {
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(14),
          color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: const [
              Row(
                children: [
                  SkeletonBox(
                    width: 40,
                    height: 40,
                    borderRadius: BorderRadius.all(Radius.circular(20)),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonBox(
                          height: 14,
                          width: 120,
                          borderRadius: BorderRadius.all(Radius.circular(8)),
                        ),
                        SizedBox(height: 8),
                        SkeletonBox(
                          height: 11,
                          width: 70,
                          borderRadius: BorderRadius.all(Radius.circular(8)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: 14),
              SkeletonBox(
                height: 13,
                width: double.infinity,
                borderRadius: BorderRadius.all(Radius.circular(8)),
              ),
              SizedBox(height: 8),
              SkeletonBox(
                height: 13,
                width: 220,
                borderRadius: BorderRadius.all(Radius.circular(8)),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPostingOverlay() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final surface = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final secondaryText = isDark ? Colors.white60 : Colors.black54;

    return AbsorbPointer(
      child: Container(
        color: Colors.black.withValues(alpha: 0.52),
        alignment: Alignment.center,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 32),
          constraints: const BoxConstraints(maxWidth: 340),
          padding: const EdgeInsets.fromLTRB(26, 26, 26, 24),
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(
              color: _postSuccess
                  ? Colors.green.shade700.withValues(alpha: .35)
                  : brandGold.withValues(alpha: isDark ? .28 : .4),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.24),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 280),
            transitionBuilder: (child, anim) => FadeTransition(
              opacity: anim,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.92, end: 1.0).animate(anim),
                child: child,
              ),
            ),
            child: _postSuccess
                ? Column(
                    key: const ValueKey('post-success'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.green.shade700.withValues(alpha: .1),
                          shape: BoxShape.circle,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.green.shade700.withValues(alpha: .16),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.check_circle_rounded,
                            color: Colors.green.shade700,
                            size: 40,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Your Request is Live!',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                          letterSpacing: -0.2,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Landlords & agents can now see and reply to your House Hunt post.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: secondaryText,
                        ),
                      ),
                    ],
                  )
                : Column(
                    key: const ValueKey('post-loading'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: (isDark ? brandGold : brandBrown)
                                  .withValues(alpha: .1),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(
                            width: 54,
                            height: 54,
                            child: CircularProgressIndicator(
                              color: brandGold,
                              strokeWidth: 3.2,
                            ),
                          ),
                          Icon(
                            Icons.campaign_rounded,
                            size: 24,
                            color: isDark ? brandGold : brandBrown,
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Updating House Hunt…',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 17.5,
                          letterSpacing: -0.2,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Publishing your request to the live feed',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: secondaryText,
                        ),
                      ),
                      if (_selectedLocation.trim().isNotEmpty ||
                          _selectedPropertyType.trim().isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: [
                            if (_selectedPropertyType.trim().isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: (isDark ? brandGold : brandBrown)
                                      .withValues(alpha: .12),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  _selectedPropertyType,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: isDark ? brandGold : brandBrown,
                                  ),
                                ),
                              ),
                            if (_selectedLocation.trim().isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: brandGold.withValues(alpha: .2),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  _selectedLocation,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: isDark ? brandGold : brandBrown,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          minHeight: 4,
                          backgroundColor: (isDark ? Colors.white : brandBrown)
                              .withValues(alpha: .12),
                          color: brandGold,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Stack(
      children: [
        Scaffold(
      backgroundColor: isDark ? const Color(0xFF141210) : const Color(0xFFF6F4F1),
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'House Hunt',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 19,
                letterSpacing: -0.2,
                color: Colors.white,
              ),
            ),
            if (_isRealtimeConnected) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: Colors.greenAccent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: Colors.greenAccent.withValues(alpha: 0.55),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 7, color: Colors.greenAccent),
                    SizedBox(width: 4),
                    Text(
                      'Live',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.greenAccent,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        backgroundColor: isDark
            ? const Color(0xFF1C1917)
            : const Color(0xFF5A3D31),
        foregroundColor: Colors.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/home');
            }
          },
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.lock_outline),
            tooltip: 'Encrypted messages',
            onPressed: () async {
              if (!_isLoggedIn) {
                context.push('/login');
                return;
              }
              // Same Tenant Pro gate as posting — pay once, chat unlocks.
              if (_userRole == 'user' ||
                  _userRole == 'tenant' ||
                  _userRole.isEmpty) {
                final paid = await _hasPaidTenantAccess();
                if (!paid) {
                  final unlocked = await _showHouseRequestPaymentPrompt(
                    forChatOnly: true,
                  );
                  if (!unlocked || !mounted) return;
                }
                if (!mounted) return;
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const TenantHuntChatScreen(),
                  ),
                );
                return;
              }
              if (!mounted) return;
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const AgentRequestChatListScreen(
                    seekerMode: true,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.block),
            onPressed: _showBlockedUsersDialog,
            tooltip: 'Blocked users',
          ),
          IconButton(
            icon: const Icon(Icons.info_outline),
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Post what you are looking for. Use the lock icon for encrypted private replies (Tenant Pro).',
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: _isCheckingAuth
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFFFFC107)),
            )
          : !_isLoggedIn
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 64,
                    color: isDark ? Colors.white38 : Colors.grey[400],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Login Required',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Please login to view and post house requests.',
                    style: TextStyle(
                      color: isDark ? Colors.white54 : Colors.grey,
                    ),
                  ),
                  const SizedBox(height: 24),
                  ElevatedButton(
                    onPressed: () => context.go('/login'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFFC107),
                      foregroundColor: Colors.black87,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 32,
                        vertical: 12,
                      ),
                    ),
                    child: const Text(
                      'Login',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                // Modern elevated create-post composer card
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                  padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E1B18) : Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                    boxShadow: isDark
                        ? null
                        : [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.04),
                              blurRadius: 12,
                              offset: const Offset(0, 3),
                            ),
                          ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            colors: [Color(0xFF5A3D31), Color(0xFF7A5647)],
                          ),
                          border: Border.all(
                            color: const Color(0xFFFFC107),
                            width: 1.5,
                          ),
                        ),
                        child: const Icon(
                          Icons.person_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _showCreatePostDialog();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? Colors.white.withValues(alpha: 0.06)
                                  : const Color(0xFFF6F4F1),
                              borderRadius: BorderRadius.circular(99),
                            ),
                            child: Text(
                              'Looking for a house? Post your request…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white70
                                    : Colors.black54,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          _showCreatePostDialog();
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: isDark
                              ? const Color(0xFFFFC107)
                              : const Color(0xFF5A3D31),
                          foregroundColor:
                              isDark ? Colors.black87 : Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text(
                          'Post',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                _buildTrendingHouseCard(),

                // Feed
                Expanded(
                  child: _isLoading
                      ? _buildRequestsSkeletonList()
                      : _requests.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.campaign_outlined,
                                size: 56,
                                color: isDark
                                    ? Colors.white24
                                    : Colors.grey.shade400,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'No requests yet',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.grey.shade700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'Be the first to ask for a house',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white38
                                      : Colors.grey.shade500,
                                ),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          color: const Color(0xFFFFC107),
                          onRefresh: () => _loadRequests(),
                          child: ListView.builder(
                            controller: _scrollController,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.only(top: 8, bottom: 16),
                            itemCount: _requests.length,
                            itemBuilder: (context, index) {
                              final req = _requests[index];
                              final isMe =
                                  req['user_id'].toString() == _currentUserId;
                              return _buildMessageBubble(req, isMe);
                            },
                          ),
                        ),
                ),
              ],
            ),
      bottomNavigationBar: _buildModernHouseHuntBottomBar(isDark),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: _isPosting
              ? _buildPostingOverlay()
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildModernHouseHuntBottomBar(bool isDark) {
    const brandBrown = Color(0xFF5A3D31);
    const brandGold = Color(0xFFFFC107);
    final activeColor = isDark ? brandGold : brandBrown;
    final inactiveColor = isDark ? Colors.white54 : Colors.black45;
    final barSurface = isDark ? const Color(0xFF1A1715) : Colors.white;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    void onTap(int index) {
      HapticFeedback.selectionClick();
      if (index == 0) {
        context.go('/home');
      } else if (index == 1) {
        if (_isLoggedIn) {
          if (_userRole == 'tenant' ||
              _userRole == 'user' ||
              _userRole.isEmpty) {
            context.go('/tenant-dashboard', extra: {'tab': 3});
          } else if (_userRole == 'dealer') {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Dealers do not have saved properties'),
              ),
            );
          }
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Please login to view saved properties'),
            ),
          );
          context.go('/login');
        }
      } else if (index == 3) {
        context.go('/notifications');
      } else if (index == 4) {
        if (_isLoggedIn) {
          if (_userRole == 'dealer') {
            context.go('/dealer-dashboard');
          } else {
            context.go('/tenant-dashboard');
          }
        } else {
          context.go('/login');
        }
      }
    }

    final items = <({Widget icon, String label})>[
      (
        icon: Icon(Icons.home_outlined, size: 22, color: inactiveColor),
        label: 'Home',
      ),
      (
        icon: Icon(Icons.favorite_border_rounded, size: 22, color: inactiveColor),
        label: 'Saved',
      ),
      (
        icon: _buildHouseHuntIcon(active: true, iconColor: activeColor),
        label: 'House Hunt',
      ),
      (
        icon: _buildNotificationIcon(active: false),
        label: 'Alerts',
      ),
      (
        icon: Icon(Icons.person_outline_rounded, size: 22, color: inactiveColor),
        label: 'Profile',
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
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            children: List.generate(items.length, (index) {
              final selected = index == 2;
              final item = items[index];
              return Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => onTap(index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    padding: const EdgeInsets.symmetric(
                      vertical: 6,
                      horizontal: 4,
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
                        item.icon,
                        const SizedBox(height: 3),
                        Text(
                          item.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight:
                                selected ? FontWeight.w800 : FontWeight.w500,
                            color: selected ? activeColor : inactiveColor,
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

  Widget _buildTag(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[300]!),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 2,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: Colors.grey[800],
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildMessageBubble(Map<String, dynamic> req, bool isMe) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    String name = (req['name'] ?? '').toString().trim();
    final role = (req['role'] ?? '').toString();
    final userId = (req['user_id'] ?? '').toString().trim();
    if (name.isEmpty) {
      name = role.isNotEmpty
          ? role[0].toUpperCase() + role.substring(1)
          : 'User';
    }
    final label = '$name${role == 'dealer' ? ' · Dealer' : ''}';

    final type = (req['property_type'] ?? '').toString();
    final loc = (req['location'] ?? '').toString();
    final budget = (req['budget'] ?? '').toString();
    final msg = (req['message'] ?? '').toString();
    final time = (req['created_at'] ?? '').toString();
    final comments = (req['comments'] is List)
        ? List<dynamic>.from(req['comments'] as List)
        : <dynamic>[];
    final commentCount =
        int.tryParse(req['comment_count']?.toString() ?? '') ?? comments.length;
    final displayTime = _relativeTime(time);
    final cardColor = isDark ? const Color(0xFF1E1B18) : Colors.white;
    final muted = isDark ? Colors.white54 : const Color(0xFF6B6560);
    final textColor = isDark ? Colors.white : const Color(0xFF1F1A17);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isMe
              ? const Color(0xFFFFC107).withValues(alpha: 0.45)
              : borderColor,
        ),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.035),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 6, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: const Color(0xFFFFC107),
                  child: Text(
                    name.isNotEmpty ? name[0].toUpperCase() : 'U',
                    style: const TextStyle(
                      color: Colors.black87,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isMe ? '$label · You' : label,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: textColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 1),
                      Row(
                        children: [
                          Text(
                            displayTime,
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text('·', style: TextStyle(color: muted)),
                          ),
                          Icon(Icons.public, size: 12, color: muted),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!isMe)
                  IconButton(
                    icon: Icon(Icons.more_horiz, color: muted),
                    tooltip: 'Block user',
                    onPressed: userId.isEmpty
                        ? null
                        : () => _confirmAndBlockUser(
                              userId: userId,
                              label: label,
                            ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Text(
              msg,
              style: TextStyle(
                color: textColor,
                fontSize: 15.5,
                height: 1.35,
              ),
            ),
          ),
          if ((type != 'Any' && type.isNotEmpty) ||
              (loc != 'Any' && loc.isNotEmpty) ||
              (budget.isNotEmpty && budget != '0.00'))
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  if (type != 'Any' && type.isNotEmpty)
                    _infoChip(Icons.home_outlined, type, isMe),
                  if (loc != 'Any' && loc.isNotEmpty)
                    _infoChip(Icons.location_on_outlined, loc, isMe),
                  if (budget.isNotEmpty && budget != '0.00')
                    _infoChip(Icons.payments_outlined, 'K $budget', isMe),
                ],
              ),
            ),
          if (commentCount > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: GestureDetector(
                onTap: () => _showCommentsBottomSheet(req),
                child: Text(
                  commentCount == 1
                      ? '1 comment'
                      : '$commentCount comments',
                  style: TextStyle(
                    fontSize: 13,
                    color: muted,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          Divider(
            height: 1,
            thickness: 0.6,
            color: isDark ? Colors.white12 : Colors.grey.shade300,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: () => _showCommentsBottomSheet(req),
                    icon: Icon(
                      Icons.chat_bubble_outline,
                      size: 18,
                      color: muted,
                    ),
                    label: Text(
                      'Comment',
                      style: TextStyle(
                        color: muted,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: muted,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                if (!isMe)
                  Expanded(
                    child: TextButton.icon(
                      onPressed: () => _openPrivateHuntChat(req),
                      icon: Icon(
                        Icons.lock_outline,
                        size: 18,
                        color: muted,
                      ),
                      label: Text(
                        'Message',
                        style: TextStyle(
                          color: muted,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: muted,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (comments.isNotEmpty) ...[
            Divider(
              height: 1,
              thickness: 0.6,
              color: isDark ? Colors.white12 : Colors.grey.shade300,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...comments.take(2).map((c) {
                    String cName = (c['name'] ?? '').toString().trim();
                    final cRole = (c['role'] ?? '').toString();
                    if (cName.isEmpty) {
                      cName = cRole.isNotEmpty
                          ? cRole[0].toUpperCase() + cRole.substring(1)
                          : 'User';
                    }
                    final replyTo = (c['reply_to_name'] ?? '').toString().trim();
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: isDark
                                ? const Color(0xFF2C2C2C)
                                : Colors.grey.shade300,
                            child: Text(
                              cName[0].toUpperCase(),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white70 : Colors.black87,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? const Color(0xFF2C2C2C)
                                    : const Color(0xFFF0F2F5),
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    cName,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12.5,
                                      color: textColor,
                                    ),
                                  ),
                                  if (replyTo.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 1),
                                      child: Text(
                                        'Replying to $replyTo',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: muted,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 2),
                                  Text(
                                    c['comment']?.toString() ?? '',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      color: textColor,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                  if (comments.length > 2)
                    GestureDetector(
                      onTap: () => _showCommentsBottomSheet(req),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2, left: 4),
                        child: Text(
                          'View all $commentCount comments',
                          style: TextStyle(
                            fontSize: 13,
                            color: muted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoChip(IconData icon, String label, bool isMe) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      constraints: const BoxConstraints(maxWidth: 200),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF2C2C2C) : Colors.grey[100],
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: isDark ? Colors.white12 : Colors.grey[200]!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 10,
            color: isDark ? Colors.white54 : Colors.grey[700],
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 10,
                color: isDark ? Colors.white70 : Colors.grey[800],
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showCommentsBottomSheet(Map<String, dynamic> request) async {
    if (_isLoggedIn && _isClientRole) {
      final unlocked = await _ensureHouseHuntAccess();
      if (!unlocked || !mounted) return;
    }

    final existing = (request['comments'] is List)
        ? List<dynamic>.from(request['comments'] as List)
        : <dynamic>[];
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF1E1E1E)
          : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return _CommentsSheet(
          requestId: request['id'].toString(),
          requestOwnerId: request['user_id']?.toString() ?? '',
          currentUserId: _currentUserId,
          initialComments: existing,
          onCommentAdded: (newComment) {
            setState(() {
              final currentCount =
                  int.tryParse(request['comment_count']?.toString() ?? '0') ??
                  0;
              request['comment_count'] = currentCount + 1;
              if (request['comments'] == null) {
                request['comments'] = [];
              }
              request['comments'].insert(0, newComment);
            });
          },
          onCommentUpdated: (updated) {
            setState(() {
              final comments = (request['comments'] is List)
                  ? List<dynamic>.from(request['comments'] as List)
                  : <dynamic>[];
              final id = updated['id']?.toString() ?? '';
              for (var i = 0; i < comments.length; i++) {
                if (comments[i] is Map &&
                    comments[i]['id']?.toString() == id) {
                  comments[i] = {
                    ...Map<String, dynamic>.from(comments[i] as Map),
                    ...updated,
                  };
                  break;
                }
              }
              request['comments'] = comments;
            });
          },
          onCommentDeleted: (commentId) {
            setState(() {
              final comments = (request['comments'] is List)
                  ? List<dynamic>.from(request['comments'] as List)
                  : <dynamic>[];
              comments.removeWhere((c) {
                if (c is! Map) return false;
                final id = c['id']?.toString() ?? '';
                final parent = c['parent_id']?.toString() ?? '';
                return id == commentId || parent == commentId;
              });
              request['comments'] = comments;
              request['comment_count'] = comments.length;
            });
          },
        );
      },
    );
  }

  Future<void> _maybeShowCommentReplyPop(
    Map<String, dynamic> payload,
    String requestId,
  ) async {
    final me = _currentUserId.trim();
    if (me.isEmpty) return;

    final senderId = (payload['user_id'] ?? '').toString().trim();
    if (senderId.isEmpty || senderId == me) return;

    final notifyRaw = payload['notify_user_ids'];
    final notifyIds = <String>{};
    if (notifyRaw is List) {
      for (final id in notifyRaw) {
        final s = id.toString().trim();
        if (s.isNotEmpty) notifyIds.add(s);
      }
    }

    final requestOwner =
        (payload['request_owner_id'] ?? payload['poster_user_id'] ?? '')
            .toString()
            .trim();
    final parentUserId = (payload['parent_user_id'] ?? '').toString().trim();

    // Resolve owner from local feed if payload omitted it.
    String localOwner = requestOwner;
    if (localOwner.isEmpty) {
      for (final req in _requests) {
        if (req is Map && req['id']?.toString() == requestId) {
          localOwner = req['user_id']?.toString().trim() ?? '';
          break;
        }
      }
    }

    final isForMe = notifyIds.contains(me) ||
        me == localOwner ||
        (parentUserId.isNotEmpty && parentUserId == me);
    if (!isForMe) return;

    String name = (payload['name'] ?? '').toString().trim();
    final role = (payload['role'] ?? '').toString();
    if (name.isEmpty) name = 'Someone';
    if (role == 'dealer' && !name.contains('Dealer')) {
      name = '$name (Dealer)';
    }

    final text = (payload['comment'] ?? '').toString().trim();
    final parentId = (payload['parent_id'] ?? '').toString().trim();
    final isReply = parentId.isNotEmpty && parentId != '0';
    var body = isReply
        ? 'replied to your message'
        : 'replied to your house request';
    if (text.isNotEmpty) {
      body += ': ${text.length > 80 ? '${text.substring(0, 77)}...' : text}';
    }

    final id =
        payload['id']?.toString() ??
        'hr_c_${DateTime.now().millisecondsSinceEpoch}';

    try {
      await NotificationService.showPushNotification(
        id: 'house_hunt_reply_$id',
        title: name,
        body: body,
        data: {
          'type': 'house_hunt_reply',
          'request_id': requestId,
          'message': body,
          'body': body,
          'title': name,
        },
      );
    } catch (_) {}

    // Also refresh DB-backed notification poll shortly after.
    try {
      await NotificationService.forceCheckNow();
    } catch (_) {}
  }
}

class _CommentsSheet extends StatefulWidget {
  final String requestId;
  final String requestOwnerId;
  final String currentUserId;
  final List<dynamic> initialComments;
  final Function(Map<String, dynamic>) onCommentAdded;
  final Function(Map<String, dynamic>) onCommentUpdated;
  final Function(String) onCommentDeleted;

  const _CommentsSheet({
    required this.requestId,
    required this.requestOwnerId,
    required this.currentUserId,
    required this.onCommentAdded,
    required this.onCommentUpdated,
    required this.onCommentDeleted,
    this.initialComments = const [],
  });

  @override
  State<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<_CommentsSheet> {
  static const String _blockedUsersKey = 'tenant_blocked_users_v1';
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocus = FocusNode();
  List<dynamic> _comments = [];
  bool _isLoading = true;
  bool _isSending = false;
  Map<String, String> _blockedUsers = {};
  String? _replyToId;
  String? _replyToName;
  String? _editingCommentId;

  @override
  void initState() {
    super.initState();
    _comments = List<dynamic>.from(widget.initialComments);
    _isLoading = _comments.isEmpty;
    _init();
  }

  @override
  void dispose() {
    _commentController.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    await _loadBlockedUsers();
    await _loadComments();
  }

  Future<void> _loadBlockedUsers() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_blockedUsersKey) ?? const <String>[];
    final map = <String, String>{};
    for (final item in raw) {
      final parts = item.split('::');
      if (parts.isEmpty) continue;
      final id = parts[0].trim();
      if (id.isEmpty) continue;
      final label = parts.length > 1
          ? parts.sublist(1).join('::').trim()
          : 'Blocked user';
      map[id] = label.isEmpty ? 'Blocked user' : label;
    }
    if (!mounted) return;
    setState(() {
      _blockedUsers = map;
    });
  }

  Future<void> _saveBlockedUsers() async {
    final prefs = await SharedPreferences.getInstance();
    final list =
        _blockedUsers.entries.map((e) => '${e.key}::${e.value}').toList()
          ..sort();
    await prefs.setStringList(_blockedUsersKey, list);
  }

  bool _isBlockedUserId(String userId) {
    final id = userId.trim();
    if (id.isEmpty) return false;
    return _blockedUsers.containsKey(id);
  }

  Future<void> _confirmAndBlockUser({
    required String userId,
    required String label,
  }) async {
    final id = userId.trim();
    if (id.isEmpty) return;
    if (id == widget.currentUserId.trim()) return;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Block user'),
        content: Text(
          'Block $label?\n\nYou will no longer see their posts or comments in House Request.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Block'),
          ),
        ],
      ),
    );

    if (proceed != true) return;

    setState(() {
      _blockedUsers[id] = label;
      _comments.removeWhere((c) => c['user_id']?.toString().trim() == id);
    });
    await _saveBlockedUsers();
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('User blocked')));
  }

  Future<void> _loadComments() async {
    try {
      final comments = await ApiService.fetchRequestComments(widget.requestId);
      final filtered = comments
          .where((c) => !_isBlockedUserId('${c['user_id'] ?? ''}'))
          .toList();
      if (!mounted) return;
      setState(() {
        if (filtered.isNotEmpty || _comments.isEmpty) {
          _comments = filtered;
        }
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  Map<String, dynamic> _asMap(dynamic c) {
    if (c is Map<String, dynamic>) return c;
    if (c is Map) return Map<String, dynamic>.from(c);
    return <String, dynamic>{};
  }

  String _commentDisplayName(Map<String, dynamic> c) {
    String name = (c['name'] ?? '').toString().trim();
    final role = (c['role'] ?? '').toString();
    if (name.isEmpty) {
      name = role.isNotEmpty
          ? role[0].toUpperCase() + role.substring(1)
          : 'User';
    }
    return role == 'dealer' ? '$name · Dealer' : name;
  }

  String? _parentKey(dynamic parentId) {
    final raw = parentId?.toString().trim() ?? '';
    if (raw.isEmpty || raw == '0' || raw.toLowerCase() == 'null') return null;
    return raw;
  }

  List<Map<String, dynamic>> _normalizedComments() {
    return _comments
        .map(_asMap)
        .where((c) => (c['id']?.toString() ?? '').isNotEmpty ||
            (c['comment']?.toString() ?? '').isNotEmpty)
        .toList();
  }

  List<Map<String, dynamic>> _rootComments() {
    final all = _normalizedComments();
    final ids = all.map((c) => c['id']?.toString() ?? '').toSet();
    final roots = all.where((c) {
      final parent = _parentKey(c['parent_id']);
      // Treat as root if no parent, or parent is missing from list.
      return parent == null || !ids.contains(parent);
    }).toList();
    return roots;
  }

  List<Map<String, dynamic>> _repliesFor(String parentId) {
    return _normalizedComments()
        .where((c) => _parentKey(c['parent_id']) == parentId)
        .toList();
  }

  void _startReply(Map<String, dynamic> c) {
    setState(() {
      _editingCommentId = null;
      _replyToId = c['id']?.toString();
      _replyToName = _commentDisplayName(c);
    });
    _commentFocus.requestFocus();
  }

  void _startEdit(Map<String, dynamic> c) {
    setState(() {
      _replyToId = null;
      _replyToName = null;
      _editingCommentId = c['id']?.toString();
      _commentController.text = (c['comment'] ?? '').toString();
    });
    _commentFocus.requestFocus();
  }

  Future<void> _confirmDelete(Map<String, dynamic> c) async {
    final id = c['id']?.toString() ?? '';
    if (id.isEmpty) return;

    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete comment'),
        content: const Text('Delete this comment? Replies under it will also be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (proceed != true) return;

    try {
      await ApiService.deleteRequestComment(id);
      if (!mounted) return;
      setState(() {
        _comments.removeWhere((item) {
          final map = _asMap(item);
          final cid = map['id']?.toString() ?? '';
          final parent = _parentKey(map['parent_id']);
          return cid == id || parent == id;
        });
        if (_editingCommentId == id) {
          _editingCommentId = null;
          _commentController.clear();
        }
        if (_replyToId == id) {
          _replyToId = null;
          _replyToName = null;
        }
      });
      widget.onCommentDeleted(id);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Comment deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      try {
        Supabase.instance.client.channel('public-requests').sendBroadcastMessage(
              event: 'delete-comment',
              payload: {
                'id': id,
                'request_id': widget.requestId,
              },
            );
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: AppError.networkErrorMessage),
          ),
        ),
      );
    }
  }

  Future<void> _sendComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty || _isSending) return;

    if (widget.currentUserId.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Please login to comment.')));
      return;
    }

    // Edit mode
    if (_editingCommentId != null && _editingCommentId!.isNotEmpty) {
      setState(() => _isSending = true);
      try {
        final updated = await ApiService.editRequestComment(
          _editingCommentId!,
          text,
        );
        if (!mounted) return;
        final saved = Map<String, dynamic>.from(updated);
        setState(() {
          for (var i = 0; i < _comments.length; i++) {
            final map = _asMap(_comments[i]);
            if (map['id']?.toString() == _editingCommentId) {
              _comments[i] = {...map, ...saved, 'comment': text};
              break;
            }
          }
          _isSending = false;
          _editingCommentId = null;
        });
        _commentController.clear();
        _commentFocus.unfocus();
        widget.onCommentUpdated(saved);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Comment updated'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } catch (e) {
        if (!mounted) return;
        setState(() => _isSending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppError.userMessage(e, fallback: AppError.networkErrorMessage),
            ),
          ),
        );
      }
      return;
    }

    final replyParentId = _replyToId;
    final replyParentName = _replyToName;
    String? parentUserId;
    if (replyParentId != null && replyParentId.isNotEmpty) {
      for (final c in _normalizedComments()) {
        if (c['id']?.toString() == replyParentId) {
          parentUserId = c['user_id']?.toString();
          break;
        }
      }
    }

    setState(() => _isSending = true);
    try {
      final newComment = await ApiService.addRequestComment(
        widget.requestId,
        text,
        parentId: replyParentId,
      );
      if (!mounted) return;
      final saved = Map<String, dynamic>.from(newComment);
      if (replyParentId != null &&
          replyParentId.isNotEmpty &&
          (saved['parent_id'] == null ||
              saved['parent_id'].toString() == '0' ||
              saved['parent_id'].toString().isEmpty)) {
        saved['parent_id'] = replyParentId;
      }
      if (replyParentName != null &&
          replyParentName.isNotEmpty &&
          (saved['reply_to_name'] == null ||
              saved['reply_to_name'].toString().trim().isEmpty)) {
        saved['reply_to_name'] = replyParentName;
      }
      if ((saved['user_id']?.toString() ?? '').isEmpty) {
        saved['user_id'] = widget.currentUserId;
      }
      setState(() {
        _comments.insert(0, saved);
        _isSending = false;
        _replyToId = null;
        _replyToName = null;
      });
      _commentController.clear();
      _commentFocus.unfocus();
      widget.onCommentAdded(saved);

      final wasReply = replyParentId != null && replyParentId.isNotEmpty;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(wasReply ? 'Reply posted' : 'Comment posted'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );

      final notifyIds = <dynamic>[];
      final fromApi = saved['notify_user_ids'];
      if (fromApi is List) {
        notifyIds.addAll(fromApi);
      } else {
        if (widget.requestOwnerId.isNotEmpty &&
            widget.requestOwnerId != widget.currentUserId) {
          notifyIds.add(widget.requestOwnerId);
        }
        if (parentUserId != null &&
            parentUserId.isNotEmpty &&
            parentUserId != widget.currentUserId) {
          notifyIds.add(parentUserId);
        }
      }

      try {
        Supabase.instance.client.channel('public-requests').sendBroadcastMessage(
              event: 'new-comment',
              payload: {
                ...saved,
                'request_id': widget.requestId,
                'request_owner_id': widget.requestOwnerId,
                'parent_user_id': parentUserId ?? '',
                'notify_user_ids': notifyIds,
              },
            );
      } catch (_) {}
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppError.userMessage(e, fallback: AppError.networkErrorMessage),
          ),
        ),
      );
    }
  }

  Widget _buildCommentTile(
    Map<String, dynamic> c, {
    required bool isDark,
    required int depth,
  }) {
    final name = _commentDisplayName(c);
    final isMe = c['user_id'].toString() == widget.currentUserId;
    final userId = (c['user_id'] ?? '').toString().trim();
    final replyTo = (c['reply_to_name'] ?? '').toString().trim();
    final textColor = isDark ? Colors.white : Colors.black87;
    final muted = isDark ? Colors.white54 : const Color(0xFF65676B);
    final bubble = isDark ? const Color(0xFF3A3B3C) : const Color(0xFFF0F2F5);
    final id = c['id']?.toString() ?? '';
    final replies = id.isEmpty ? <Map<String, dynamic>>[] : _repliesFor(id);

    return Padding(
      padding: EdgeInsets.only(left: depth > 0 ? 44.0 : 0, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: depth > 0 ? 14 : 16,
                backgroundColor: isMe
                    ? const Color(0xFFFFC107)
                    : (isDark ? const Color(0xFF4E4F50) : Colors.grey.shade300),
                child: Text(
                  name.isNotEmpty ? name[0].toUpperCase() : 'U',
                  style: TextStyle(
                    color: isMe
                        ? Colors.black87
                        : (isDark ? Colors.white70 : Colors.black87),
                    fontSize: depth > 0 ? 11 : 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      decoration: BoxDecoration(
                        color: bubble,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              color: textColor,
                            ),
                          ),
                          if (replyTo.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 1),
                              child: Text(
                                'Replying to $replyTo',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: muted,
                                ),
                              ),
                            ),
                          const SizedBox(height: 2),
                          Text(
                            c['comment']?.toString() ?? '',
                            style: TextStyle(
                              fontSize: 14,
                              color: textColor,
                              height: 1.28,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 10, top: 4, bottom: 6),
                      child: Row(
                        children: [
                          Text(
                            _formatCommentTime(c['created_at']?.toString()),
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(width: 16),
                          GestureDetector(
                            onTap: () => _startReply(c),
                            child: Text(
                              'Reply',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: muted,
                              ),
                            ),
                          ),
                          if (isMe) ...[
                            const SizedBox(width: 16),
                            GestureDetector(
                              onTap: () => _startEdit(c),
                              child: Text(
                                'Edit',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: muted,
                                ),
                              ),
                            ),
                            const SizedBox(width: 16),
                            GestureDetector(
                              onTap: () => _confirmDelete(c),
                              child: Text(
                                'Delete',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.red.shade300
                                      : Colors.red.shade700,
                                ),
                              ),
                            ),
                          ],
                          if (!isMe) ...[
                            const SizedBox(width: 16),
                            GestureDetector(
                              onTap: userId.isEmpty
                                  ? null
                                  : () => _confirmAndBlockUser(
                                        userId: userId,
                                        label: name,
                                      ),
                              child: Text(
                                'Block',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? Colors.red.shade300
                                      : Colors.red.shade700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (replies.isNotEmpty)
            ...replies.map(
              (reply) => _buildCommentTile(
                reply,
                isDark: isDark,
                depth: depth + 1,
              ),
            ),
        ],
      ),
    );
  }

  String _formatCommentTime(String? raw) {
    try {
      final dt = DateTime.parse(raw ?? '').toLocal();
      final diff = DateTime.now().difference(dt);
      if (diff.inSeconds < 45) return 'Just now';
      if (diff.inMinutes < 60) return '${diff.inMinutes}m';
      if (diff.inHours < 24) return '${diff.inHours}h';
      if (diff.inDays < 7) return '${diff.inDays}d';
      return '${dt.day}/${dt.month}/${dt.year}';
    } catch (_) {
      return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final roots = _rootComments();
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: isDark ? Colors.white24 : Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Comments',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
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
                ],
              ),
            ),
            Divider(
              height: 1,
              color: isDark ? Colors.white12 : Colors.grey.shade200,
            ),
            Expanded(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: Color(0xFFFFC107),
                      ),
                    )
                  : _comments.isEmpty
                  ? Center(
                      child: Text(
                        'No comments yet. Be the first to reply!',
                        style: TextStyle(
                          color: isDark ? Colors.white70 : Colors.black54,
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                      itemCount: roots.length,
                      itemBuilder: (context, index) {
                        return _buildCommentTile(
                          roots[index],
                          isDark: isDark,
                          depth: 0,
                        );
                      },
                    ),
            ),
            if (_editingCommentId != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                color: isDark ? const Color(0xFF2C2C2C) : const Color(0xFFF0F2F5),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Editing comment',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white70 : Colors.black87,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _editingCommentId = null;
                          _commentController.clear();
                        });
                      },
                      child: Icon(
                        Icons.close,
                        size: 18,
                        color: isDark ? Colors.white54 : Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
            if (_replyToId != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                color: isDark ? const Color(0xFF2C2C2C) : const Color(0xFFF0F2F5),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Replying to $_replyToName',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isDark ? Colors.white70 : Colors.black87,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _replyToId = null;
                          _replyToName = null;
                        });
                      },
                      child: Icon(
                        Icons.close,
                        size: 18,
                        color: isDark ? Colors.white54 : Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: isDark ? Colors.white12 : Colors.grey.shade200,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _commentController,
                      focusNode: _commentFocus,
                      style: TextStyle(
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                      decoration: InputDecoration(
                        hintText: _editingCommentId != null
                            ? 'Edit your comment...'
                            : (_replyToId != null
                                ? 'Write a reply...'
                                : 'Write a comment...'),
                        hintStyle: TextStyle(
                          color: isDark ? Colors.white38 : Colors.black54,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                        filled: true,
                        fillColor: isDark
                            ? const Color(0xFF2C2C2C)
                            : const Color(0xFFF0F2F5),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFC107),
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      icon: _isSending
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black87,
                              ),
                            )
                          : Icon(
                              _editingCommentId != null
                                  ? Icons.check
                                  : Icons.send,
                              color: Colors.black87,
                            ),
                      onPressed: _isSending ? null : _sendComment,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

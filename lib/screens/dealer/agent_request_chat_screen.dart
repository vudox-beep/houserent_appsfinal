import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/api_service.dart';
import '../../services/house_hunt_firestore_chat.dart';
import '../../utils/app_error.dart';
import '../../widgets/tenant_pro_payment_sheet.dart';

/// Messenger-style House Hunt private chats (encrypted at rest + Firebase live).
class AgentRequestChatListScreen extends StatefulWidget {
  const AgentRequestChatListScreen({super.key, this.seekerMode = false});

  final bool seekerMode;

  @override
  State<AgentRequestChatListScreen> createState() =>
      _AgentRequestChatListScreenState();
}

class _AgentRequestChatListScreenState
    extends State<AgentRequestChatListScreen> {
  static const _brown = Color(0xFF5A3D31);
  static const _blue = Color(0xFF0084FF);

  bool _loading = true;
  String? _error;
  List<dynamic> _requests = [];
  bool _needsPayment = false;
  String _role = '';
  String _userId = '';

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    final prefs = await SharedPreferences.getInstance();
    _role = (prefs.getString('role') ?? '').toLowerCase().trim();
    if (_role == 'tenant') _role = 'user';
    _userId = (prefs.getString('user_id') ?? prefs.getString('id') ?? '')
        .toString();
    await _load();
  }

  bool get _isSeeker => widget.seekerMode || _role == 'user';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _needsPayment = false;
    });
    try {
      final action = _isSeeker ? 'list_my_threads' : 'list_requests';
      final res = await ApiService.agentRequestChat(action: action);
      if (!mounted) return;
      if (res['code']?.toString() == 'TENANT_PAYMENT_REQUIRED') {
        setState(() {
          _needsPayment = true;
          _loading = false;
          _requests = [];
          _error = res['message']?.toString();
        });
        return;
      }
      if (res['status'] == 'success') {
        final rawList = List<dynamic>.from((res['data'] as List?) ?? []);
        rawList.sort((a, b) {
          final ma = a is Map ? a : const <String, dynamic>{};
          final mb = b is Map ? b : const <String, dynamic>{};
          final aReplied =
              ma['has_replied'] == true ||
              (int.tryParse('${ma['reply_count'] ?? 0}') ?? 0) > 0 ||
              (ma['last_message'] ?? '').toString().trim().isNotEmpty;
          final bReplied =
              mb['has_replied'] == true ||
              (int.tryParse('${mb['reply_count'] ?? 0}') ?? 0) > 0 ||
              (mb['last_message'] ?? '').toString().trim().isNotEmpty;
          if (aReplied != bReplied) return aReplied ? -1 : 1;
          final aUnread = int.tryParse('${ma['unread'] ?? 0}') ?? 0;
          final bUnread = int.tryParse('${mb['unread'] ?? 0}') ?? 0;
          if ((aUnread > 0) != (bUnread > 0)) return aUnread > 0 ? -1 : 1;
          final aTs =
              int.tryParse('${ma['last_at_unix'] ?? ma['created_at_unix'] ?? 0}') ?? 0;
          final bTs =
              int.tryParse('${mb['last_at_unix'] ?? mb['created_at_unix'] ?? 0}') ?? 0;
          return bTs.compareTo(aTs);
        });
        setState(() {
          _requests = rawList;
          _loading = false;
        });
      } else {
        setState(() {
          _error = res['message']?.toString() ?? 'Could not load chats.';
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = AppError.userMessage(e, fallback: 'Could not load chats.');
        _loading = false;
      });
    }
  }

  Future<void> _openPaymentThenReload() async {
    if (_userId.isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      _userId = prefs.getString('user_id') ?? prefs.getString('id') ?? '';
    }
    if (_userId.isEmpty) return;

    final profile = await ApiService.getProfile();
    final uid =
        profile['id']?.toString() ??
        profile['user']?['id']?.toString() ??
        _userId;
    if (!mounted) return;
    final paidResult = await TenantProPaymentSheet.show(
      context: context,
      userId: uid,
      initialPhone: profile['phone']?.toString() ?? '',
      initialEmail: profile['email']?.toString() ?? '',
      initialName: profile['name']?.toString() ?? 'Tenant',
    );

    var paid = paidResult == true;
    if (!paid) {
      for (var i = 0; i < 4; i++) {
        paid = await ApiService.hasTenantProAccess(userId: uid);
        if (paid) break;
        await Future.delayed(Duration(milliseconds: 700 * (i + 1)));
      }
    }
    if (paid && mounted) await _load();
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  String _timeLabel(Map<String, dynamic> r) {
    final unix = int.tryParse('${r['last_at_unix'] ?? r['created_at_unix'] ?? ''}');
    DateTime? dt;
    if (unix != null && unix > 0) {
      dt = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
    } else {
      final raw = (r['last_at'] ?? r['created_at'] ?? '').toString();
      dt = DateTime.tryParse(raw.replaceFirst(' ', 'T'));
    }
    if (dt == null) return '';
    final local = dt.toLocal();
    final now = DateTime.now();
    final diff = now.difference(local);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) {
      return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    }
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${local.day}/${local.month}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF121212) : Colors.white;
    final muted = isDark ? Colors.white54 : const Color(0xFF65676B);
    final titleColor = isDark ? Colors.white : const Color(0xFF050505);

    if (_loading) {
      return ColoredBox(
        color: bg,
        child: const Center(child: CircularProgressIndicator(color: _blue)),
      );
    }

    if (_needsPayment) {
      return ColoredBox(
        color: bg,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: _blue.withOpacity(0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.lock_outline, size: 36, color: _blue),
                ),
                const SizedBox(height: 16),
                Text(
                  'Unlock Hunt chat',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 20,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _error ??
                      'Tenant Pro unlocks encrypted private replies — same plan as posting on House Hunt.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, height: 1.4),
                ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _blue,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                    onPressed: _openPaymentThenReload,
                    child: const Text(
                      'Subscribe · unlock',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return ColoredBox(
      color: bg,
      child: RefreshIndicator(
        color: _blue,
        onRefresh: _load,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
          itemCount: 1 + (_error != null ? 1 : 0) + (_requests.isEmpty ? 1 : _requests.length),
          itemBuilder: (context, index) {
            var i = index;
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Text(
                  _isSeeker ? 'Messages' : 'House Hunt',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: titleColor,
                    letterSpacing: -0.5,
                  ),
                ),
              );
            }
            i -= 1;
            if (_error != null) {
              if (i == 0) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(_error!, style: const TextStyle(color: Colors.red)),
                );
              }
              i -= 1;
            }
            if (_requests.isEmpty) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(32, 48, 32, 24),
                child: Column(
                  children: [
                    Icon(Icons.chat_bubble_outline, size: 56, color: muted),
                    const SizedBox(height: 14),
                    Text(
                      _isSeeker ? 'No messages yet' : 'No house-hunt chats yet',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 18,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _isSeeker
                          ? 'Tap Message on a House Hunt post, or wait for a landlord to message you.'
                          : 'Open a house-hunt request to start a private chat.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted, height: 1.4),
                    ),
                  ],
                ),
              );
            }

            final r = Map<String, dynamic>.from(_requests[i] as Map);
            final unread = int.tryParse('${r['unread'] ?? 0}') ?? 0;
            final peerName =
                (r['peer_name'] ?? r['seeker_name'] ?? 'Contact').toString();
            final peerId = int.tryParse('${r['peer_user_id'] ?? 0}') ?? 0;
            final title =
                (r['title'] ?? r['message'] ?? 'Request #${r['id']}').toString();
            final last = (r['last_message'] ?? '').toString().trim();
            final preview = last.isNotEmpty
                ? last
                : (r['location']?.toString().isNotEmpty == true
                    ? r['location'].toString()
                    : 'Say hello…');
            final time = _timeLabel(r);

            return InkWell(
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AgentRequestChatScreen(
                      requestId: int.parse('${r['id'] ?? r['request_id']}'),
                      title: title,
                      peerName: peerName,
                      peerUserId: peerId > 0 ? peerId : null,
                      onPaymentRequired: _openPaymentThenReload,
                    ),
                  ),
                );
                _load();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: unread > 0
                          ? _blue
                          : (isDark ? const Color(0xFF3A3B3C) : const Color(0xFFE4E6EB)),
                      foregroundColor:
                          unread > 0 ? Colors.white : (isDark ? Colors.white70 : _brown),
                      child: Text(
                        _initials(peerName),
                        style: const TextStyle(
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
                              Expanded(
                                child: Text(
                                  peerName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: unread > 0
                                        ? FontWeight.w800
                                        : FontWeight.w700,
                                    fontSize: 16,
                                    color: titleColor,
                                  ),
                                ),
                              ),
                              if (time.isNotEmpty)
                                Text(
                                  time,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: unread > 0 ? _blue : muted,
                                    fontWeight: unread > 0
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: muted),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  preview,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: unread > 0 ? titleColor : muted,
                                    fontWeight: unread > 0
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                              if (unread > 0) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _blue,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    unread > 9 ? '9+' : '$unread',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ],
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
    );
  }
}

class AgentRequestChatScreen extends StatefulWidget {
  const AgentRequestChatScreen({
    super.key,
    required this.requestId,
    required this.title,
    required this.peerName,
    this.peerUserId,
    this.onPaymentRequired,
  });

  final int requestId;
  final String title;
  final String peerName;
  final int? peerUserId;
  final Future<void> Function()? onPaymentRequired;

  @override
  State<AgentRequestChatScreen> createState() => _AgentRequestChatScreenState();
}

class _AgentRequestChatScreenState extends State<AgentRequestChatScreen> {
  static const _blue = Color(0xFF0084FF);
  static const _brown = Color(0xFF5A3D31);

  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  List<dynamic> _messages = [];
  bool _loading = true;
  bool _sending = false;
  bool _needsPayment = false;
  bool _pollInFlight = false;
  bool _realtimeConnected = false;
  bool _requestExpanded = true;
  int? _myId;
  int? _peerId;
  int _maxId = 0;
  String _requestText = '';
  String _requestLocation = '';
  Map<String, dynamic>? _replyingTo;
  Timer? _poll;
  StreamSubscription<List<Map<String, dynamic>>>? _fsSub;

  @override
  void initState() {
    super.initState();
    _peerId = widget.peerUserId;
    _requestText = widget.title.trim();
    _init();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    _myId = int.tryParse(
      prefs.getString('user_id') ?? prefs.getString('id') ?? '',
    );
    await _load();
    _attachFirestore();
    _poll = Timer.periodic(
      const Duration(seconds: 12),
      (_) => _load(silent: true),
    );
  }

  void _attachFirestore() {
    _fsSub?.cancel();
    final me = _myId ?? 0;
    final peer = _peerId ?? 0;
    if (me < 1 || peer < 1 || widget.requestId < 1) return;
    // Optional realtime only — MySQL poll is the source of truth.
    // Project may not have Firestore enabled yet (NOT_FOUND); ignore quietly.
    try {
      _fsSub = HouseHuntFirestoreChat.watchMessages(
        requestId: widget.requestId,
        myUserId: me,
        peerUserId: peer,
      ).listen(
        (rows) {
          if (!mounted || _needsPayment) return;
          if (rows.isEmpty) return;
          setState(() {
            _realtimeConnected = true;
            final existing = {
              for (final m in _messages)
                int.tryParse('${(m as Map)['id'] ?? 0}') ?? 0,
            };
            for (final m in rows) {
              final id = int.tryParse('${m['id'] ?? 0}') ?? 0;
              if (id < 1 || existing.contains(id)) continue;
              _messages.add(m);
              existing.add(id);
              if (id > _maxId) _maxId = id;
            }
            if (_messages.isEmpty && rows.isNotEmpty) {
              _messages = List<dynamic>.from(rows);
              for (final m in rows) {
                final id = int.tryParse('${m['id'] ?? 0}') ?? 0;
                if (id > _maxId) _maxId = id;
              }
            }
            _loading = false;
          });
          _scrollToEnd();
        },
        onError: (_) {
          _fsSub?.cancel();
          _fsSub = null;
          if (mounted) setState(() => _realtimeConnected = false);
        },
        cancelOnError: true,
      );
    } catch (_) {
      _realtimeConnected = false;
    }
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _fsSub?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String _formatMsgTime(Map<String, dynamic> m) {
    final unix = int.tryParse('${m['created_at_unix'] ?? ''}');
    DateTime? dt;
    if (unix != null && unix > 0) {
      dt = DateTime.fromMillisecondsSinceEpoch(unix * 1000);
    } else {
      final raw = (m['created_at'] ?? m['created_at_iso'] ?? '').toString();
      dt = DateTime.tryParse(raw.replaceFirst(' ', 'T'));
    }
    if (dt == null) return '';
    final local = dt.toLocal();
    return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return (parts.first[0] + parts.last[0]).toUpperCase();
  }

  Future<void> _load({bool silent = false}) async {
    if (silent && _pollInFlight) return;
    _pollInFlight = true;
    try {
      final extra = <String, dynamic>{
        'request_id': widget.requestId,
        'mark_read': silent && _maxId > 0 ? 0 : 1,
      };
      if (_peerId != null && _peerId! > 0) extra['peer_id'] = _peerId;
      if (silent && _maxId > 0) extra['after_id'] = _maxId;

      final res = await ApiService.agentRequestChat(
        action: 'get_messages',
        extra: extra,
      );
      if (!mounted) return;
      if (res['code']?.toString() == 'TENANT_PAYMENT_REQUIRED') {
        setState(() {
          _needsPayment = true;
          _loading = false;
        });
        return;
      }
      if (res['status'] != 'success') {
        if (!silent) {
          setState(() => _loading = false);
          final msg = res['message']?.toString() ?? 'Could not load messages';
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
        }
        return;
      }
      final peerFromApi = int.tryParse('${res['peer_user_id'] ?? 0}') ?? 0;
      final batch = (res['data'] as List?) ?? [];
      final apiMax = int.tryParse('${res['max_id'] ?? 0}') ?? 0;
      final incremental = res['incremental'] == true || (silent && _maxId > 0);
      final fullReq = (res['request_message'] ?? res['request_preview'] ?? '')
          .toString()
          .trim();
      final loc = (res['request_location'] ?? '').toString().trim();

      setState(() {
        if (incremental) {
          final existingIds = {
            for (final m in _messages)
              int.tryParse('${(m as Map)['id'] ?? 0}') ?? 0,
          };
          for (final raw in batch) {
            final m = Map<String, dynamic>.from(raw as Map);
            final id = int.tryParse('${m['id'] ?? 0}') ?? 0;
            if (id > 0 && !existingIds.contains(id)) _messages.add(m);
          }
        } else {
          _messages = batch;
        }
        if (apiMax > _maxId) _maxId = apiMax;
        if (fullReq.isNotEmpty) _requestText = fullReq;
        if (loc.isNotEmpty) _requestLocation = loc;
        _loading = false;
        _needsPayment = false;
        final peerChanged = peerFromApi > 0 && peerFromApi != _peerId;
        if (peerFromApi > 0) _peerId = peerFromApi;
        if (peerChanged || (_fsSub == null && _peerId != null && _peerId! > 0)) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _attachFirestore());
        }
      });
      if (batch.isNotEmpty) _scrollToEnd();
    } catch (e) {
      if (mounted && !silent) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppError.userMessage(e))),
        );
      }
    } finally {
      _pollInFlight = false;
    }
  }

  void _setReply(Map<String, dynamic> m) {
    HapticFeedback.selectionClick();
    setState(() => _replyingTo = m);
    _focus.requestFocus();
  }

  Future<void> _send() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _sending) return;
    final reply = _replyingTo;
    setState(() => _sending = true);
    try {
      final extra = <String, dynamic>{
        'request_id': widget.requestId,
        'message': text,
      };
      if (_peerId != null && _peerId! > 0) extra['peer_id'] = _peerId;
      if (reply != null) {
        final rid = int.tryParse('${reply['id'] ?? 0}') ?? 0;
        if (rid > 0) {
          extra['reply_to_id'] = rid;
          final preview = (reply['message'] ?? '').toString().trim();
          if (preview.isNotEmpty) {
            extra['reply_preview'] =
                preview.length > 120 ? '${preview.substring(0, 117)}…' : preview;
          }
        }
      }
      final res = await ApiService.agentRequestChat(
        action: 'send_message',
        extra: extra,
      );
      if (res['code']?.toString() == 'TENANT_PAYMENT_REQUIRED') {
        setState(() => _needsPayment = true);
        if (widget.onPaymentRequired != null) {
          await widget.onPaymentRequired!();
          await _load();
        }
        return;
      }
      if (res['status'] == 'success') {
        _ctrl.clear();
        setState(() => _replyingTo = null);
        final sent = res['data'];
        if (sent is Map) {
          final m = Map<String, dynamic>.from(sent);
          final id = int.tryParse('${m['id'] ?? 0}') ?? 0;
          setState(() {
            _messages.add(m);
            if (id > _maxId) _maxId = id;
          });
          _scrollToEnd();
        } else {
          await _load();
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res['message']?.toString() ?? 'Send failed')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(AppError.userMessage(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _bubble(Map<String, dynamic> m, bool mine, bool isDark) {
    final replyPreview = (m['reply_preview'] ?? '').toString().trim();
    final body = (m['message'] ?? '').toString();
    final time = _formatMsgTime(m);
    final bubbleColor = mine
        ? _blue
        : (isDark ? const Color(0xFF3A3B3C) : const Color(0xFFE4E6EB));
    final textColor = mine ? Colors.white : (isDark ? Colors.white : Colors.black87);
    final quoteBg = mine
        ? Colors.white.withOpacity(0.18)
        : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06));
    final maxBubble = MediaQuery.sizeOf(context).width * 0.88;

    return GestureDetector(
      onLongPress: () => _setReply(m),
      onDoubleTap: () => _setReply(m),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          constraints: BoxConstraints(maxWidth: maxBubble),
          decoration: BoxDecoration(
            color: bubbleColor,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mine ? 18 : 4),
              bottomRight: Radius.circular(mine ? 4 : 18),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (replyPreview.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                  decoration: BoxDecoration(
                    color: quoteBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border(
                      left: BorderSide(
                        color: mine ? Colors.white70 : _blue,
                        width: 3,
                      ),
                    ),
                  ),
                  child: Text(
                    replyPreview,
                    softWrap: true,
                    style: TextStyle(
                      color: textColor.withOpacity(0.85),
                      fontSize: 12.5,
                      height: 1.3,
                    ),
                  ),
                ),
              // Full message body — wraps to bubble width, never clipped.
              Text(
                body,
                softWrap: true,
                style: TextStyle(
                  color: textColor,
                  fontSize: 15.5,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (time.isNotEmpty)
                    Text(
                      time,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: textColor.withOpacity(0.65),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => _setReply(m),
                    child: Text(
                      'Reply',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: textColor.withOpacity(0.8),
                        fontWeight: FontWeight.w700,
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
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF121212) : const Color(0xFFF0F2F5);
    final barBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: barBg,
        foregroundColor: isDark ? Colors.white : _brown,
        elevation: 0.4,
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: _blue,
              foregroundColor: Colors.white,
              child: Text(
                _initials(widget.peerName),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.peerName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF050505),
                    ),
                  ),
                  Text(
                    _realtimeConnected ? 'Active now · encrypted' : 'Encrypted chat',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: _realtimeConnected
                          ? const Color(0xFF31A24C)
                          : (isDark ? Colors.white54 : const Color(0xFF65676B)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: _needsPayment
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock, size: 40, color: _blue),
                    const SizedBox(height: 12),
                    const Text(
                      'Pay Tenant Pro to open this chat',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _blue,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(22),
                        ),
                      ),
                      onPressed: () async {
                        if (widget.onPaymentRequired != null) {
                          await widget.onPaymentRequired!();
                        }
                        await _load();
                      },
                      child: const Text('Subscribe · unlock'),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                if (_requestText.trim().isNotEmpty)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                    decoration: BoxDecoration(
                      color: isDark
                          ? Colors.white.withOpacity(0.06)
                          : Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark
                            ? Colors.white12
                            : const Color(0xFFE4E6EB),
                      ),
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(
                          () => _requestExpanded = !_requestExpanded,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.home_work_outlined,
                                    size: 16,
                                    color: isDark
                                        ? Colors.white70
                                        : _brown,
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'House Hunt request',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: isDark
                                            ? Colors.white70
                                            : _brown,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    _requestExpanded
                                        ? Icons.expand_less
                                        : Icons.expand_more,
                                    size: 20,
                                    color: isDark
                                        ? Colors.white54
                                        : const Color(0xFF65676B),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _requestText,
                                softWrap: true,
                                maxLines: _requestExpanded ? null : 3,
                                overflow: _requestExpanded
                                    ? TextOverflow.visible
                                    : TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  height: 1.4,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF050505),
                                ),
                              ),
                              if (_requestLocation.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  _requestLocation,
                                  softWrap: true,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.3,
                                    fontWeight: FontWeight.w500,
                                    color: isDark
                                        ? Colors.white60
                                        : const Color(0xFF65676B),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: _loading
                      ? const Center(
                          child: CircularProgressIndicator(color: _blue),
                        )
                      : _messages.isEmpty
                          ? Center(
                              child: Text(
                                'Say hi — long-press any message to reply',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white54
                                      : const Color(0xFF65676B),
                                ),
                              ),
                            )
                          : ListView.builder(
                              controller: _scroll,
                              padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
                              itemCount: _messages.length,
                              itemBuilder: (context, i) {
                                final m = Map<String, dynamic>.from(
                                  _messages[i] as Map,
                                );
                                final senderId =
                                    int.tryParse('${m['sender_id'] ?? 0}') ?? 0;
                                final mine = _myId != null
                                    ? senderId == _myId
                                    : m['sender_name']?.toString() !=
                                        widget.peerName;
                                return _bubble(m, mine, isDark);
                              },
                            ),
                ),
                if (_replyingTo != null)
                  Container(
                    color: barBg,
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
                              const Text(
                                'Replying',
                                style: TextStyle(
                                  color: _blue,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                (_replyingTo!['message'] ?? '').toString(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: isDark
                                      ? Colors.white70
                                      : const Color(0xFF65676B),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => setState(() => _replyingTo = null),
                          icon: Icon(
                            Icons.close,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                      ],
                    ),
                  ),
                SafeArea(
                  top: false,
                  child: Container(
                    color: barBg,
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _ctrl,
                            focusNode: _focus,
                            minLines: 1,
                            maxLines: 8,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: InputDecoration(
                              hintText: 'Aa',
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
    );
  }
}

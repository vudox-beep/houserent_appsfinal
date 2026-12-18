import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';

/// Persistent FIFO retry queue for Flutter app actions (e.g. House Hunt messages,
/// property status updates) when the user briefly loses internet connection.
class RequestQueueService {
  RequestQueueService._();

  static final RequestQueueService instance = RequestQueueService._();

  static const _storageKey = 'hr_offline_action_queue_v1';
  static const int _maxAttempts = 5;

  bool _flushing = false;
  StreamSubscription<List<ConnectivityResult>>? _connSub;

  /// Starts listening for network reconnection to auto-flush queued actions.
  void startListening() {
    if (_connSub != null) return;
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      final online = results.any((r) => r != ConnectivityResult.none);
      if (online) {
        unawaited(flush());
      }
    });
  }

  Future<void> dispose() async {
    await _connSub?.cancel();
    _connSub = null;
  }

  /// Adds an action to the persistent queue and triggers a background flush.
  Future<void> enqueue({
    required String type,
    required Map<String, dynamic> payload,
  }) async {
    startListening();
    final prefs = await SharedPreferences.getInstance();
    final items = _decodeList(prefs.getString(_storageKey));
    items.add({
      'id': '${DateTime.now().millisecondsSinceEpoch}_${items.length}',
      'type': type,
      'payload': payload,
      'attempts': 0,
      'queued_at': DateTime.now().toIso8601String(),
    });
    await prefs.setString(_storageKey, jsonEncode(items));
    unawaited(flush());
  }

  Future<int> pendingCount() async {
    final prefs = await SharedPreferences.getInstance();
    return _decodeList(prefs.getString(_storageKey)).length;
  }

  /// Processes queued actions in FIFO order; retries failed ones up to [_maxAttempts].
  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final items = _decodeList(prefs.getString(_storageKey));
      if (items.isEmpty) return;

      final remaining = <Map<String, dynamic>>[];
      for (final item in items) {
        final type = (item['type'] ?? '').toString();
        final payload = item['payload'] is Map
            ? Map<String, dynamic>.from(item['payload'] as Map)
            : <String, dynamic>{};
        final attempts = (item['attempts'] is int)
            ? item['attempts'] as int
            : int.tryParse('${item['attempts'] ?? 0}') ?? 0;

        try {
          await _execute(type, payload);
        } catch (_) {
          if (attempts + 1 < _maxAttempts) {
            item['attempts'] = attempts + 1;
            remaining.add(item);
          }
        }
      }
      await prefs.setString(_storageKey, jsonEncode(remaining));
    } finally {
      _flushing = false;
    }
  }

  Future<void> _execute(String type, Map<String, dynamic> payload) async {
    switch (type) {
      case 'hunt_chat_message':
        final res = await ApiService.agentRequestChat(
          action: 'send_message',
          requestId: int.tryParse('${payload['request_id'] ?? ''}'),
          peerId: int.tryParse('${payload['peer_id'] ?? ''}'),
          message: (payload['message'] ?? '').toString(),
        );
        if (res['status'] != 'success') {
          throw Exception(res['message'] ?? 'Retry failed');
        }
        return;

      case 'update_property_status':
        final res = await ApiService.updatePropertyStatus(
          (payload['property_id'] ?? '').toString(),
          (payload['status'] ?? '').toString(),
        );
        if (res['status'] != 'success') {
          throw Exception(res['message'] ?? 'Status retry failed');
        }
        return;

      default:
        return;
    }
  }

  List<Map<String, dynamic>> _decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return <Map<String, dynamic>>[];
  }
}

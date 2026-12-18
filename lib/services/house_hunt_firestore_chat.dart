import 'package:cloud_firestore/cloud_firestore.dart';

/// Realtime House Hunt private chat via Firebase Firestore.
/// PHP writes on send (`firestore_chat_sync.php`); the app listens here.
class HouseHuntFirestoreChat {
  HouseHuntFirestoreChat._();

  static const collection = 'house_hunt_chats';

  static String threadId({
    required int requestId,
    required int userA,
    required int userB,
  }) {
    final min = userA < userB ? userA : userB;
    final max = userA < userB ? userB : userA;
    return 'r${requestId}_u${min}_u$max';
  }

  /// Live stream of messages for one 1:1 thread (newest last).
  static Stream<List<Map<String, dynamic>>> watchMessages({
    required int requestId,
    required int myUserId,
    required int peerUserId,
  }) {
    final id = threadId(
      requestId: requestId,
      userA: myUserId,
      userB: peerUserId,
    );
    return FirebaseFirestore.instance
        .collection(collection)
        .doc(id)
        .collection('messages')
        .orderBy('created_at_unix')
        .snapshots()
        .map((snap) {
          return snap.docs.map((d) {
            final data = d.data();
            final replyTo = int.tryParse('${data['reply_to_id'] ?? 0}') ?? 0;
            final replyPreview = data['reply_preview']?.toString().trim() ?? '';
            return {
              'id': int.tryParse('${data['id'] ?? d.id}') ?? 0,
              'request_id':
                  int.tryParse('${data['request_id'] ?? requestId}') ??
                  requestId,
              'sender_id': int.tryParse('${data['sender_id'] ?? 0}') ?? 0,
              'receiver_id': int.tryParse('${data['receiver_id'] ?? 0}') ?? 0,
              'sender_name': data['sender_name']?.toString() ?? '',
              'message': data['message']?.toString() ?? '',
              'is_read': int.tryParse('${data['is_read'] ?? 0}') ?? 0,
              'reply_to_id': replyTo > 0 ? replyTo : null,
              'reply_preview': replyPreview.isNotEmpty ? replyPreview : null,
              'created_at': data['created_at']?.toString() ?? '',
              'created_at_iso': data['created_at_iso']?.toString() ?? '',
              'created_at_unix':
                  int.tryParse('${data['created_at_unix'] ?? 0}') ?? 0,
            };
          }).toList();
        });
  }
}

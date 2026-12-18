import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../dealer/agent_request_chat_screen.dart';

/// Tenant House Hunt messages — Messenger-style inbox, tenant brand chrome.
class TenantHuntChatScreen extends StatelessWidget {
  const TenantHuntChatScreen({super.key, this.embedded = false});

  /// When true (dashboard tab), hide the outer AppBar — parent already has one.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    const brown = Color(0xFF5A3D31);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final body = ColoredBox(
      color: isDark ? const Color(0xFF121212) : Colors.white,
      child: const AgentRequestChatListScreen(seekerMode: true),
    );

    if (embedded) return body;

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF121212) : Colors.white,
      appBar: AppBar(
        backgroundColor: brown,
        foregroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Messages',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go('/tenant-dashboard');
            }
          },
        ),
        actions: [
          IconButton(
            tooltip: 'House Hunt feed',
            icon: const Icon(Icons.campaign_outlined),
            onPressed: () => context.push('/tenant-requests'),
          ),
        ],
      ),
      body: body,
    );
  }
}

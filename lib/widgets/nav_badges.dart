import 'package:flutter/material.dart';

/// Bottom-nav icon with a red count badge (House Request / Alerts).
class NavBadgeIcon extends StatelessWidget {
  const NavBadgeIcon({
    super.key,
    required this.icon,
    required this.activeIcon,
    required this.active,
    this.count = 0,
    this.color,
  });

  final IconData icon;
  final IconData activeIcon;
  final bool active;
  final int count;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final child = Icon(active ? activeIcon : icon, color: color);
    if (count <= 0) return child;

    final label = count > 99 ? '99+' : '$count';
    return Badge(
      backgroundColor: const Color(0xFFE53935),
      textColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      label: Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          height: 1.1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.only(right: 2, top: 2),
        child: child,
      ),
    );
  }
}

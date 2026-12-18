import 'package:flutter/material.dart';

class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 42});

  static const String assetPath =
      'assets/images/1e0cdcd7-6334-49dd-9cda-28d2d6930619.png';

  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.22),
      child: Image.asset(
        assetPath,
        width: size,
        height: size,
        fit: BoxFit.cover,
        semanticLabel: 'HouseRent Africa logo',
        errorBuilder: (context, error, stackTrace) {
          return SizedBox(
            width: size,
            height: size,
            child: Icon(
              Icons.home_work_rounded,
              size: size * 0.72,
              color: const Color(0xFF5A3D31),
            ),
          );
        },
      ),
    );
  }
}

class AppBrand extends StatelessWidget {
  const AppBrand({
    super.key,
    this.logoSize = 34,
    this.textColor,
    this.fontSize = 20,
    this.showName = true,
    this.compact = false,
  });

  final double logoSize;
  final Color? textColor;
  final double fontSize;
  final bool showName;
  /// Slightly smaller type for crowded app bars.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final size = compact ? (logoSize * 0.9).clamp(26.0, 34.0) : logoSize;
    final textSize = compact ? (fontSize * 0.9).clamp(15.0, 18.0) : fontSize;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppLogo(size: size),
        if (showName) ...[
          SizedBox(width: compact ? 6 : 8),
          // Keep the app name visible — avoid Flexible(min Row) which can
          // collapse the label to zero width under crowded AppBar actions.
          Text(
            'HouseRent Africa',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: TextStyle(
              color: textColor,
              fontSize: textSize,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.5,
              height: 1.1,
            ),
          ),
        ],
      ],
    );
  }
}

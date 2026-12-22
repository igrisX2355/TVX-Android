import 'package:flutter/material.dart';
import 'browse.dart';

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.style,
    required this.name,
    this.radius = 24,
  });
  final String style;
  final String? name;
  final double radius;

  @override
  Widget build(BuildContext context) {
    if (style == 'person') {
      return CircleAvatar(
        radius: radius,
        child: Icon(Icons.person_outline, size: radius),
      );
    }
    if (style == 'initials') {
      final value = (name ?? 'Guest').trim();
      return CircleAvatar(
        radius: radius,
        backgroundColor: const Color(0xff243653),
        child: Text(
          value.isEmpty ? 'G' : value.substring(0, 1).toUpperCase(),
          style: TextStyle(fontSize: radius, color: Colors.white),
        ),
      );
    }
    return CircleAvatar(
      radius: radius,
      backgroundColor: const Color(0xff243653),
      child: CustomPaint(
        size: Size.square(radius * 1.35),
        painter: TerminalMark(),
      ),
    );
  }
}

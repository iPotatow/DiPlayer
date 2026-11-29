import 'package:flutter/material.dart';

const paper = Color(0xfff2f2f7);
const surface = Color(0xfff6f7fb);
const ink = Color(0xff1c1c1e);
const muted = Color(0xff54545c);
const accent = Color(0xff0088ff);
const accentInk = Color(0xff005eb8);
const accentOutline = accentInk;
const selected = Color(0xffddeaff);
const highlight = Color(0xffe7effb);
const line = Color(0xffd1d1d6);
BoxDecoration relief(
  double radius, {
  Color color = surface,
  bool pressed = false,
}) => BoxDecoration(
  color: color,
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: pressed ? line : Colors.white),
  boxShadow: pressed
      ? const []
      : const [
          BoxShadow(color: Colors.white, blurRadius: 5, offset: Offset(-2, -2)),
          BoxShadow(
            color: Color(0x33717e99),
            blurRadius: 6,
            offset: Offset(2, 3),
          ),
        ],
);

class ReliefPanel extends StatelessWidget {
  const ReliefPanel({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 20,
    super.key,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: relief(radius),
    child: Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    ),
  );
}

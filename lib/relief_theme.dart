import 'package:flutter/material.dart';

const paper = Color(0xfff2f2f7);
const windowBackdrop = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xfff6fafc), Color(0xffe8f5f7)],
  ),
);
const surface = Color(0xfff6f7fb);
const ink = Color(0xff1c1c1e);
const muted = Color(0xff54545c);
// Motrix dashboard upload color from hsl(243 96% 66%).
const accent = Color(0xff5d55fc);
const accentInk = Color(0xff4438c5);
const accentOutline = accentInk;
const selected = Color(0xffe4e2ff);
const highlight = Color(0xfff1f0ff);
const line = Color(0xffd1d1d6);

class DeckPage extends StatelessWidget {
  const DeckPage({
    required this.child,
    this.maxWidth = 1160,
    this.padding = const EdgeInsets.fromLTRB(24, 12, 24, 20),
    super.key,
  });

  final Widget child;
  final double maxWidth;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
    padding: padding,
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: SizedBox(width: double.infinity, child: child),
      ),
    ),
  );
}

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

Widget heading(String text, {double size = 24}) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: TextStyle(
    color: ink,
    fontSize: size,
    fontWeight: FontWeight.w800,
    letterSpacing: -.6,
  ),
);

Widget deckSectionHeading(String label, IconData icon) => Row(
  children: [
    Icon(icon, color: accentOutline, size: 29),
    const SizedBox(width: 10),
    Flexible(child: heading(label, size: 34)),
  ],
);

Widget deckListDivider(BuildContext context, int index) =>
    const Divider(height: 1, indent: 16, endIndent: 16);

class DeckStatus extends StatelessWidget {
  const DeckStatus({required this.message, this.action, super.key});

  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: muted, fontSize: 16),
        ),
        if (action case final button?) ...[const SizedBox(height: 8), button],
      ],
    ),
  );
}

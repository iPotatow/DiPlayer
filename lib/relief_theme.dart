import 'package:flutter/material.dart';

const paper = Color(0xfff4f5fa);
const windowBackdrop = BoxDecoration(color: paper);
const carSurface = BoxDecoration(
  gradient: RadialGradient(
    center: Alignment(.82, -.18),
    radius: 1.12,
    colors: [Color(0xffdceeed), paper],
  ),
);
const surface = Color(0xfffbfbfe);
const ink = Color(0xff1c1e26);
const muted = Color(0xff555a71);
const accent = Color(0xff5a4af3);
const accentInk = Color(0xff4938cb);
const accentOutline = accentInk;
const selected = Color(0xffe4e2ff);
const highlight = Color(0xfff1f0ff);
const line = Color(0xffd8dbe5);
const surfaceOutline = Color(0xffdce0ed);
const carPageGutter = 32.0;
const carSectionTop = 18.0;

extension CarInputDecoration on InputDecoration {
  InputDecoration withoutAndroidHover(BuildContext context) {
    final theme = Theme.of(context);
    if (theme.platform != TargetPlatform.android) return this;

    final shape = border ?? const UnderlineInputBorder();
    final colors = theme.colorScheme;
    final enabledColor = shape.isOutline
        ? colors.outline
        : colors.onSurfaceVariant;
    return copyWith(
      enabledBorder: shape.copyWith(
        borderSide: BorderSide(color: enabledColor),
      ),
      errorBorder: shape.copyWith(borderSide: BorderSide(color: colors.error)),
      floatingLabelStyle: WidgetStateTextStyle.resolveWith((states) {
        final color = switch (states) {
          _ when states.contains(WidgetState.disabled) =>
            colors.onSurface.withValues(alpha: .38),
          _ when states.contains(WidgetState.error) => colors.error,
          _ when states.contains(WidgetState.focused) => colors.primary,
          _ => colors.onSurfaceVariant,
        };
        return theme.textTheme.bodyLarge!.copyWith(color: color);
      }),
    );
  }
}

class DeckPage extends StatelessWidget {
  const DeckPage({
    required this.child,
    this.maxWidth = 1160,
    this.padding = const EdgeInsets.fromLTRB(
      carPageGutter,
      carSectionTop,
      carPageGutter,
      20,
    ),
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
  border: Border.all(
    color: pressed
        ? line
        : color == accent
        ? accent
        : surfaceOutline,
  ),
  boxShadow: pressed
      ? const []
      : const [
          BoxShadow(
            color: Color(0x14505c80),
            blurRadius: 8,
            offset: Offset(0, 3),
          ),
        ],
);

class ReliefPanel extends StatelessWidget {
  const ReliefPanel({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 20,
    this.raised = true,
    this.flat = false,
    super.key,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool raised;
  final bool flat;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: flat
        ? const BoxDecoration()
        : raised
        ? relief(radius)
        : BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: surfaceOutline),
          ),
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
    Icon(icon, color: accentOutline, size: 24),
    const SizedBox(width: 10),
    Flexible(child: heading(label, size: 29)),
  ],
);

Widget libraryGroupIcon(IconData icon) => Container(
  width: 44,
  height: 44,
  decoration: BoxDecoration(
    color: highlight,
    borderRadius: BorderRadius.circular(12),
  ),
  child: Icon(icon, color: accentInk, size: 22),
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

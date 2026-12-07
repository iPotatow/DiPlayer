import 'package:flutter/material.dart';

const paper = Color(0xfff5f1fa);
const _violetTint = Color(0xffede0fb);
const _cyanTint = Color(0xffdcf6f8);
const surfaceGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [_violetTint, paper, _cyanTint],
  stops: [0, .45, 1],
);
const windowBackdrop = BoxDecoration(gradient: surfaceGradient);
const carSurface = BoxDecoration(gradient: surfaceGradient);
const carRail = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [_violetTint, _cyanTint],
  ),
  border: Border(right: BorderSide(color: surfaceOutline)),
);
const selectedGradient = LinearGradient(colors: [_violetTint, _cyanTint]);

const accent = Color(0xff7e3ae4);
const lakeCyan = Color(0xff3ad3e4);
const accentInk = Color(0xff652bc4);
const cyanInk = Color(0xff087481);
const controlGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [accentInk, cyanInk],
);
const surface = Color(0xfffbfbfe);
const reliefSurface = Color(0xfff0eff8);
const reliefShadow = Color(0x29495069);
const ink = Color(0xff1c1e26);
const muted = Color(0xff555a71);
const accentOutline = accentInk;
const selected = _violetTint;
const highlight = Color(0xfff1eafa);
const line = Color(0xffd9d5e4);
const surfaceOutline = Color(0xffdfd9e9);
const carPageGutter = 32.0;
const carSectionTop = 18.0;

class PlaybackTrackShape extends RoundedRectSliderTrackShape {
  const PlaybackTrackShape();

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    if (!isEnabled || secondaryOffset != null) {
      super.paint(
        context,
        offset,
        parentBox: parentBox,
        sliderTheme: sliderTheme,
        enableAnimation: enableAnimation,
        textDirection: textDirection,
        thumbCenter: thumbCenter,
        secondaryOffset: secondaryOffset,
        isDiscrete: isDiscrete,
        isEnabled: isEnabled,
        additionalActiveTrackHeight: additionalActiveTrackHeight,
      );
      return;
    }

    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (track.isEmpty) return;
    final cap = track.height / 2;
    final canvas = context.canvas;
    canvas.drawRRect(
      RRect.fromRectAndRadius(track, Radius.circular(cap)),
      Paint()..color = sliderTheme.inactiveTrackColor!,
    );

    final ltr = textDirection == TextDirection.ltr;
    if (ltr
        ? thumbCenter.dx <= track.left + cap
        : thumbCenter.dx >= track.right - cap) {
      return;
    }
    final active = Rect.fromLTRB(
      ltr ? track.left : (thumbCenter.dx - cap).clamp(track.left, track.right),
      track.top - additionalActiveTrackHeight / 2,
      ltr ? (thumbCenter.dx + cap).clamp(track.left, track.right) : track.right,
      track.bottom + additionalActiveTrackHeight / 2,
    );
    const gradient = LinearGradient(
      begin: AlignmentDirectional.centerStart,
      end: AlignmentDirectional.centerEnd,
      colors: [accent, lakeCyan],
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(active, Radius.circular(active.height / 2)),
      Paint()
        ..shader = gradient.createShader(active, textDirection: textDirection),
    );
  }
}

extension CarInputDecoration on InputDecoration {
  InputDecoration withoutAndroidHover(BuildContext context) {
    final theme = Theme.of(context);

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

BoxDecoration relief(double radius, {Color color = reliefSurface}) =>
    BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: const Color(0x99ffffff)),
      boxShadow: const [
        BoxShadow(
          color: Color(0x99ffffff),
          blurRadius: 5,
          offset: Offset(-2, -2),
        ),
        BoxShadow(color: reliefShadow, blurRadius: 6, offset: Offset(2, 4)),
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

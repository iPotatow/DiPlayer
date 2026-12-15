import 'package:flutter/material.dart';

import 'deck_icons.dart';

const paper = Color(0xfff8f9fd);
const accent = Color(0xff7567ff);
const accentInk = Color(0xff5545dc);
const accentSurface = Color(0xff191a21);
const surface = Colors.white;
const reliefSurface = surface;
const reliefShadow = Color(0x0c182337);
const ink = Color(0xff181922);
const muted = Color(0xff686b7c);
const accentOutline = accentInk;
const selected = Color(0xffe3dfff);
const highlight = Color(0xfff0efff);
const line = Color(0xffe6e7ef);
const surfaceOutline = Color(0xffe9eaf2);
const carPageGutter = 24.0;
const carSectionTop = 18.0;

class DeckBackdrop extends StatelessWidget {
  const DeckBackdrop({super.key});

  @override
  Widget build(BuildContext context) => const ColoredBox(color: paper);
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
      boxShadow: const [
        BoxShadow(color: reliefShadow, blurRadius: 16, offset: Offset(0, 3)),
      ],
    );

BoxDecoration playbackRelief({
  required double depth,
  double? radius,
  Color color = paper,
}) => BoxDecoration(
  color: color,
  shape: radius == null ? BoxShape.circle : BoxShape.rectangle,
  borderRadius: radius == null ? null : BorderRadius.circular(radius),
  boxShadow: [
    BoxShadow(
      color: const Color(0xd9ffffff),
      offset: Offset(-depth, -depth),
      blurRadius: depth * 2.3,
    ),
    BoxShadow(
      color: const Color(0x14183468),
      offset: Offset(depth, depth),
      blurRadius: depth * 2.3,
    ),
  ],
);

class ReliefPanel extends StatelessWidget {
  const ReliefPanel({
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 16,
    this.raised = true,
    super.key,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool raised;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: raised
        ? relief(radius)
        : BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(radius),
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
    fontWeight: FontWeight.w700,
    letterSpacing: -.25,
  ),
);

Widget deckSectionHeading(String label, IconData icon) => Row(
  children: [
    Icon(icon, color: accentOutline, size: 24),
    const SizedBox(width: 10),
    Flexible(child: heading(label, size: deckTitleSize)),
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

// Keep the shell fixed and use the same hierarchy in local and cloud pages.
const deckTitleSize = 26.0;
const deckSectionSize = 21.0;
const deckRowHeight = 64.0;
const deckActionSize = 48.0;
const deckActionStyle = TextStyle(
  fontFamily: 'Roboto',
  fontSize: 15,
  fontWeight: FontWeight.w600,
);
const deckMetaStyle = TextStyle(color: muted, fontSize: 15);

Widget deckRowTitle(String label) => Text(
  label,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: const TextStyle(color: ink, fontSize: 19, fontWeight: FontWeight.w600),
);

String deckTrackCount(int count) => '$count 首';

Widget deckRowMeta(String label, {int maxLines = 1}) => Text(
  label,
  maxLines: maxLines,
  overflow: TextOverflow.ellipsis,
  style: deckMetaStyle,
);

class DeckCollectionHeader extends StatelessWidget {
  const DeckCollectionHeader({
    required this.title,
    required this.icon,
    required this.onBack,
    this.backLabel = '返回',
    this.source,
    this.primary,
    this.secondary,
    this.artwork,
    super.key,
  });

  final String title;
  final IconData icon;
  final VoidCallback? onBack;
  final String backLabel;
  final String? source;
  final Widget? primary, secondary, artwork;

  @override
  Widget build(BuildContext context) {
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        deckSectionHeading(title, icon),
        if (source != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 34),
            child: deckRowMeta(source!),
          ),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      children: [
        if (secondary != null) secondary!,
        if (primary != null) primary!,
      ],
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final stackActions =
            MediaQuery.textScalerOf(context).scale(16) > 24 ||
            bounds.maxWidth < 390;
        final back = IconButton(
          tooltip: backLabel,
          onPressed: onBack,
          icon: const Icon(DeckIcons.back),
        );
        if (stackActions) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  back,
                  const SizedBox(width: 8),
                  Expanded(child: titleBlock),
                ],
              ),
              actions,
            ],
          );
        }
        return Row(
          children: [
            back,
            const SizedBox(width: 8),
            if (artwork != null && bounds.maxWidth >= 700) ...[
              SizedBox.square(dimension: 86, child: artwork),
              const SizedBox(width: 16),
            ],
            Expanded(child: titleBlock),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: bounds.maxWidth * (artwork == null ? .57 : .43),
              ),
              child: actions,
            ),
          ],
        );
      },
    );
  }
}

class DeckListPanel extends StatelessWidget {
  const DeckListPanel({
    required this.child,
    this.transparent = false,
    super.key,
  });
  final bool transparent;
  final Widget child;

  @override
  Widget build(BuildContext context) => transparent
      ? Material(type: MaterialType.transparency, child: child)
      : ReliefPanel(
          radius: 18,
          raised: false,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: child,
        );
}

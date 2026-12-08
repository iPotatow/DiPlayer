import 'package:flutter/material.dart';

import 'deck_icons.dart';

const paper = Color(0xfff5f1fa);
const carRail = BoxDecoration(
  color: Color(0x50f8f5fc),
  border: Border(right: BorderSide(color: surfaceOutline)),
);

const accent = Color(0xff7e3ae4);
const accentInk = Color(0xff652bc4);
const cyanInk = Color(0xff087481);
const surface = Color(0xfffbfbfe);
const reliefSurface = Color(0xfff0eff8);
const reliefShadow = Color(0x29495069);
const ink = Color(0xff1c1e26);
const muted = Color(0xff555a71);
const accentOutline = accentInk;
const selected = Color(0xffede0fb);
const highlight = Color(0xfff1eafa);
const line = Color(0xffd9d5e4);
const surfaceOutline = Color(0xffdfd9e9);
const carPageGutter = 32.0;
const carSectionTop = 18.0;

class DeckBackdrop extends StatelessWidget {
  const DeckBackdrop({super.key});

  @override
  Widget build(BuildContext context) => const Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-1, -.85),
            end: Alignment(1, .9),
            colors: [
              Color(0xffe8dcfa),
              Color(0xffeee5fa),
              Color(0xfff4f2fb),
              Color(0xffe1f2f4),
              Color(0xffcfedef),
            ],
            stops: [0, .24, .48, .73, 1],
          ),
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(.9, -.7),
            radius: 1.14,
            colors: [Color(0xc2bee9ea), Color(0x53c7eceb), Color(0x00c7eceb)],
            stops: [0, .42, 1],
          ),
        ),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(-.65, 1.12),
            radius: 1.25,
            colors: [Color(0xa7d3b9f5), Color(0x3bddc8f7), Color(0x00ddc8f7)],
            stops: [0, .45, 1],
          ),
        ),
      ),
    ],
  );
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
const deckTitleSize = 29.0;
const deckSectionSize = 23.0;
const deckRowHeight = 64.0;
const deckActionSize = 48.0;
const deckActionStyle = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
const deckMetaStyle = TextStyle(color: muted, fontSize: 15);

Widget deckRowTitle(String label) => Text(
  label,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: const TextStyle(color: ink, fontSize: 19, fontWeight: FontWeight.w600),
);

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
    super.key,
  });

  final String title;
  final IconData icon;
  final VoidCallback? onBack;
  final String backLabel;
  final String? source;
  final Widget? primary, secondary;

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
            Expanded(child: titleBlock),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: bounds.maxWidth * .57),
              child: actions,
            ),
          ],
        );
      },
    );
  }
}

class DeckListPanel extends StatelessWidget {
  const DeckListPanel({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => ReliefPanel(
    radius: 18,
    raised: false,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    child: child,
  );
}

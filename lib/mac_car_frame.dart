import 'dart:math' as math;

import 'package:flutter/material.dart';

class MacCarFrame extends StatelessWidget {
  const MacCarFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xff111516),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          constraints.maxWidth,
          constraints.maxHeight * 16 / 9,
        );
        final scale = width / 1920;
        return Center(
          child: SizedBox(
            width: width,
            height: 1080 * scale,
            child: Column(
              children: [
                _StaticBar(
                  height: 84 * scale,
                  background: const Color(0xff1e2425),
                  icons: const [Icons.music_note, Icons.schedule],
                ),
                Expanded(
                  child: MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(size: Size(width, 900 * scale)),
                    child: child,
                  ),
                ),
                _StaticBar(
                  height: 96 * scale,
                  background: const Color(0xff101516),
                  icons: const [
                    Icons.home_outlined,
                    Icons.grid_view_rounded,
                    Icons.music_note_outlined,
                  ],
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _StaticBar extends StatelessWidget {
  const _StaticBar({
    required this.height,
    required this.background,
    required this.icons,
  });

  final double height;
  final Color background;
  final List<IconData> icons;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: ColoredBox(
      color: background,
      child: SizedBox(
        height: height,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final icon in icons)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: height * .4),
                child: Icon(icon, size: height * .4, color: Colors.white54),
              ),
          ],
        ),
      ),
    ),
  );
}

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
        // Target head unit: 1920x1080 physical pixels at DPR 1.5.
        // Keep logical layout fixed; only scale the preview presentation.
        final scale = width / 1280;
        return Center(
          child: SizedBox(
            width: width,
            height: 720 * scale,
            child: FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(
                width: 1280,
                height: 720,
                child: Column(
                  children: [
                    const _StaticBar(
                      height: 56,
                      background: Color(0xff1e2425),
                      icons: [Icons.music_note, Icons.schedule],
                    ),
                    Expanded(
                      child: MediaQuery(
                        data: MediaQuery.of(context).copyWith(
                          size: const Size(1280, 600),
                          devicePixelRatio: 1.5,
                          padding: EdgeInsets.zero,
                          viewPadding: EdgeInsets.zero,
                          viewInsets: EdgeInsets.zero,
                        ),
                        child: child,
                      ),
                    ),
                    const _StaticBar(
                      height: 64,
                      background: Color(0xff101516),
                      icons: [
                        Icons.home_outlined,
                        Icons.grid_view_rounded,
                        Icons.music_note_outlined,
                      ],
                    ),
                  ],
                ),
              ),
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

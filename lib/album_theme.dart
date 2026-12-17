import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'relief_theme.dart';

class AlbumColors {
  const AlbumColors(this.first, this.second, this.action);
  final Color first, second, action;
  static const fallback = AlbumColors(
    Color(0xffb0d4ff),
    Color(0xffc4caff),
    accentInk,
  );

  // Weight hue buckets by chroma so white borders don't dominate the cover.
  static AlbumColors sample(Uint8List rgba) {
    final weights = List.filled(24, 0.0);
    for (var i = 0; i + 3 < rgba.length; i += 4) {
      if (rgba[i + 3] < 128) continue;
      final hsv = HSVColor.fromColor(
        Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]),
      );
      if (hsv.value < .12 || hsv.saturation < .12) continue;
      weights[(hsv.hue / 15).round() % 24] += hsv.saturation * hsv.value;
    }
    final best = weights.indexOf(weights.reduce(math.max));
    if (weights[best] == 0) return fallback;
    var other = (best + 3) % 24;
    var score = weights[best] * .08;
    for (var i = 0; i < weights.length; i++) {
      final distance = (best - i).abs();
      if (distance >= 3 && distance <= 21 && weights[i] > score) {
        other = i;
        score = weights[i];
      }
    }
    Color tint(int bucket, double light) =>
        HSLColor.fromAHSL(1, bucket * 15.0, .65, light).toColor();
    return AlbumColors(tint(best, .75), tint(other, .78), tint(best, .22));
  }
}

// Entries live only as long as the player's bounded cover cache.
final _samples = Expando<Future<AlbumColors>>();
Future<AlbumColors> colorsFor(Uint8List bytes) =>
    _samples[bytes] ??= _decode(bytes);

Future<AlbumColors> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: 32,
    targetHeight: 32,
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      return data == null
          ? AlbumColors.fallback
          : AlbumColors.sample(data.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class AlbumBackdrop extends StatelessWidget {
  const AlbumBackdrop({super.key, required this.colors});
  final AlbumColors colors;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedSwitcher(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 850),
      child: SizedBox.expand(
        key: ValueKey(colors),
        child: CustomPaint(painter: _Wash(colors)),
      ),
    ),
  );
}

class _Wash extends CustomPainter {
  _Wash(this.colors);
  final AlbumColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawColor(Colors.white, BlendMode.srcOver);
    for (var i = 0; i < 3; i++) {
      final t = i * 2.1;
      final center = Offset(
        size.width * (.13 + .37 * i + .13 * math.sin(t)),
        size.height * (.5 + .39 * math.cos(t)),
      );
      final color = i == 1 ? colors.second : colors.first;
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.radial(center, size.longestSide * .73, [
            color.withValues(alpha: .43),
            color.withValues(alpha: 0),
          ]),
      );
    }
  }

  @override
  bool shouldRepaint(_Wash old) => colors != old.colors;
}

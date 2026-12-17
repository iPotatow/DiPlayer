import 'dart:convert';
import 'dart:typed_data';

import 'package:diplayer/album_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Decodes and reuses the palette for a red PNG', (tester) async {
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
    );
    final colors = await tester.runAsync(() => colorsFor(bytes));
    expect(colors!.action.r, greaterThan(colors.action.b));
    expect(await tester.runAsync(() => colorsFor(bytes)), same(colors));
    Future<void> show(AlbumColors palette) =>
        tester.pumpWidget(MaterialApp(home: AlbumBackdrop(colors: palette)));
    await show(AlbumColors.fallback);
    await show(colors);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(colors)), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('Ignores white borders and transparent pixels, keeps distinct hues', () {
    final border = [
      for (var i = 0; i < 100; i++) ...[255, 255, 255, 255, 0, 255, 0, 0],
    ];
    expect(
      AlbumColors.sample(Uint8List.fromList(border)),
      AlbumColors.fallback,
    );
    final colors = AlbumColors.sample(
      Uint8List.fromList([
        ...border,
        255,
        0,
        0,
        255,
        255,
        0,
        0,
        255,
        0,
        0,
        255,
        255,
      ]),
    );
    expect(colors.first.r, greaterThan(colors.first.b));
    expect(colors.second.b, greaterThan(colors.second.r));
    expect(1.05 / (colors.action.computeLuminance() + .05), greaterThan(4.5));
  });
}

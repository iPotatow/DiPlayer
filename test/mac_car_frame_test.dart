import 'package:diplayer/mac_car_frame.dart';
import 'package:diplayer/main.dart';
import 'package:diplayer/player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Mac preview matches car navigation and opens the shared library',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.5;
      addTearDown(tester.view.reset);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(Player.channel, (_) async => null);
      addTearDown(
        () => messenger.setMockMethodCallHandler(Player.channel, null),
      );

      tester.view.padding = const FakeViewPadding(top: 84, bottom: 96);
      await tester.pumpWidget(const DiPlayer());
      await tester.pump();
      final navigation = find.byKey(const ValueKey('car-navigation'));
      final androidNavigation = tester.getRect(navigation);
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      final androidUpdate = tester.getRect(find.text('检查更新'));
      expect(find.byType(MacCarFrame), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        tester.view.resetPadding();
        await tester.pumpWidget(const DiPlayer());
        await tester.pump();
        expect(find.byType(MacCarFrame), findsOneWidget);
        expect(tester.getRect(navigation), androidNavigation);
        await tester.tap(find.byTooltip('设置'));
        await tester.pumpAndSettle();
        expect(tester.getRect(find.text('检查更新')), androidUpdate);
        await tester.tap(find.byTooltip('曲库'));
        await tester.pumpAndSettle();
        expect(find.text('全部歌曲'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets('Reserves scaled car bars around the interactive content', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const content = ValueKey('content');
    var presses = 0;
    Size? logicalSize;
    await tester.pumpWidget(
      MaterialApp(
        home: MacCarFrame(
          child: Builder(
            builder: (context) {
              logicalSize = MediaQuery.sizeOf(context);
              return Material(
                key: content,
                child: Center(
                  child: TextButton(
                    onPressed: () => presses++,
                    child: const Text('播放'),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    expect(
      tester.getRect(find.byKey(content)),
      const Rect.fromLTWH(0, 84, 1920, 900),
    );
    expect(logicalSize, const Size(1280, 600));
    expect(find.byType(TextButton), findsOneWidget);
    await tester.tap(find.text('播放'));
    expect(presses, 1);
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pump();
    expect(logicalSize, const Size(1280, 600));
    expect(
      tester.getRect(find.byKey(content)),
      const Rect.fromLTWH(0, 56, 1280, 600),
    );
  });
}

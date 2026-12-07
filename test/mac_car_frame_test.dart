import 'package:diplayer/mac_car_frame.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
          child: Builder(builder: (context) {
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
          }),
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

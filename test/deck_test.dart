import 'dart:convert';

import 'package:diplayer/main.dart';
import 'package:diplayer/player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Wide navigation starts just below the top safe area', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 40);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Player.channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(Player.channel, null));

    await tester.pumpWidget(const DiPlayer());
    await tester.pumpAndSettle();

    final homeTab = tester.getRect(find.widgetWithText(TextButton, '首页'));
    expect(homeTab.top, inInclusiveRange(32, 37));
    expect(homeTab.height, greaterThanOrEqualTo(46));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Opens Kugou sign-in and returns to the local deck', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(704, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    const session = MethodChannel('diplayer/kugou-session');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(Player.channel, (_) async => null);
    messenger.setMockMethodCallHandler(session, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(Player.channel, null);
      messenger.setMockMethodCallHandler(session, null);
    });

    await tester.pumpWidget(const DiPlayer());
    await tester.pumpAndSettle();
    await tester.tap(find.text('酷狗歌单'));
    await tester.pumpAndSettle();
    expect(find.text('酷狗扫码登录'), findsOneWidget);
    expect(calls, ['read']);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('酷狗扫码登录'), findsNothing);
    expect(find.text('继续播放'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('LRC offsets and multiple timestamps are applied in playback order', () {
    final lyrics = Lyric.parse(
      '[offset:-100]\n[00:02.5][00:00.05]第一句\n[00:01]第二句',
    );
    expect(lyrics.map((line) => line.time), [0, 900, 2400]);
    expect(lyrics.map((line) => line.text), ['第一句', '第二句', '第一句']);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'Restores the queue and closes it by touch and back, reduced=$reduced',
      (tester) async {
        tester.view.physicalSize = reduced
            ? const Size(640, 360)
            : const Size(800, 420);
        tester.view.padding = const FakeViewPadding(top: 22, bottom: 28);
        tester.view.devicePixelRatio = 1;
        tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduced);
        addTearDown(tester.view.reset);
        addTearDown(
          tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final messenger = tester.binding.defaultBinaryMessenger;
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(Player.channel, (call) async {
          calls.add(call);
          if (call.method == 'ready') {
            return jsonEncode({
              'id': 'b',
              'pos': 6230,
              'order': ['b', 'a'],
            });
          }
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(Player.channel, null),
        );

        Future<void> emit(String type, Object value) async {
          await messenger.handlePlatformMessage(
            Player.channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('event', [type, value]),
            ),
            (_) {},
          );
          await tester.pumpAndSettle();
        }

        await tester.pumpWidget(const DiPlayer());
        await tester.pumpAndSettle();
        await emit(
          'library',
          jsonEncode({
            'label': 'U 盘',
            'demo': false,
            'tracks': [
              {
                'id': 'a',
                'title': '曲目 A',
                'artist': '歌手',
                'folder': '文件夹 A',
                'ms': 24000,
              },
              {
                'id': 'b',
                'title': '曲目 B',
                'artist': '歌手',
                'folder': '文件夹 A',
                'ms': 24000,
              },
            ],
          }),
        );
        final load = calls.singleWhere((call) => call.method == 'load');
        expect(load.arguments, {
          'id': 'b',
          'position': 6230,
          'play': false,
          'title': '曲目 B',
          'artist': '歌手',
          'duration': 24000,
        });
        await emit(
          'usbTrack',
          jsonEncode({
            'id': 'kugou-c',
            'title': '离线曲目',
            'artist': '歌手',
            'folder': '酷狗下载',
            'ms': 24000,
          }),
        );
        expect(calls.where((call) => call.method == 'load'), hasLength(1));

        await tester.tap(find.text('正在播放'));
        await tester.pumpAndSettle();
        await tester.tap(reduced ? find.byTooltip('播放队列') : find.text('播放队列'));
        await tester.pumpAndSettle();
        expect(find.byTooltip('关闭播放队列'), findsOneWidget);
        final buttons = find.byTooltip('下移');
        await tester.tap(buttons.first);
        await tester.pumpAndSettle();
        final save = calls.lastWhere((call) => call.method == 'save');
        expect(jsonDecode(save.arguments as String)['order'], ['a', 'b']);

        await tester.fling(
          find.byIcon(Icons.drag_handle),
          const Offset(145, 0),
          1800,
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('关闭播放队列'), findsNothing);

        await tester.tap(reduced ? find.byTooltip('播放队列') : find.text('播放队列'));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byTooltip('关闭播放队列'), findsNothing);
        await emit('mediaStep', 1);
        expect(calls.lastWhere((call) => call.method == 'load').arguments, {
          'id': 'a',
          'position': 0,
          'play': true,
          'title': '曲目 A',
          'artist': '歌手',
          'duration': 24000,
        });
        await emit('mediaStep', -1);
        final previous = calls.lastWhere((call) => call.method == 'load');
        expect((previous.arguments as Map)['id'], 'b');
        await emit('mediaSeekTo', 20000);
        expect(
          calls.lastWhere((call) => call.method == 'seek').arguments,
          20000,
        );
        await emit('mediaSeekBy', 10000);
        expect(
          calls.lastWhere((call) => call.method == 'seek').arguments,
          24000,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}

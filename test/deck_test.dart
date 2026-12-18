import 'dart:convert';
import 'dart:ui' show PointerDeviceKind;

import 'package:diplayer/deck_icons.dart';
import 'package:diplayer/main.dart';
import 'package:diplayer/player.dart';
import 'package:diplayer/relief_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Opens updates from settings on the empty 1080p car home', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    tester.view.padding = const FakeViewPadding(top: 84, bottom: 96);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    const updates = MethodChannel('diplayer/updates');
    final calls = <String>[];
    messenger.setMockMethodCallHandler(Player.channel, (_) async => null);
    messenger.setMockMethodCallHandler(updates, (call) async {
      calls.add(call.method);
      return {'versionName': '0.0.2', 'versionCode': 2};
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(Player.channel, null);
      messenger.setMockMethodCallHandler(updates, null);
    });

    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    expect(find.text('检查更新'), findsNothing);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('当前版本 0.0.2'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('更新口令'), findsNothing);
    expect(calls, ['current', 'current']);
    await tester.tap(find.text('关闭'));
    await tester.pump();
  });

  testWidgets('Settings uses separate music and download directory pickers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    const download = MethodChannel('diplayer/kugou-download');
    const prefs = MethodChannel('diplayer/preferences');
    String? sources;
    bool clean = true;
    messenger.setMockMethodCallHandler(prefs, (call) async {
      switch (call.method) {
        case 'readSources':
          return {'list': sources};
        case 'saveSources':
          sources = call.arguments['list'] as String;
          return null;
        case 'cleanLyrics':
          return clean = call.arguments as bool? ?? clean;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(prefs, null));
    const source = MethodChannel('diplayer/lx-source');
    final playerCalls = <String>[];
    final downloadCalls = <String>[];
    String? quality;
    String? directory;
    messenger.setMockMethodCallHandler(Player.channel, (call) async {
      playerCalls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(source, (_) async => {
      'name': '测试音源',
      'qualities': ['128k', '320k'],
    });
    messenger.setMockMethodCallHandler(download, (call) async {
      downloadCalls.add(call.method);
      return switch (call.method) {
        'qualityPreference' => quality,
        'setQualityPreference' => quality = call.arguments as String?,
        'selectedDestination' => directory,
        'chooseDestination' => directory = 'content://test/tree/USB%3ADownloads',
        _ => null,
      };
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(Player.channel, null);
      messenger.setMockMethodCallHandler(source, null);
      messenger.setMockMethodCallHandler(download, null);
    });

    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('测试音源'), findsOneWidget);
    await tester.tap(find.text('管理'));
    await tester.pumpAndSettle();
    expect(find.text('默认 · Hello World'), findsOneWidget);
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(jsonDecode(sources!).single['enabled'], isFalse);
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(jsonDecode(sources!).single['enabled'], isTrue);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('测试音源'), findsOneWidget);
    expect(downloadCalls, isNot(contains('destination')));
    expect(downloadCalls, isNot(contains('chooseDestination')));

    await tester.tap(find.text('选择音乐目录'));
    await tester.pumpAndSettle();
    expect(playerCalls, contains('pick'));
    await tester.tap(find.text('下载保存目录'));
    await tester.pumpAndSettle();
    expect(downloadCalls, contains('chooseDestination'));
    expect(find.text('USB / Downloads'), findsOneWidget);

    await tester.tap(find.text('音质'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('320 kbps'));
    await tester.pumpAndSettle();
    expect(quality, '320');
    expect(find.text('320 kbps'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('320 kbps'), findsOneWidget);
    expect(find.text('USB / Downloads'), findsOneWidget);
  });

  testWidgets('Car navigation stays inside the system bar insets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    tester.view.padding = const FakeViewPadding(top: 84, bottom: 96);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Player.channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(Player.channel, null));

    await tester.pumpWidget(const DiPlayer());
    await tester.pump();

    final navigation = find.byKey(const ValueKey('car-navigation'));
    final nav = tester.getRect(navigation);
    expect(nav.top * 1.5, 84);
    expect(nav.height, 64);
    expect(nav.bottom * 1.5, lessThan(984));
    final homeButton = find.descendant(
      of: navigation,
      matching: find.byTooltip('首页'),
    );
    final settings = find.byTooltip('设置');
    expect(tester.getRect(homeButton).height, greaterThanOrEqualTo(48));
    expect(tester.getCenter(homeButton).dy, closeTo(nav.center.dy, 1));
    expect(tester.getCenter(homeButton).dx, lessThan(nav.center.dx));
    expect(tester.getCenter(settings).dx, greaterThan(nav.center.dx));
    expect(tester.getRect(settings).bottom, lessThan(nav.bottom));
    expect(find.descendant(of: navigation, matching: find.text('DiPlayer')),
      findsNothing,
    );
    expect(find.descendant(of: navigation, matching: find.text('搜索')),
      findsNothing,
    );
    expect(find.descendant(of: navigation, matching: find.text('设置')),
      findsNothing,
    );
    expect(find.byTooltip('搜索本地音乐'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(
      find.descendant(of: navigation, matching: find.byType(Icon)),
      findsNWidgets(2),
    );
    final playerCard = find.byKey(const ValueKey('car-player-card'));
    final playerCardRect = tester.getRect(playerCard);
    expect(playerCardRect.right, lessThan(nav.left));
    expect(playerCardRect.top, nav.top + 8);
    expect(
      (tester.widget<DecoratedBox>(playerCard).decoration as BoxDecoration)
          .gradient,
      isA<LinearGradient>(),
    );

    final backdrop = find.byKey(const ValueKey('deck-backdrop'));
    expect(tester.getRect(backdrop).top, 0);
    expect(tester.getRect(backdrop).bottom * 1.5, 1080);
    final background = tester.widget<ColoredBox>(
      find.descendant(of: backdrop, matching: find.byType(ColoredBox)),
    );
    expect(background.color, const Color(0xfff5f6f8));
    final theme = Theme.of(tester.element(navigation));
    expect(theme.colorScheme.brightness, Brightness.light);
    expect(theme.colorScheme.surface, Colors.white);
    expect(theme.colorScheme.primary, const Color(0xff305781));

    List<Rect> buttonRects() => [
      for (final label in ['首页', '曲库', '正在播放'])
        tester.getRect(find.byTooltip(label)),
      tester.getRect(settings),
    ];

    final initialButtons = buttonRects();
    for (final button in initialButtons) {
      expect(button.height, greaterThanOrEqualTo(48));
      expect(button.center.dy, nav.center.dy);
    }
    expect(find.byTooltip('搜索'), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.byTooltip('曲库')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('曲库'), findsOneWidget);
    await mouse.removePointer();
    await tester.pump();

    for (final label in ['曲库', '正在播放', '首页']) {
      await tester.tap(find.byTooltip(label));
      await tester.pump();
      if (label == '曲库') {
        final tab = tester.widget<TextButton>(
          find.widgetWithText(TextButton, '全部歌曲'),
        );
        final overlay = tab.style!.overlayColor!;
        expect(overlay.resolve({WidgetState.hovered}), Colors.transparent);
        expect(
          overlay.resolve({WidgetState.focused}),
          isNot(Colors.transparent),
        );
      }
      expect(tester.getRect(navigation), nav);
      expect(buttonRects(), initialButtons, reason: 'After selecting $label');
      expect(tester.takeException(), isNull);
    }
  });

  for (final (height, padding) in [
    (900.0, const FakeViewPadding()),
    (900.0, const FakeViewPadding(top: 84, bottom: 96)),
    (900.0, const FakeViewPadding(top: 84)),
    (1080.0, const FakeViewPadding(bottom: 96)),
  ]) {
    testWidgets(
      'No extra top padding on car surface $height with ${padding.top}/${padding.bottom} insets',
      (tester) async {
        tester.view.physicalSize = Size(1920, height);
        tester.view.devicePixelRatio = 1.5;
        tester.view.padding = padding;
        tester.view.viewPadding = padding;
        addTearDown(tester.view.reset);
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(Player.channel, (_) async => null);
        addTearDown(
          () => messenger.setMockMethodCallHandler(Player.channel, null),
        );

        await tester.pumpWidget(const DiPlayer());
        await tester.pump();

        final navigation = find.byKey(const ValueKey('car-navigation'));
        expect(tester.getRect(navigation).top, 0);
        expect(tester.getRect(navigation).height, 64);
        expect(
          tester.getRect(navigation).bottom * 1.5,
          lessThan(height - padding.bottom),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  test('LRC offsets and multiple timestamps are applied in playback order', () {
    final lyrics = Lyric.parse(
      '[offset:-100]\n[00:02.5][00:00.05]第一句\n[00:01]第二句',
    );
    expect(lyrics.map((line) => line.time), [0, 900, 2400]);
    expect(lyrics.map((line) => line.text), ['第一句', '第二句', '第一句']);
  });

  for (final (size, reduced) in [
    (const Size(640, 360), true),
    (const Size(800, 420), false),
    (const Size(1920, 1080), false),
  ]) {
    final wide = size.width >= 900;
    testWidgets(
      'Restores the queue and closes it by touch and back at $size, reduced=$reduced',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.padding = wide
            ? const FakeViewPadding(top: 84, bottom: 96)
            : const FakeViewPadding(top: 22, bottom: 28);
        tester.view.devicePixelRatio = wide ? 1.5 : 1;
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
              'repeat': 'all',
            });
          }
          return null;
        });
        addTearDown(
          () => messenger.setMockMethodCallHandler(Player.channel, null),
        );

        Future<void> emit(
          String type,
          Object value, {
          bool settle = true,
        }) async {
          await messenger.handlePlatformMessage(
            Player.channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('event', [type, value]),
            ),
            (_) {},
          );
          if (settle) {
            await tester.pumpAndSettle();
          } else {
            await tester.pump();
          }
        }

        await tester.pumpWidget(const DiPlayer());
        await tester.pump();
        await emit(
          'library',
          jsonEncode({
            'label': 'U 盘',
            'demo': false,
            'tracks': [
              {
                'id': 'a',
                'title': '曲目 A',
                'artist': 'A 歌手',
                'folder': '歌单 A',
                'ms': 24000,
              },
              {
                'id': 'b',
                'title': '曲目 B',
                'artist': 'A 歌手',
                'folder': '歌单 A',
                'ms': 24000,
              },
              {
                'id': 'c',
                'title': '曲目 C',
                'artist': 'A 歌手',
                'folder': '歌单 B',
                'ms': 24000,
              },
              {
                'id': 'd',
                'title': '曲目 D',
                'artist': '',
                'folder': '歌单 B',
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
          'artist': 'A 歌手',
          'duration': 24000,
        });
        if (reduced) {
          await tester.tap(find.text('歌单 A').hitTestable());
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('a')).hitTestable(), findsOneWidget);
          await tester.tap(find.byTooltip('返回歌单'));
          await tester.pumpAndSettle();
          expect(find.text('歌单 A').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        final playbackQueue = find.byTooltip('播放队列');
        final transport = find.byTooltip('播放');
        Rect? homePlayButton;
        if (wide) {
          final controls = find.byKey(const ValueKey('car-playback-controls'));
          expect(controls, findsOneWidget);
          homePlayButton = tester.getRect(transport);
          final progress = tester.getRect(find.byType(Progress));
          final queue = tester.getRect(playbackQueue);
          final mode = tester.getRect(find.byType(PopupMenuButton<String>));
          final capsule = tester.getRect(
            find.byKey(const ValueKey('car-playback-transport')),
          );
          final playerPane = tester.getRect(controls);
          final playlists = tester.getRect(
            find.byKey(const ValueKey('car-home-playlists')),
          );
          final cover = tester.getRect(
            find.byKey(const ValueKey('car-playing-cover')),
          );
          expect(playerPane.right, lessThan(playlists.left));
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('car-playing-cover')),
              matching: find.byType(ClipRRect),
            ),
            findsOneWidget,
          );
          expect(find.byTooltip('查看歌词').hitTestable(), findsOneWidget);
          expect(cover.bottom, lessThan(mode.top));
          expect(mode.center.dy, queue.center.dy);
          expect(progress.bottom, lessThanOrEqualTo(mode.top));
          expect(queue.bottom, lessThanOrEqualTo(capsule.top));
          expect(homePlayButton.center.dx, closeTo(capsule.center.dx, .001));
          expect(homePlayButton.center.dy, capsule.center.dy);
          expect(capsule.center.dx, closeTo(progress.center.dx, .001));
          final play = tester.widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '播放',
            ),
          );
          final overlay = play.style!.overlayColor!;
          expect(play.style!.backgroundColor!.resolve({}), accentSurface);
          expect(play.style!.backgroundBuilder, isNull);
          expect(overlay.resolve({WidgetState.hovered}), Colors.transparent);
          final queueOverlay = tester
              .widget<IconButton>(
                find.widgetWithIcon(IconButton, DeckIcons.queue),
              )
              .style!
              .overlayColor!;
          expect(
            queueOverlay.resolve({WidgetState.hovered}),
            Colors.transparent,
          );
          expect(
            overlay.resolve({WidgetState.pressed}),
            Colors.transparent,
          );
          expect(
            overlay.resolve({WidgetState.focused}),
            isNot(Colors.transparent),
          );
          expect(play.style!.splashFactory, NoSplash.splashFactory);
          final iconColor = play.style!.foregroundColor!;
          expect(iconColor.resolve({}), Colors.white);
          expect(iconColor.resolve({WidgetState.pressed}), selected);
          expect(play.icon, isA<Icon>());
          final seekFinder = find.byType(Slider);
          final seek = tester.widget<Slider>(seekFinder);
          final seekTheme = SliderTheme.of(tester.element(seekFinder));
          expect(seekTheme.trackShape, isA<RoundedRectSliderTrackShape>());
          expect(seekTheme.activeTrackColor, accent);
          expect(seekTheme.thumbColor, accentInk);
          expect(
            seek.overlayColor!.resolve({WidgetState.hovered}),
            Colors.transparent,
          );

          await tester.tap(transport);
          await emit(
            'time',
            jsonEncode({
              'id': 'b',
              'playing': true,
              'duration': 24000,
              'ms': 6230,
            }),
            settle: false,
          );
          final pause = find.byTooltip('暂停');
          expect(tester.getRect(pause), homePlayButton);
          expect(tester.getRect(find.byType(Progress)), progress);
          expect(tester.getRect(playbackQueue), queue);
          await tester.tap(pause);
          await emit(
            'time',
            jsonEncode({
              'id': 'b',
              'playing': false,
              'duration': 24000,
              'ms': 6230,
            }),
          );
          expect(tester.getRect(transport), homePlayButton);
          expect(calls.where((call) => call.method == 'toggle'), hasLength(2));
          expect(tester.getRect(playbackQueue).bottom * 1.5, lessThan(984));
          await tester.tap(find.text('歌单 A').hitTestable());
          await tester.pumpAndSettle();
          expect(tester.getRect(transport), homePlayButton);
          final song = find.byKey(const ValueKey('a')).hitTestable();
          final playlistPosition = tester.getTopLeft(song);

          await tester.tap(playbackQueue);
          await tester.pumpAndSettle();
          final close = find.byTooltip('关闭播放队列');
          expect(tester.getCenter(close).dx, greaterThan(size.width / 1.5 / 2));
          await tester.tap(close);
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(song), playlistPosition);
        }

        await tester.tap(wide ? find.byTooltip('正在播放') : find.text('正在播放'));
        await tester.pumpAndSettle();
        if (wide) {
          final controls = tester.getRect(
            find.byKey(const ValueKey('car-playback-controls')),
          );
          final nav = tester.getRect(
            find.byKey(const ValueKey('car-navigation')),
          );
          expect(controls.right, lessThan(nav.left));
          expect(controls.bottom * 1.5, lessThan(984));
          expect(tester.getRect(transport), homePlayButton);
          expect(tester.getSize(transport), const Size.square(60));
          final previousButton = tester.getRect(find.byTooltip('上一首'));
          final nextButton = tester.getRect(find.byTooltip('下一首'));
          final mode = tester.getRect(find.byType(PopupMenuButton<String>));
          final queue = tester.getRect(playbackQueue);
          expect(previousButton.size, const Size.square(48));
          expect(nextButton.size, const Size.square(48));
          expect(previousButton.right, lessThan(homePlayButton!.left));
          expect(nextButton.left, greaterThan(homePlayButton.right));
          expect(mode.bottom, lessThan(previousButton.top));
          expect(queue.bottom, lessThan(nextButton.top));
          expect(queue.right, controls.right);
          final progress = tester.getRect(find.byType(Progress));
          expect(progress.left, controls.left);
          expect(progress.bottom, lessThanOrEqualTo(queue.top));
          expect(mode.left, controls.left);
          expect(progress.right, controls.right);
          final cover = tester.getRect(
            find.byKey(const ValueKey('car-playing-cover')),
          );
          expect(cover.right, lessThanOrEqualTo(controls.right));
          expect(cover.bottom, lessThan(progress.top));
          expect(find.bySemanticsLabel('歌词'), findsOneWidget);
          expect(find.text('正在播放'), findsOneWidget);
          expect(find.text('播放队列'), findsNothing);
          expect(playbackQueue.hitTestable(), findsOneWidget);
          await tester.tap(find.byType(Slider));
          await tester.pumpAndSettle();
          expect(
            calls.lastWhere((call) => call.method == 'seek').arguments,
            closeTo(12000, 20),
          );
        }
        await tester.tap(playbackQueue.hitTestable());
        await tester.pumpAndSettle();
        expect(find.byTooltip('关闭播放队列'), findsOneWidget);
        if (wide) {
          expect(find.byTooltip('下移'), findsNothing);
          final remove = find.byTooltip('移出队列');
          expect(remove, findsOneWidget);
          await tester.tap(remove);
          await tester.pumpAndSettle();
          expect(remove, findsNothing);
          await tester.tap(find.text('撤销'));
          await tester.pumpAndSettle();
          expect(remove, findsOneWidget);
          await tester.tap(find.text('调整顺序'));
          await tester.pumpAndSettle();
        }
        final buttons = find.byTooltip('下移');
        await tester.tap(buttons.first);
        await tester.pumpAndSettle();
        final save = calls.lastWhere((call) => call.method == 'save');
        expect(jsonDecode(save.arguments as String)['order'], ['a', 'b']);

        await tester.fling(
          find.byIcon(DeckIcons.grip),
          const Offset(145, 0),
          1800,
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('关闭播放队列'), findsNothing);

        await tester.tap(playbackQueue.hitTestable());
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
          'artist': 'A 歌手',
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
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        if (wide) {
          await tester.binding.handlePopRoute();
        } else if (!reduced) {
          await tester.tap(find.text('查看全部').hitTestable());
        }
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, '歌手').hitTestable());
        await tester.pumpAndSettle();
        expect(find.text('未知歌手'), findsOneWidget);
        await tester.tap(
          find
              .descendant(
                of: find.byType(ListTile),
                matching: find.text('A 歌手'),
              )
              .hitTestable(),
        );
        await tester.pumpAndSettle();
        expect(find.text('3 首').hitTestable(), findsOneWidget);
        expect(find.byKey(const ValueKey('d')).hitTestable(), findsNothing);
        await tester.tap(find.text('全部播放').hitTestable());
        await tester.pumpAndSettle();
        final artistSave = calls.lastWhere((call) => call.method == 'save');
        expect(jsonDecode(artistSave.arguments as String)['order'], [
          'a',
          'b',
          'c',
        ]);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

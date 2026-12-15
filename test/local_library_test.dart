import 'dart:convert';

import 'package:diplayer/main.dart';
import 'package:diplayer/player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const songs = [
  {
    'id': 'a',
    'title': '曲目 2',
    'artist': '海岸',
    'folder': '音乐/专辑/CD1',
    'file': '02-track.flac',
    'album': '旧元数据专属名称',
    'albumArtist': '海岸',
    'disc': 1,
    'track': 2,
    'ms': 24000,
  },
  {
    'id': 'b',
    'title': '曲目 10',
    'artist': '海岸',
    'folder': '音乐/专辑/CD1',
    'file': '10-track.flac',
    'album': '旧元数据专属名称',
    'albumArtist': '海岸',
    'disc': 1,
    'track': 10,
    'ms': 24000,
  },
  {
    'id': 'c',
    'title': '公路',
    'artist': '晚风',
    'folder': '音乐/专辑/CD2',
    'file': '01-drive.flac',
    'album': '旧元数据专属名称',
    'albumArtist': '海岸',
    'disc': 2,
    'track': 1,
    'ms': 26000,
  },
];

class FakePlayerHost {
  FakePlayerHost(this.tester, {String? resume, String? catalog}) {
    messenger.setMockMethodCallHandler(Player.channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'ready' => resume,
        'catalog' => catalog,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(Player.channel, null));
  }

  final WidgetTester tester;
  final calls = <MethodCall>[];

  TestDefaultBinaryMessenger get messenger =>
      tester.binding.defaultBinaryMessenger;

  List<MethodCall> called(String method) =>
      calls.where((call) => call.method == method).toList();

  Future<void> emit(String event, Object value) async {
    await messenger.handlePlatformMessage(
      Player.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('event', [event, value]),
      ),
      (_) {},
    );
    await tester.pump();
  }

  Future<void> library({
    bool cached = false,
    bool sameSource = false,
    bool available = true,
    String label = 'U 盘',
    List<Map<String, Object>> tracks = songs,
  }) => emit(
    'library',
    jsonEncode({
      'label': label,
      'demo': false,
      'cached': cached,
      'sameSource': sameSource,
      'available': available,
      'tracks': tracks,
    }),
  );

  Future<void> time(String id, {required bool playing, int position = 6000}) =>
      emit(
        'time',
        jsonEncode({
          'id': id,
          'playing': playing,
          'duration': 24000,
          'ms': position,
        }),
      );
}

void main() {
  testWidgets(
    'Local daily mix starts playback and favorites remain reachable',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final host = FakePlayerHost(tester);
      await tester.pumpWidget(const DiPlayer());
      await tester.pump();
      await host.library(
        tracks: [
          for (var i = 0; i < 40; i++) {...songs.first, 'id': 'local-$i'},
        ],
      );
      await tester.pumpAndSettle();
      for (final label in ['每日推荐', '私人漫游']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        final order =
            jsonDecode(host.called('save').last.arguments as String)['order']
                as List;
        expect(order.toSet(), hasLength(label == '每日推荐' ? 30 : 40));
        expect(host.called('load').last.arguments, containsPair('play', true));
      }
      await tester.tap(find.text('我的收藏'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('返回歌单'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  for (final car in [false, true]) {
    testWidgets('Keeps the seek track in place across 10:00 (car=$car)', (
      tester,
    ) async {
      final player = Player()
        ..duration = 720000
        ..position = 599000;
      addTearDown(player.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Progress(player, car: car)),
        ),
      );
      final slider = find.byType(Slider);
      final initial = tester.getRect(slider);
      player.position = 600000;
      player.timing.value++;
      await tester.pump();
      expect(find.text('10:00'), findsOneWidget);
      expect(tester.getRect(slider), initial);
    });
  }

  testWidgets('Home plays a recent song without leaving the page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final host = FakePlayerHost(
      tester,
      catalog: jsonEncode({
        'recent': ['missing', 'c', 'b'],
      }),
    );
    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await host.library();
    await tester.pumpAndSettle();
    final history = find.byKey(const ValueKey('car-home-recent'));
    final row = find.descendant(of: history, matching: find.text('公路'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: history, matching: find.byType(Artwork)),
      findsNWidgets(2),
    );
    await tester.tap(row);
    await tester.pump();
    expect(host.called('load').last.arguments, containsPair('id', 'c'));
    expect(host.called('load').last.arguments, containsPair('play', true));
    expect(history, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Car home omits source status while the library keeps it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    final host = FakePlayerHost(tester);
    const drive = '50F2-E184';

    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    expect(find.text('U 盘已连接'), findsNothing);
    await host.library(label: drive);
    final homeTitle = tester.getTopLeft(find.text('我的歌单'));
    final homePlaylists = find.byKey(const ValueKey('car-home-playlists'));
    expect(find.text('U 盘已连接'), findsNothing);
    expect(find.text(drive), findsNothing);
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byTooltip('退出搜索'));
    await tester.pumpAndSettle();
    expect(homePlaylists, findsOneWidget);
    expect(
      find.descendant(of: homePlaylists, matching: find.text('CD1')),
      findsOneWidget,
    );
    expect(
      tester.getCenter(find.text('2 首')).dy,
      greaterThan(tester.getCenter(find.text('CD1')).dy),
    );

    await tester.tap(find.byTooltip('曲库'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('本地曲库')).dx, homeTitle.dx);
    expect(find.text('U 盘已连接'), findsOneWidget);
    expect(find.text(drive), findsOneWidget);
    expect(find.byTooltip('刷新曲库'), findsOneWidget);
    final libraryPlaylists = find.byKey(
      const PageStorageKey('library-playlists'),
    );
    expect(
      find.descendant(of: libraryPlaylists, matching: find.byType(SliverGrid)),
      findsOneWidget,
    );
    expect(
      tester.getCenter(find.text('2 首')).dy,
      greaterThan(tester.getCenter(find.text('CD1')).dy),
    );

    await host.emit('disconnected', '音乐目录已断开');
    expect(find.text('U 盘已连接'), findsNothing);
    expect(find.text('U 盘已断开'), findsOneWidget);
    expect(find.text(drive), findsOneWidget);
    await tester.tap(find.byTooltip('首页'));
    await tester.pumpAndSettle();
    expect(find.text('U 盘已断开'), findsNothing);
  });

  testWidgets('Filters songs and artists in the car library', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.reset);
    final host = FakePlayerHost(tester);

    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await host.library();
    await tester.tap(find.byTooltip('曲库'));
    await tester.pump();
    final playlistsTab = find.widgetWithText(TextButton, '歌单');
    final artistsTab = find.widgetWithText(TextButton, '歌手');
    final songsTab = find.widgetWithText(TextButton, '全部歌曲');
    expect(
      tester.getCenter(playlistsTab).dx,
      lessThan(tester.getCenter(artistsTab).dx),
    );
    expect(
      tester.getCenter(artistsTab).dx,
      lessThan(tester.getCenter(songsTab).dx),
    );
    await tester.tap(songsTab);
    await tester.pumpAndSettle();

    final fields = find.byType(TextField);
    Finder trackRow(String id) =>
        find.byWidgetPredicate((w) => w is ListTile && w.key == ValueKey(id));
    final refresh = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.tooltip == '刷新曲库',
    );
    final refreshRect = tester.getRect(refresh);
    await tester.tap(refresh);
    await host.emit('loading', true);
    expect(tester.getRect(refresh), refreshRect);
    expect(tester.widget<IconButton>(refresh).onPressed, isNull);
    await host.library(sameSource: true);

    final searchRect = tester.getRect(find.byType(EditableText));
    await tester.enterText(fields, '海岸');
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(EditableText)), searchRect);
    expect(trackRow('a'), findsOneWidget);
    expect(trackRow('c'), findsNothing);
    expect(find.text('全部播放'), findsOneWidget);
    await tester.enterText(fields, '不存在');

    await tester.pumpAndSettle();
    expect(find.text('没有匹配的结果'), findsOneWidget);
    expect(find.text('全部播放'), findsNothing);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(trackRow('c'), findsOneWidget);

    await tester.tap(find.text('歌手'));
    await tester.pumpAndSettle();
    await tester.enterText(fields, 'haian');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, '海岸'), findsOneWidget);
    expect(find.widgetWithText(ListTile, '晚风'), findsNothing);
    await tester.enterText(fields, '晚风');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, '海岸'), findsNothing);
    await tester.tap(find.widgetWithText(ListTile, '晚风').hitTestable());
    await tester.pumpAndSettle();
    expect(trackRow('c'), findsOneWidget);
    await tester.tap(find.byTooltip('返回歌手'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(fields).controller!.text, '晚风');
  });

  testWidgets('Playlist search keeps a result tappable over the keyboard', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    tester.view.padding = const FakeViewPadding(top: 84, bottom: 96);
    addTearDown(tester.view.reset);
    final host = FakePlayerHost(tester);
    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await host.library();
    await tester.tap(find.byTooltip('曲库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索本地音乐'));
    await tester.pumpAndSettle();
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    tester.view.padding = const FakeViewPadding(top: 84);
    tester.view.viewInsets = const FakeViewPadding(bottom: 570);
    await tester.enterText(field, '公路');
    await tester.pumpAndSettle();
    final result = find.byKey(const ValueKey('c')).hitTestable();
    expect(result, findsOneWidget);
    expect(tester.getRect(result).bottom * 1.5, lessThanOrEqualTo(510));
    expect(tester.takeException(), isNull);
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(host.called('load').last.arguments['id'], 'c');
  });

  testWidgets(
    'Car search keeps results visible when the IME only resizes the window',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 900);
      tester.view.devicePixelRatio = 1.5;
      addTearDown(tester.view.reset);
      final host = FakePlayerHost(tester);
      await tester.pumpWidget(const DiPlayer());
      await tester.pump();
      await host.library();
      await host.time('c', playing: false);
      await tester.tap(find.byTooltip('曲库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部歌曲'));
      await tester.pumpAndSettle();

      final field = find.byType(TextField);
      final title = find.text('本地曲库');
      final playback = find.byKey(const ValueKey('car-playback-controls'));
      Finder result(String label) => find.widgetWithText(ListTile, label);
      expect(title, findsOneWidget);
      expect(playback, findsOneWidget);
      await tester.tap(field);
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(1920, 330);
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      expect(playback, findsNothing);
      expect(tester.testTextInput.isVisible, isTrue);
      expect(result('曲目 2').hitTestable(), findsOneWidget);
      expect(result('曲目 10').hitTestable(), findsOneWidget);
      expect(tester.getRect(result('曲目 10')).bottom, lessThanOrEqualTo(220));

      await tester.drag(result('曲目 2'), const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(result('公路').hitTestable(), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.enterText(field, '公路');
      await tester.pumpAndSettle();
      expect(result('曲目 2'), findsNothing);
      expect(result('公路').hitTestable(), findsOneWidget);

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(result('公路').hitTestable(), findsOneWidget);
      expect(playback, findsNothing);
      tester.view.physicalSize = const Size(1920, 900);
      await tester.pumpAndSettle();
      expect(title, findsOneWidget);
      expect(playback, findsOneWidget);
      expect(result('公路').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Refresh preserves playback and USB reconnect preserves the queue and position',
    (tester) async {
      final host = FakePlayerHost(
        tester,
        resume: jsonEncode({
          'id': 'b',
          'pos': 5250,
          'order': ['b', 'a'],
        }),
      );
      final player = Player();
      addTearDown(player.dispose);
      await player.start();

      await host.library(cached: true);
      expect(player.loading, isTrue);
      expect(player.tracks.map((track) => track.id), ['a', 'b', 'c']);
      expect(player.position, 5250);
      player.toggle();
      await host.time('b', playing: true);
      await host.emit('scanProgress', 3);
      expect(player.scanned, 3);
      await host.emit('scanProgress', ['音乐目录', 8]);
      expect(player.scanSource, '音乐目录');
      expect(player.scanned, 8);
      await host.library(sameSource: true);
      expect(player.playing, isTrue);
      expect(host.called('load'), hasLength(1));
      expect(player.queue.map((track) => track.id), ['b', 'a']);

      await host.emit('disconnected', 'U 盘未连接');
      expect(player.available, isFalse);
      expect(player.playing, isFalse);
      final savedPosition = player.position;
      player.toggle();
      expect(host.called('toggle'), hasLength(1));
      await host.library(sameSource: true);
      expect(player.available, isTrue);
      expect(player.queue.map((track) => track.id), ['b', 'a']);
      expect(
        host.called('load').last.arguments,
        containsPair('position', savedPosition),
      );
      expect(host.called('load').last.arguments, containsPair('play', false));

      await host.emit('loading', true);
      await host.emit('scanCancelled', true);
      expect(player.loading, isFalse);
      expect(player.tracks, hasLength(3));
    },
  );

  testWidgets(
    'Playback modes, enqueue, removal, and clear preserve queue rules',
    (tester) async {
      final host = FakePlayerHost(tester);
      final player = Player();
      addTearDown(player.dispose);
      await player.start();
      await host.library();

      final [a, b, c] = player.tracks;
      player.playGroup([a, b], b);
      player.step(1);
      expect(player.id, 'b');
      player.setRepeat(RepeatMode.all);
      player.step(1);
      expect(player.id, 'a');
      player.enqueue(c, next: true);
      expect(player.order, ['a', 'c', 'b']);
      player.toggleShuffle();
      expect(player.order.first, 'a');
      final beforeRemoval = List<String>.of(player.order);
      final undo = player.removeFromQueue(c);
      expect(player.order, isNot(contains(c.id)));
      expect(undo?.call(), isTrue);
      expect(player.order, beforeRemoval);
      final staleUndo = player.removeFromQueue(c);
      player.toggleShuffle();
      expect(staleUndo?.call(), isFalse);
      expect(player.order, ['a', 'b']);
      player.setRepeat(RepeatMode.one);
      await host.emit('ended', 'a');
      expect(host.called('load').last.arguments, containsPair('id', 'a'));
      expect(host.called('load').last.arguments, containsPair('play', true));
      player.clearUpcoming();
      expect(player.order, ['a']);
      player.removeFromQueue(a);
      expect(player.order, ['a']);
      player.setRepeat(RepeatMode.off);
      await host.emit('ended', 'a');
      expect(host.called('load').last.arguments, containsPair('play', false));
    },
  );

  testWidgets(
    'Catalog restores collections and retains playlist entries on an unavailable drive',
    (tester) async {
      final host = FakePlayerHost(
        tester,
        catalog: jsonEncode({
          'favorites': ['a'],
          'recent': ['c'],
          'playlists': [
            {
              'id': 'drive',
              'name': '公路歌单',
              'tracks': ['missing', 'b'],
            },
          ],
        }),
      );
      final player = Player();
      addTearDown(player.dispose);
      await player.start();
      await host.library();

      expect(player.favorites.single.id, 'a');
      expect(player.recent.single.id, 'c');
      expect(player.search('海岸 10-track').single.id, 'b');
      expect(player.search('gonglu').single.id, 'c');
      expect(player.search('gl').single.id, 'c');
      expect(player.search('旧元数据专属名称'), isEmpty);
      await host.emit('mediaPlaySearch', 'gonglu');
      expect(player.track?.id, 'c');
      final playlist = player.playlists.single;
      player.addToPlaylist(playlist, player.tracks.first);
      player.movePlaylistTrack(playlist, player.tracks.first, player.tracks[1]);
      player.renamePlaylist(playlist, '通勤');
      player.playGroup(player.tracks, player.tracks.first);
      await host.time('a', playing: true);
      final catalog = jsonDecode(
        host.called('saveCatalog').last.arguments as String,
      );
      expect(catalog['recent'], ['a', 'c']);
      expect(catalog['playlists'], [
        {
          'id': 'drive',
          'name': '通勤',
          'tracks': ['missing', 'a', 'b'],
        },
      ]);
    },
  );

  testWidgets(
    'Library can add a song to the queue and create a local playlist',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final host = FakePlayerHost(tester);
      await tester.pumpWidget(const DiPlayer());
      await tester.pump();
      await host.library();

      await tester.tap(find.byTooltip('曲库'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全部歌曲'));
      await tester.pumpAndSettle();
      final song = find.byKey(const ValueKey('c')).hitTestable();
      expect(song, findsOneWidget);
      final actions = find.descendant(
        of: song,
        matching: find.byTooltip('曲目操作'),
      );
      final duration = find.descendant(of: song, matching: find.text('0:26'));
      final durationRect = tester.getRect(duration);
      await tester.tap(actions);
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏歌曲'));
      await tester.pumpAndSettle();
      expect(tester.getRect(duration), durationRect);

      await tester.tap(actions);
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一首播放'));
      await tester.pumpAndSettle();
      final queue = jsonDecode(host.called('save').last.arguments as String);
      expect(queue['order'], ['a', 'c', 'b']);

      await tester.tap(actions);
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建歌单'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '在路上');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('歌单'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextButton, '文件夹'), findsNothing);
      expect(find.text('CD1'), findsOneWidget);
      expect(find.text('CD2'), findsOneWidget);
      await tester.tap(find.text('CD1'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is ListTile && widget.key == const ValueKey('a'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('b')), findsOneWidget);
      expect(find.byKey(const ValueKey('c')), findsNothing);
      await tester.tap(find.byTooltip('返回歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('在路上'));
      await tester.pumpAndSettle();
      expect(find.text('公路'), findsOneWidget);
      await tester.tap(find.byTooltip('返回歌单'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextButton, '歌手'), findsOneWidget);
      expect(find.text('专辑'), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, '全部歌曲'));
      await tester.pumpAndSettle();
      for (final id in ['a', 'b', 'c']) {
        expect(find.byKey(ValueKey(id)), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('No compact search entry; back still backgrounds playback', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final host = FakePlayerHost(tester);
    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await host.library();
    expect(find.byTooltip('搜索本地音乐'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
    await host.time('a', playing: true);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(host.called('background'), hasLength(1));
  });
}

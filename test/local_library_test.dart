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
    'album': '专辑',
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
    'album': '专辑',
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
    'album': '专辑',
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
    List<Map<String, Object>> tracks = songs,
  }) => emit(
    'library',
    jsonEncode({
      'label': 'U 盘',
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
      player.removeFromQueue(c);
      player.toggleShuffle();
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
    'Search can add a song to the queue and create a local playlist',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final host = FakePlayerHost(tester);
      await tester.pumpWidget(const DiPlayer());
      await tester.pump();
      await host.library();

      await tester.tap(find.byTooltip('搜索本地音乐'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '01-drive');
      await tester.pumpAndSettle();
      expect(find.text('公路'), findsOneWidget);
      await tester.tap(find.byTooltip('曲目操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一首播放'));
      await tester.pumpAndSettle();
      final queue = jsonDecode(host.called('save').last.arguments as String);
      expect(queue['order'], ['a', 'c', 'b']);

      await tester.tap(find.byTooltip('曲目操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('加入歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建歌单'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), '在路上');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭搜索'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('我的歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('在路上'));
      await tester.pumpAndSettle();
      expect(find.text('公路'), findsOneWidget);
      await tester.tap(find.byTooltip('返回收藏与歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '专辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '专辑'));
      await tester.pumpAndSettle();
      final albumRows = [
        'a',
        'b',
        'c',
      ].map((id) => tester.getTopLeft(find.byKey(ValueKey(id))).dy).toList();
      expect(albumRows, orderedEquals([...albumRows]..sort()));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Compact search stays visible when the keyboard opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final host = FakePlayerHost(tester);
    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await host.library();
    await tester.tap(find.byTooltip('搜索本地音乐'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'gonglu');
    await tester.pumpAndSettle();
    expect(find.text('公路'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('关闭搜索'));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await host.time('a', playing: true);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(host.called('background'), hasLength(1));
  });
}

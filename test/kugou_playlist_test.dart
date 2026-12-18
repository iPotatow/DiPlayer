import 'dart:async';
import 'dart:convert';

import 'package:diplayer/kugou_page.dart';
import 'package:diplayer/kugou_playlist.dart';
import 'package:diplayer/main.dart';
import 'package:diplayer/player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _store = MethodChannel('diplayer/kugou-session');
const _session = KugouSession('42', 'test-token', '车主');

void main() {
  test('LX uses target catalog IDs and rejects mismatched recordings', () {
    const song = KugouSong('测试', '歌手', durationMs: 180000);
    const quality = KugouDownloadQuality.high;
    expect(lxLabels.keys, ['kg', 'kw', 'tx', 'wy']);
    final kw = matchLxTrack(song, 'kw', {
      'abslist': [
        {'SONGNAME': '测试', 'ARTIST': '歌手', 'MUSICRID': 'MUSIC_42'},
      ],
    }, quality);
    expect(kw['songmid'], '42');
    expect(kw.containsKey('hash'), isFalse);
    final tx = matchLxTrack(song, 'tx', {
      'data': {'song': {'list': [
        {'songname': '测试', 'singer': [{'name': '歌手'}], 'songmid': 'abc'},
      ]}},
    }, quality);
    expect(tx['songmid'], 'abc');
    Map<String, Object?> lookup(String artist, int duration) =>
        matchLxTrack(song, 'wy', {
          'result': {'songs': [
            {'name': '测试', 'artists': [{'name': artist}], 'duration': duration, 'id': 12},
          ]},
        }, quality);
    expect(lookup('歌手', 181000)['songmid'], 12);
    expect(() => lookup('其他', 180000), throwsA(isA<KugouException>()));
    expect(() => lookup('歌手', 190000), throwsA(isA<KugouException>()));
  });

  test('Cloud pages preserve file hashes, metadata and pagination', () {
    const hash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final page = KugouPlaylistApi.parseCloudPage({
      'list_count': 51,
      'list': [
        {
          'name': '歌手 - 曲目.flac',
          'hash': hash,
          'ext': 'flac',
          'audio_id': 42,
          'timelen': 123000,
        },
      ],
    }, 1);
    expect(page.hasMore, isTrue);
    final song = page.items.single;
    expect(song.title, '曲目');
    expect(song.artist, '歌手');
    expect(song.songId, '42');
    expect(song.durationMs, 123000);
    expect(song.qualities['flac']?['hash'], hash);
    for (final value in [null, '', []]) {
      final empty = KugouPlaylistApi.parseCloudPage({
        'list_count': 0,
        'list': value,
      }, 1);
      expect(empty.items, isEmpty);
      expect(empty.hasMore, isFalse);
    }
  });

  testWidgets('Kugou keeps the active playback bar centered and tappable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    tester.view.padding = const FakeViewPadding(top: 84, bottom: 96);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(Player.channel, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(_store, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(Player.channel, null);
      messenger.setMockMethodCallHandler(_store, null);
    });
    Future<void> emit(String event, Map<String, Object> state) async {
      await messenger.handlePlatformMessage(
        Player.channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('event', [event, jsonEncode(state)]),
        ),
        (_) {},
      );
      await tester.pump();
    }

    await tester.pumpWidget(const DiPlayer());
    await tester.pump();
    await emit('library', {
      'label': 'U 盘',
      'tracks': [
        {
          'id': 'one',
          'title': '播放中的歌曲',
          'artist': '测试歌手',
          'folder': '本地歌单',
          'ms': 210000,
        },
      ],
    });
    await emit('time', {
      'id': 'one',
      'playing': true,
      'duration': 210000,
      'ms': 27000,
    });
    final pause = find.byTooltip('暂停').hitTestable();
    final before = tester.getRect(pause);
    expect(
      before.center.dx,
      closeTo(
        tester
            .getCenter(find.byKey(const ValueKey('car-playback-controls')))
            .dx,
        .01,
      ),
    );
    await tester.tap(find.byTooltip('曲库'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.tap(find.text('我的酷狗歌单'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('扫码登录'), findsOneWidget);
    expect(tester.getRect(pause), before);
    await tester.tap(pause);
    await tester.pump();
    expect(calls.where((call) => call.method == 'toggle'), hasLength(1));
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.text('检查更新').hitTestable(), findsOneWidget);
    expect(tester.getRect(pause), before);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('扫码登录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Keeps the 1080p dashboard around My Kugou Playlists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.5;
    tester.view.padding = const FakeViewPadding(top: 84, bottom: 96);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(Player.channel, (_) async => null);
    messenger.setMockMethodCallHandler(_store, (_) async => null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(Player.channel, null);
      messenger.setMockMethodCallHandler(_store, null);
    });

    await tester.pumpWidget(const DiPlayer());
    await messenger.handlePlatformMessage(
      Player.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('event', ['library', '{"label":"","tracks":[]}']),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('曲库'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '歌单'));
    await tester.pumpAndSettle();
    final entry = find.widgetWithText(OutlinedButton, '我的酷狗歌单');
    expect(entry.hitTestable(), findsOneWidget);
    expect(find.text('还没有本地歌单').hitTestable(), findsOneWidget);
    expect(
      find.ancestor(of: entry, matching: find.byType(Scrollable)),
      findsNothing,
    );
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text('扫码登录'), findsOneWidget);
    expect(find.byKey(const ValueKey('car-navigation')), findsOneWidget);
    expect(find.byTooltip('曲库'), findsOneWidget);
    final kugouNavigator = tester.state<NavigatorState>(
      find.descendant(of: find.byType(Deck), matching: find.byType(Navigator)),
    );

    await tester.tap(find.byTooltip('首页'));
    await tester.pumpAndSettle();
    expect(find.text('扫码登录'), findsNothing);
    await tester.tap(find.byTooltip('曲库'));
    await tester.pumpAndSettle();
    expect(find.text('扫码登录'), findsOneWidget);
    expect(
      tester.state<NavigatorState>(
        find.descendant(
          of: find.byType(Deck),
          matching: find.byType(Navigator),
        ),
      ),
      same(kugouNavigator),
    );

    await tester.tap(find.byTooltip('曲库'));
    await tester.pumpAndSettle();
    expect(find.text('扫码登录'), findsNothing);
    await tester.tap(find.text('我的酷狗歌单'));
    await tester.pumpAndSettle();
    expect(find.text('扫码登录'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('扫码登录'), findsNothing);
    expect(find.text('我的酷狗歌单'), findsOneWidget);
    expect(find.byKey(const ValueKey('car-navigation')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('QR confirmation loads the account playlists and their tracks', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 360);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 22, bottom: 28);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    final api = _PlaylistApi();
    String? record;
    messenger.setMockMethodCallHandler(_store, (call) async {
      switch (call.method) {
        case 'read':
          return record;
        case 'write':
          record = call.arguments as String;
        case 'clear':
          record = null;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_store, null));

    MaterialApp app({required Key key}) => MaterialApp(
      home: KugouPage(key: key, createApi: () => api),
    );

    await tester.pumpWidget(app(key: const ValueKey(1)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码登录'));
    await tester.pumpAndSettle();
    expect(find.text('请用手机酷狗音乐概念版扫码。'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.text('已扫码，请在手机上确认登录。'), findsOneWidget);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(jsonDecode(record!), _session.toJson());
    expect(find.text('车主的酷狗歌单'), findsOneWidget);
    expect(find.text('我的自建歌单'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(find.text('收藏的歌单'), findsOneWidget);
    expect(api.pages, [1, 2]);
    expect(find.byType(Divider), findsNWidgets(2));
    expect(find.text('我的云盘'), findsOneWidget);
    expect(api.openedId, isNull);

    await tester.tap(find.text('收藏的歌单'));
    await tester.pumpAndSettle();
    expect(find.text('测试曲目'), findsOneWidget);
    expect(find.text('测试歌手'), findsOneWidget);
    expect(api.openedId, '2');
    expect(find.byType(Divider), findsNothing);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的云盘'));
    await tester.pumpAndSettle();
    expect(api.openedId, KugouPlaylist.cloud.id);
    expect(find.text('测试曲目'), findsOneWidget);
    expect(find.text('酷狗 ▾'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(app(key: const ValueKey(2)));
    await tester.pumpAndSettle();
    expect(find.text('车主的酷狗歌单'), findsOneWidget);
    expect(api.pages, [1, 2, 1]);
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    expect(record, isNull);
    expect(find.text('扫码登录'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Defaults to the highest quality offered without FLAC', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _store,
      (_) async => jsonEncode(_session.toJson()),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(_store, null));
    final api = _PlaylistApi(
      downloadsEnabled: true,
      sourceQualities: [
        KugouDownloadQuality.standard,
        KugouDownloadQuality.high,
      ],
    )..sourceUrl = 'https://audio.test/source.js';
    await tester.pumpWidget(MaterialApp(home: KugouPage(createApi: () => api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的自建歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下载平台'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('洛雪音源'));
    await tester.pumpAndSettle();

    expect(find.text('320 kbps'), findsOneWidget);
    await tester.tap(find.byTooltip('下载到 U 盘'));
    await tester.pumpAndSettle();
    expect(api.downloaded, [('测试曲目', KugouDownloadQuality.high)]);
  });

  testWidgets('Uses the best known quality for an individual song', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _store,
      (_) async => jsonEncode(_session.toJson()),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(_store, null));
    final api = _PlaylistApi(
      downloadsEnabled: true,
      songQualities: const {'320k': {}},
    )..sourceUrl = 'https://audio.test/source.js';
    await tester.pumpWidget(MaterialApp(home: KugouPage(createApi: () => api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的自建歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下载平台'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('洛雪音源'));
    await tester.pumpAndSettle();

    expect(find.text('FLAC 无损'), findsOneWidget);
    await tester.tap(find.byTooltip('下载到 U 盘'));
    await tester.pumpAndSettle();
    expect(api.downloaded, [('测试曲目', KugouDownloadQuality.high)]);
    expect(find.textContaining('320 kbps 已下载'), findsOneWidget);
  });

  testWidgets('Downloads a song and reports a batch spanning multiple pages', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _store,
      (_) async => jsonEncode(_session.toJson()),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(_store, null));
    final api = _PlaylistApi(downloadsEnabled: true);
    await tester.pumpWidget(MaterialApp(home: KugouPage(createApi: () => api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我的自建歌单'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下载平台'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('洛雪音源'));
    await tester.pumpAndSettle();

    const link = 'https://audio.test/source.js';
    await tester.tap(find.text('设置音源链接'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'file:///source.js');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入有效的 HTTPS 音源链接'), findsOneWidget);
    expect(api.sourceUrl, isNull);
    await tester.enterText(find.byType(TextFormField), ' $link ');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(api.sourceUrl, link);
    expect(find.textContaining('测试洛雪音源'), findsOneWidget);
    expect(find.text('FLAC 无损'), findsOneWidget);
    await tester.tap(find.text('更换音源'));
    await tester.pumpAndSettle();
    expect(find.text(link), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下载音质'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('320 kbps'));
    await tester.pumpAndSettle();
    final download = find.byTooltip('下载到 U 盘');
    final controlSize = tester.getSize(download);
    final completing = Completer<void>();
    api.downloadGate = completing.future;
    await tester.tap(download);
    await tester.pump();
    await tester.pump();
    final activeRow = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '测试曲目'),
    );
    expect(activeRow.trailing, isA<SizedBox>());
    final trailing = activeRow.trailing! as SizedBox;
    expect(Size(trailing.width!, trailing.height!), controlSize);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    completing.complete();
    api.downloadGate = null;
    await tester.pumpAndSettle();
    expect(find.text('已保存到 U 盘的「我的自建歌单」歌单。'), findsOneWidget);
    expect(api.downloaded, [('测试曲目', KugouDownloadQuality.high)]);

    await tester.tap(find.byTooltip('下载音质'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('FLAC 无损'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载歌单'));
    await tester.pumpAndSettle();
    expect(find.textContaining('U 盘 / 我的自建歌单'), findsWidgets);
    await tester.tap(find.text('开始下载'));
    await tester.pumpAndSettle();
    expect(api.songPages, [1, 1, 2]);
    expect(api.downloaded, [
      ('测试曲目', KugouDownloadQuality.high),
      ('测试曲目', KugouDownloadQuality.lossless),
      ('未提供完整音频的曲目', KugouDownloadQuality.lossless),
    ]);
    expect(api.refreshes, 2);
    expect(find.text('已保存 1 首 · 已存在 0 首 · 失败 1 首'), findsOneWidget);
    await tester.tap(find.text('查看失败曲目'));
    await tester.pumpAndSettle();
    expect(find.text('未提供完整音频的曲目'), findsOneWidget);
    expect(find.text('酷狗未提供完整 MP3。'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(api.downloaded.last, ('未提供完整音频的曲目', KugouDownloadQuality.lossless));
    expect(api.downloaded, hasLength(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Expired QR can be replaced and polling stops after leaving', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_store, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(_store, null));
    final api = _PlaylistApi(status: KugouQrStatus.expired);
    await tester.pumpWidget(MaterialApp(home: KugouPage(createApi: () => api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码登录'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('二维码已过期，请重新获取。'), findsOneWidget);
    await tester.tap(find.text('扫码登录'));
    await tester.pumpAndSettle();
    expect(api.created, 2);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(api.polls, 1);
    expect(api.closed, isTrue);
  });
}

class _PlaylistApi extends KugouPlaylistApi {
  _PlaylistApi({
    this.status = KugouQrStatus.confirm,
    this.downloadsEnabled = false,
    this.sourceQualities = KugouDownloadQuality.values,
    this.songQualities = const {},
  });

  final bool downloadsEnabled;
  final List<KugouDownloadQuality> sourceQualities;
  final Map<String, Map<String, Object?>> songQualities;
  final songPages = <int>[];
  final downloaded = <(String, KugouDownloadQuality)>[];
  int refreshes = 0;
  Future<void>? downloadGate;

  final KugouQrStatus status;
  final pages = <int>[];
  String? openedId;
  int created = 0, polls = 0;
  bool closed = false;

  @override
  Future<KugouQr> createQr() async {
    created++;
    return (
      key: 'test-key',
      image: base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
        '/x8AAwMCAO+/l2sAAAAASUVORK5CYII=',
      ),
    );
  }

  @override
  Future<KugouQrResult> checkQr(String key) async {
    expect(key, 'test-key');
    if (++polls == 1) return (status: status, session: null);
    return (status: KugouQrStatus.signedIn, session: _session);
  }

  @override
  Future<KugouPageResult<KugouPlaylist>> playlists(
    KugouSession session,
    int page,
  ) async {
    expect(session.toJson(), _session.toJson());
    pages.add(page);
    return (
      items: page == 1
          ? [const KugouPlaylist('1', '', '我的自建歌单', 1)]
          : [const KugouPlaylist('2', 'collection_test', '收藏的歌单', 1)],
      hasMore: page == 1,
    );
  }

  @override
  Future<KugouPageResult<KugouSong>> songs(
    KugouSession session,
    KugouPlaylist playlist,
    int page,
  ) async {
    expect(session.toJson(), _session.toJson());
    openedId = playlist.id;
    songPages.add(page);
    if (downloadsEnabled) {
      return (
        items: [
          if (page == 1)
            KugouSong(
              '测试曲目',
              '测试歌手',
              hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
              qualities: songQualities,
            )
          else
            const KugouSong(
              '未提供完整音频的曲目',
              '测试歌手',
              hash: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
            ),
        ],
        hasMore: page == 1,
      );
    }
    return (
      items: [
        const KugouSong(
          '测试曲目',
          '测试歌手',
          hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        ),
      ],
      hasMore: false,
    );
  }

  @override
  Future<LxDownloadSource?> downloadSource({String? url}) async {
    if (url != null) sourceUrl = url;
    if (sourceUrl == null) return null;
    return (name: '测试洛雪音源', url: sourceUrl, qualities: sourceQualities,
      platforms: {'kg': sourceQualities});
  }

  String? sourceUrl;

  @override
  Future<String?> downloadDestination() async => 'content://test/tree/usb';

  @override
  Future<KugouDownloadResult> download(
    KugouSong song,
    String destination, {
    required String playlistName,
    KugouSession? cloudSession,
    bool cloudOnly = false,
    String lxPlatform = 'kg',
    KugouDownloadQuality quality = KugouDownloadQuality.standard,
  }) async {
    expect(destination, 'content://test/tree/usb');
    expect(playlistName, '我的自建歌单');
    downloaded.add((song.title, quality));
    await downloadGate;
    if (song.title != '测试曲目') throw const KugouException('酷狗未提供完整 MP3。');
    return KugouDownloadResult.saved;
  }

  @override
  Future<void> refreshDownloads(String destination) async => refreshes++;

  @override
  void close() => closed = true;
}

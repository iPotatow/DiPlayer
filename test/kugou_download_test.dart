import 'dart:convert';
import 'dart:io';

import 'package:diplayer/kugou_playlist.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _LocalKugou extends HttpOverrides {
  _LocalKugou(this.origin);

  final Uri origin;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _LocalClient(super.createHttpClient(context), origin);
}

class _LocalClient implements HttpClient {
  _LocalClient(this.client, this.origin);

  final HttpClient client;
  final Uri origin;

  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      client.openUrl(method, origin.replace(path: url.path, query: url.query));

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  void close({bool force = false}) => client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('diplayer/kugou-download');
  const lx = MethodChannel('diplayer/lx-source');
  const hash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  test('Primary initialization failure uses backup without overwriting primary', () async {
    const backup = MethodChannel('diplayer/lx-source-backup');
    final messenger = binding.defaultBinaryMessenger;
    final api = KugouPlaylistApi();
    addTearDown(api.close);
    addTearDown(() {
      messenger.setMockMethodCallHandler(lx, null);
      messenger.setMockMethodCallHandler(backup, null);
    });
    messenger.setMockMethodCallHandler(lx, (call) async {
      throw PlatformException(code: 'lx_source');
    });
    messenger.setMockMethodCallHandler(backup, (call) async {
      expect(call.method, 'source');
      return {
        'name': '备用测试',
        'url': 'https://backup.example.test/script',
        'qualities': ['flac'],
      };
    });
    final source = await api.downloadSource();
    expect(source?.url, isNull);
    expect(source?.qualities, [KugouDownloadQuality.lossless]);
    await expectLater(
      api.downloadSource(url: 'https://primary.example.test/script'),
      throwsA(isA<PlatformException>()),
    );
  });

  const usbRoot = 'content://test.documents/tree/usb';
  const coverBytes = [0xff, 0xd8, 0xff, 0xd9];
  const expectedLrc = '[00:01.250]同步歌词';
  for (final outcome in [
    'complete',
    'cloud',
    'cloud-fallback',
    'cloud-only-miss',
    'partial',
    'fallback',
    'preferred',
    'both-failed',
    'unavailable',
    'wrong-format',
    'cancelled',
    'usb-failed',
  ]) {
    final complete = outcome != 'partial';
    test('Saves only complete Kugou downloads to USB ($outcome)', () async {
      final directory = await Directory.systemTemp.createTemp('diplayer-test-');
      addTearDown(() => directory.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var audioRequests = 0;
      var exported = 0;
      final savedOnUsb = <String>{};
      var validated = 0;
      final requests = <String, Map<String, String>>{};
      final requestedQualities = <String>[];
      server.listen((request) async {
        requests[request.uri.path] = request.uri.queryParameters;
        final response = request.response;
        switch (request.uri.path) {
          case '/v4/get_list_all_file':
            await request.drain<void>();
            response.write(
              jsonEncode({
                'status': 1,
                'data': {
                  'count': 1,
                  'info': [
                    {
                      'name': '测试歌手 - 测试曲目.mp3',
                      'album_id': 17,
                      'mixsongid': 42,
                      'audio_info': {
                        'hash': hash.toUpperCase(),
                        'timelength': 30000,
                        'audio_id': 99,
                        'hash_320': outcome == 'cloud'
                            ? '08d6c05a21512a79a1dfeb9d2a8f262f'
                            : 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
                        'hash_flac': 'cccccccccccccccccccccccccccccccc',
                      },
                    },
                  ],
                },
              }),
            );
          case '/bsstrackercdngz/v2/query_musicclound_url':
            expect(request.uri.queryParameters['token'], 'test-token');
            expect(request.uri.queryParameters['userid'], '123');
            expect(request.uri.queryParameters['hash'], outcome == 'cloud'
                ? '08d6c05a21512a79a1dfeb9d2a8f262f' : hash);
            response.write(jsonEncode({
              'status': 1,
              'url': ['https://cdn.kugou.com/audio.mp3'],
            }));
          case '/audio.mp3':
          case '/audio.flac':
            audioRequests++;
            response.add(complete ? [1, 2, 3, 4] : [1, 2]);
          case '/app/i/getSongInfo.php' when outcome == 'complete':
            expect(request.uri.queryParameters['hash'], hash.toUpperCase());
            expect(request.uri.queryParameters['cmd'], 'playInfo');
            response.write(
              jsonEncode({'album_img': 'https://cover.test/{size}/front.jpg'}),
            );
          case '/400/front.jpg':
            response.add(coverBytes);
          case '/search' when outcome == 'complete':
            expect(request.uri.queryParameters['hash'], hash);
            expect(request.uri.queryParameters['timelength'], '30000');
            expect(request.uri.queryParameters.containsKey('token'), isFalse);
            response.write(
              jsonEncode({
                'candidates': [
                  {
                    'id': 42,
                    'accesskey': 'test-key',
                    'krctype': audioRequests == 3 ? 1 : 0,
                  },
                ],
              }),
            );
          case '/download':
            expect(request.uri.queryParameters['id'], '42');
            expect(request.uri.queryParameters['accesskey'], 'test-key');
            final krc = audioRequests == 3;
            expect(request.uri.queryParameters['fmt'], krc ? 'krc' : 'lrc');
            final bytes = krc
                ? _krcFixture('[1250,900]<0,900,0>同步歌词')
                : utf8.encode(expectedLrc);
            response.write(
              jsonEncode({
                'fmt': krc ? 'krc' : 'lrc',
                'content': base64Encode(bytes),
              }),
            );
          default:
            response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      const backup = MethodChannel('diplayer/lx-source-backup');
      var backupChecks = 0;
      var backupAttempts = 0;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(backup, (call) async {
        if (call.method == 'preferBackup') {
          expect((call.arguments as Map)['enabled'], isTrue);
          return null;
        }
        if (call.method == 'source') {
          backupChecks++;
          return {
            'name': '备用源',
            'preferBackup': outcome == 'preferred',
            'qualities': [if (['fallback', 'preferred', 'both-failed'].contains(outcome)) '128k' else '320k'],
          };
        }
        expect(call.method, 'resolve');
        expect((call.arguments as Map)['quality'], '128k');
        backupAttempts++;
        if (outcome == 'both-failed') throw PlatformException(code: 'lx_source', message: '脚本异常');
        if (outcome == 'preferred') requestedQualities.add('128k');
        return 'https://backup.example.test/audio.mp3';
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(backup, null),
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(lx, (call) async {
        expect(call.method, 'resolve');
        final payload = call.arguments as Map;
        final quality = payload['quality'] as String;
        requestedQualities.add(quality);
        final track = payload['musicInfo'] as Map;
        expect(track['name'], '测试曲目');
        expect(track['singer'], '测试歌手');
        expect(track['source'], 'kg');
        expect(track['hash'], hash.toUpperCase());
        expect(track['albumId'], '17');
        expect(track['albumAudioId'], '42');
        expect(track['songmid'], '99');
        expect(track['interval'], '00:30');
        expect(
          track['_types']['flac']['hash'],
          'cccccccccccccccccccccccccccccccc',
        );
        expect(payload.containsKey('token'), isFalse);
        if (['unavailable', 'fallback', 'both-failed'].contains(outcome)) return null;
        return 'https://cdn.example.test/audio.${quality == 'flac' ? 'flac' : 'mp3'}';
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(lx, null),
      );

      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        switch (call.method) {
          case 'destination':
            return outcome == 'cancelled' ? null : usbRoot;
          case 'existsOnUsb':
            final args = call.arguments as Map;
            expect(args['destination'], usbRoot);
            expect(args['hash'], hash);
            expect(args['playlistName'], '歌单');
            return savedOnUsb.contains(args['quality']);
          case 'directory':
            return directory.path;
          case 'audioDuration':
            final audioArgs = call.arguments as Map;
            final path = audioArgs['path'] as String;
            final quality = audioArgs['quality'];
            expect(
              path,
              endsWith(quality == 'flac' ? '/audio.flac' : '/audio.mp3'),
            );
            expect(
              await File(path).readAsBytes(),
              complete ? [1, 2, 3, 4] : [1, 2],
            );
            validated++;
            if (outcome == 'wrong-format')
              throw PlatformException(code: 'invalid_audio');
            return complete ? 30000 : 5000;
          case 'writeToUsb':
            final args = call.arguments as Map;
            expect(args['destination'], usbRoot);
            expect(args['hash'], hash);
            expect(args['playlistName'], '歌单');
            expect(args['title'], '测试曲目');
            expect(args['artist'], '测试歌手');
            if (outcome == 'complete') {
              expect(args['cover'], coverBytes);
              expect(args['lyrics'], expectedLrc);
            } else {
              expect(args.containsKey('cover'), isFalse);
              expect(args.containsKey('lyrics'), isFalse);
            }
            expect(await File(args['path'] as String).readAsBytes(), [
              1,
              2,
              3,
              4,
            ]);
            exported++;
            if (outcome == 'usb-failed') {
              throw PlatformException(code: 'usb_write');
            }
            if (outcome != 'cloud') expect(requestedQualities.last, switch (args['quality']) {
              '128' => '128k',
              '320' => '320k',
              _ => 'flac',
            });
            savedOnUsb.add(args['quality'] as String);
            return null;
        }
        throw MissingPluginException(call.method);
      });
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );

      await HttpOverrides.runWithHttpOverrides(() async {
        final api = KugouPlaylistApi();
        addTearDown(api.close);
        final session = KugouSession.fromJson({
          'userid': '123',
          'token': 'test-token',
        });
        final destination = await api.downloadDestination();
        if (outcome == 'cancelled') {
          expect(destination, isNull);
          expect(requests, isEmpty);
          expect(directory.listSync(), isEmpty);
          return;
        }
        expect(destination, usbRoot);
        final page = await api.songs(
          session,
          const KugouPlaylist('5', '', '歌单', 1),
          1,
        );
        final song = page.items.single;
        expect(song.artist, '测试歌手');
        expect(song.durationMs, 30000);
        Future<KugouDownloadResult> download([
          KugouDownloadQuality quality = KugouDownloadQuality.standard,
        ]) => api.download(
          song,
          destination!,
          playlistName: '歌单',
          quality: quality,
          cloudSession: outcome.startsWith('cloud') ? session : null,
          cloudOnly: outcome == 'cloud-only-miss',
        );
        if (outcome == 'cloud') {
          expect(await download(KugouDownloadQuality.high),
              KugouDownloadResult.savedViaCloud);
          expect(requestedQualities, isEmpty);
          expect(exported, 1);
        } else if (outcome == 'cloud-fallback') {
          expect(await download(), KugouDownloadResult.saved);
          expect(requestedQualities, ['128k']);
          expect(exported, 1);
        } else if (outcome == 'cloud-only-miss') {
          await expectLater(download(), throwsA(isA<KugouException>()));
          expect(requestedQualities, isEmpty);
          expect(validated, 0);
          expect(exported, 0);
        } else if (outcome == 'complete') {
          for (final quality in KugouDownloadQuality.values) {
            expect(await download(quality), KugouDownloadResult.saved);
            expect(await download(quality), KugouDownloadResult.alreadySaved);
          }
          expect(validated, 3);
          expect(exported, 3);
          expect(savedOnUsb, {'128', '320', 'flac'});
        } else if (outcome == 'both-failed') {
          await expectLater(download(), throwsA(isA<KugouException>()
              .having((e) => e.message, 'details', contains('备用源：脚本异常'))));
          expect(exported, 0);
        } else if (outcome == 'fallback' || outcome == 'preferred') {
          if (outcome == 'preferred') await api.preferBackup(true);
          expect(await download(), KugouDownloadResult.savedViaBackup);
          expect(backupAttempts, 1);
          expect(exported, 1);
        } else if (outcome == 'usb-failed') {
          await expectLater(download(), throwsA(isA<PlatformException>()));
          expect(validated, 1);
          expect(exported, 1);
          expect(savedOnUsb, isEmpty);
        } else if (outcome == 'wrong-format') {
          await expectLater(
            download(KugouDownloadQuality.lossless),
            throwsA(isA<PlatformException>()),
          );
          expect(validated, 1);
          expect(exported, 0);
        } else {
          await expectLater(download(), throwsA(isA<KugouException>()));
          expect(validated, outcome == 'partial' ? 1 : 0);
          expect(exported, 0);
        }
        expect(directory.listSync(), isEmpty);
        if (!['fallback', 'preferred', 'both-failed'].contains(outcome)) expect(backupAttempts, 0);
        if (outcome == 'usb-failed' || outcome == 'complete') {
          expect(backupChecks, 0);
        }
        expect(audioRequests, switch (outcome) {
          'complete' => 3,
          'cloud-fallback' => 2,
          'unavailable' || 'both-failed' => 0,
          _ => 1,
        });
        expect(requests.containsKey('/v5/url'), isFalse);
        expect(requests.containsKey('/risk/v3/r_register_dev'), isFalse);
        if (outcome == 'complete') {
          expect(requestedQualities, ['128k', '320k', 'flac']);
        }
        expect(requests['/audio.mp3']?['token'], isNull);
        expect(requests['/audio.flac']?['token'], isNull);
      }, _LocalKugou(Uri.parse('http://127.0.0.1:${server.port}')));
    });
  }
}

List<int> _krcFixture(String text) {
  const key = [
    64,
    71,
    97,
    119,
    94,
    50,
    116,
    71,
    81,
    54,
    49,
    45,
    206,
    210,
    110,
    105,
  ];
  final compressed = zlib.encode(utf8.encode(text));
  return [
    ...ascii.encode('krc1'),
    for (var i = 0; i < compressed.length; i++)
      compressed[i] ^ key[i % key.length],
  ];
}

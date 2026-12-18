import 'package:diplayer/kugou_playlist.dart';
import 'package:diplayer/player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const lx = MethodChannel('diplayer/lx-source');
  const offline = MethodChannel('diplayer/kugou-download');
  String? stored;
  setUp(() {
    stored = null;
    messenger.setMockMethodCallHandler(playerPreferences, (call) async {
      if (call.method == 'saveSources') {
        stored = call.arguments['list'] as String;
        return null;
      }
      return {'list': stored};
    });
  });
  tearDown(() {
    for (final channel in [playerPreferences, lx, offline]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  test(
    'Only Hello World is built in and list changes survive reload',
    () async {
      final initial = (await readLxEntries())!;
      expect(initial.single.name, 'Hello World');
      expect(initial.single.url, isNull);
      await saveLxEntries([
        const LxEntry('A', 'https://a.test'),
        initial.single.toggle(false),
      ]);
      final saved = (await readLxEntries())!;
      expect(saved.first.name, 'A');
      expect(saved.last.enabled, isFalse);
    },
  );

  test(
    'Skip disabled and incompatible sources, retry in order on resolution failure',
    () async {
      await saveLxEntries([
        const LxEntry('A', 'https://a.test'),
        const LxEntry('B', 'https://b.test', enabled: false),
        const LxEntry('C', 'https://c.test'),
        const LxEntry('Hello World', null),
      ]);
      final log = <String>[];
      messenger.setMockMethodCallHandler(
        offline,
        (call) async => call.method == 'existsOnUsb' ? false : '/tmp',
      );
      messenger.setMockMethodCallHandler(lx, (call) async {
        if (call.method == 'activate') {
          final url = call.arguments?['url'] as String?;
          log.add(url ?? 'builtIn');
          return {
            'qualities': [url == 'https://c.test' ? 'flac' : '128k'],
          };
        }
        log.add(call.method);
        throw PlatformException(code: 'lx_source');
      });
      final api = KugouPlaylistApi();
      addTearDown(api.close);
      await expectLater(
        api.download(
          const KugouSong('歌', '歌手', hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'),
          'usb',
          playlistName: '测试',
        ),
        throwsA(isA<KugouException>()),
      );
      expect(log, [
        'https://a.test',
        'resolve',
        'https://c.test',
        'builtIn',
        'resolve',
      ]);
    },
  );

  test('Clean credits without filtering URLs, translations or timed words', () {
    const raw =
        '[00:00]作词：甲\n[00:01]混音: 乙\n[00:02]歌\u200B词\n[00:03]作曲的人\n[00:04]https://example.test\n[00:05]<00:05.00>你好\n[00:05]Hello';
    final lines = Lyric.parse(raw);
    expect(lines.map((l) => l.time), [2000, 3000, 4000, 5000, 5000]);
    expect(
      lines.map((l) => l.text),
      containsAll([
        '歌词',
        '作曲的人',
        'https://example.test',
        '<00:05.00>你好',
        'Hello',
      ]),
    );
    expect(Lyric.parse(raw, clean: false), hasLength(7));
  });
}

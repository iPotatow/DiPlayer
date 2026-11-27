import 'dart:convert';
import 'dart:io';

import 'package:diplayer/kugou.dart';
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
  const hash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

  const usbRoot = 'content://test.documents/tree/usb';
  for (final outcome in ['complete', 'partial', 'cancelled', 'usb-failed']) {
    final complete = outcome != 'partial';
    test('Saves only complete Kugou downloads to USB ($outcome)', () async {
      final directory = await Directory.systemTemp.createTemp('diplayer-test-');
      addTearDown(() => directory.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var audioRequests = 0;
      var exported = 0;
      var savedOnUsb = false;
      var validated = 0;
      final requests = <String, Map<String, String>>{};
      server.listen((request) async {
        requests[request.uri.path] = request.uri.queryParameters;
        final response = request.response;
        switch (request.uri.path) {
          case '/risk/v3/r_register_dev':
            await request.drain<void>();
            response.write('encrypted registration');
          case '/v5/url':
            response.write(
              jsonEncode({
                'status': 1,
                'extName': 'mp3',
                'fileSize': 4,
                'timeLength': 30,
                'url': ['', 'https://cdn.example.test/audio.mp3'],
              }),
            );
          case '/audio.mp3':
            audioRequests++;
            response.add(complete ? [1, 2, 3, 4] : [1, 2]);
          default:
            response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        switch (call.method) {
          case 'destination':
            return outcome == 'cancelled' ? null : usbRoot;
          case 'existsOnUsb':
            expect(call.arguments, {'destination': usbRoot, 'hash': hash});
            return savedOnUsb;
          case 'directory':
            return directory.path;
          case 'registration':
            return {'p': 'test-field', 'key': 'test-key', 'body': 'test-body'};
          case 'decodeRegistration':
            return '{"status":1,"data":{"dfid":"registered-device"}}';
          case 'audioDuration':
            expect(await File(call.arguments as String).readAsBytes(), [
              1,
              2,
              3,
              4,
            ]);
            validated++;
            return 30000;
          case 'writeToUsb':
            final args = call.arguments as Map;
            expect(args['destination'], usbRoot);
            expect(args['hash'], hash);
            expect(args['title'], '测试曲目');
            expect(args['duration'], 30000);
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
            savedOnUsb = true;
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
        final api = KugouApi();
        addTearDown(api.close);
        final session = KugouSession.fromJson({
          'userid': '123',
          'token': 'test-token',
        });
        final song = KugouSong.fromJson({
          'hash': hash,
          'name': '测试曲目',
          'timelen': 30000,
        });
        if (outcome == 'cancelled') {
          expect(await api.download(session, song), isFalse);
          expect(requests, isEmpty);
          expect(directory.listSync(), isEmpty);
          return;
        }
        if (outcome == 'complete') {
          expect(await api.download(session, song), isTrue);
          expect(await api.download(session, song), isTrue);
          expect(validated, 1);
          expect(exported, 1);
        } else if (outcome == 'usb-failed') {
          await expectLater(
            api.download(session, song),
            throwsA(isA<PlatformException>()),
          );
          expect(validated, 1);
          expect(exported, 1);
          expect(savedOnUsb, isFalse);
        } else {
          await expectLater(
            api.download(session, song),
            throwsA(isA<KugouException>()),
          );
          expect(validated, 0);
          expect(exported, 0);
        }
        expect(directory.listSync(), isEmpty);
        expect(audioRequests, 1);
        expect(requests['/v5/url']?['dfid'], 'registered-device');
        expect(requests['/v5/url']?['IsFreePart'], '0');
        expect(requests['/audio.mp3']?['token'], isNull);
      }, _LocalKugou(Uri.parse('http://127.0.0.1:${server.port}')));
    });
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show MethodChannel;

typedef _Json = Map<String, dynamic>;

class KugouException implements Exception {
  const KugouException(this.message);
  final String message;
}

int? _number(Object? value) => int.tryParse(value?.toString() ?? '');

class KugouSession {
  KugouSession.fromJson(_Json json)
    : userId = json['userid']?.toString() ?? '',
      token = json['token']?.toString() ?? '',
      nickname = json['nickname']?.toString() ?? '' {
    if ((_number(userId) ?? 0) <= 0 || token.isEmpty) {
      throw const FormatException('Invalid Kugou session');
    }
  }

  final String userId, token, nickname;

  _Json toJson() => {'userid': userId, 'token': token, 'nickname': nickname};
}

class KugouPlaylist {
  KugouPlaylist.fromJson(_Json json)
    : id = json['listid']?.toString() ?? '',
      globalId = json['global_collection_id']?.toString() ?? '',
      name = json['name']?.toString() ?? '',
      count = _number(json['count']) ?? 0;

  final String id, globalId, name;
  final int count;
}

class KugouSong {
  const KugouSong(
    this.title,
    this.artist,
    this.hash,
    this.albumId,
    this.audioId,
    this.durationMs,
  );
  final String title, artist, hash, albumId, audioId;
  final int? durationMs;
  bool get canResolve => RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(hash);

  factory KugouSong.fromJson(_Json json) {
    final name =
        (json['name'] ?? json['filename'] ?? json['songname'])?.toString() ??
        '未知歌曲';
    final singers = json['singerinfo'];
    final artist = singers is List
        ? singers
              .whereType<_Json>()
              .map((item) => (item['name'] ?? '').toString())
              .where((name) => name.isNotEmpty)
              .join(' / ')
        : (json['singername'] ?? '').toString();
    final audio = json['audio_info'];
    return KugouSong(
      artist.isNotEmpty && name.startsWith('$artist - ')
          ? name.substring(artist.length + 3)
          : name,
      artist,
      (json['hash'] ?? (audio is _Json ? audio['hash'] : null) ?? '')
          .toString(),
      (json['album_id'] ?? '0').toString(),
      (json['album_audio_id'] ?? json['mixsongid'] ?? '0').toString(),
      _number(json['timelen'] ?? (audio is _Json ? audio['timelength'] : null)),
    );
  }
}

typedef KugouResult<T> = ({List<T> items, bool hasMore});

class KugouApi {
  static const _store = MethodChannel('diplayer/kugou-session');
  static const _offline = MethodChannel('diplayer/kugou-download');
  static const _loginHost = 'login-user.kugou.com';
  static const _gateway = 'gateway.kugou.com';
  static const _cloudRouter = 'cloudlist.service.kugou.com';
  static const _pageSize = 50;
  HttpClient? _http;
  Future<String>? _deviceId;
  bool _closed = false;

  HttpClient get _client {
    if (_closed) throw const KugouException('酷狗操作已结束。');
    return _http ??= (HttpClient()
      ..connectionTimeout = const Duration(seconds: 10));
  }

  static Future<KugouSession?> restore() async {
    final record = await _store.invokeMethod<String>('read');
    if (record == null) return null;
    final data = jsonDecode(record);
    if (data is! _Json) throw const FormatException('Invalid Kugou session');
    return KugouSession.fromJson(data);
  }

  static Future<void> save(KugouSession session) =>
      _store.invokeMethod<void>('write', jsonEncode(session.toJson()));

  Future<void> signOut() async {
    await _store.invokeMethod<void>('clear');
    _deviceId = null;
  }

  void close() {
    _closed = true;
    _http?.close(force: true);
  }

  Future<String> _register(KugouSession session) async {
    const host = 'userservice.kugou.com';
    final registration = await _offline.invokeMapMethod<String, String>(
      'registration',
      session.toJson(),
    );
    if (registration == null) {
      throw const KugouException('无法准备酷狗设备注册。');
    }
    final response = await _exchange(
      host,
      '/risk/v3/r_register_dev',
      session: session,
      params: {'part': '1', 'platid': '1', 'p': registration['p']!},
      payload: registration['body'],
      contentType: ContentType.text,
    );
    final decoded = await _offline.invokeMethod<String>('decodeRegistration', {
      'key': registration['key'],
      'response': response,
    });
    final result = _decode(decoded ?? '');
    final data = result['data'];
    final dfid = data is _Json ? data['dfid'] : null;
    if (_number(result['status']) != 1 ||
        dfid is! String ||
        dfid.isEmpty ||
        dfid == '-') {
      throw const KugouException('酷狗未批准设备注册，请稍后重试。');
    }
    return dfid;
  }

  Future<bool> download(KugouSession session, KugouSong song) async {
    if (!song.canResolve) throw const KugouException('曲目缺少有效的音频 ID。');
    final hash = song.hash.toLowerCase();
    final destination = await _offline.invokeMethod<String>('destination');
    if (destination == null) return false;
    final existing = await _offline.invokeMethod<bool>('existsOnUsb', {
      'destination': destination,
      'hash': hash,
    });
    if (existing == true) return true;
    final directory = await _offline.invokeMethod<String>('directory');
    if (directory == null) throw const KugouException('无法创建下载临时文件。');

    // Obtain a full-length audio URL using the signed-in account.
    final registration = _deviceId ??= _register(session);
    final String dfid;
    try {
      dfid = await registration;
    } catch (_) {
      _deviceId = null;
      rethrow;
    }
    final result = _decode(
      utf8.decode(
        await _exchange(
          _gateway,
          '/v5/url',
          session: session,
          dfid: dfid,
          router: 'trackercdn.kugou.com',
          params: {
            'album_id': song.albumId,
            'area_code': '1',
            'hash': hash,
            'ssa_flag': 'is_fromtrack',
            'version': '11430',
            'page_id': '967177915',
            'quality': '128',
            'album_audio_id': song.audioId,
            'behavior': 'play',
            'pid': '411',
            'cmd': '26',
            'pidversion': '3001',
            'IsFreePart': '0',
            'ppage_id': '356753938,823673182,967485191',
            'cdnBackup': '1',
            'module': '',
            'clientver': '11430',
          },
          trackKey: hash,
        ),
      ),
    );
    final data = result['data'] is _Json
        ? result['data'] as _Json
        : const <String, dynamic>{};
    final audio = {...data, ...result};
    final status = _number(audio['status']);
    final size = _number(
      audio['fileSize'] ?? audio['file_size'] ?? audio['filesize'],
    );
    final duration = _number(
      audio['timeLength'] ?? audio['time_length'] ?? audio['timelength'],
    );
    final addresses = audio['url'];
    final candidates = addresses is List
        ? addresses.whereType<String>()
        : [if (addresses is String) addresses];
    final urls = candidates
        .map(Uri.tryParse)
        .whereType<Uri>()
        .where(
          (uri) =>
              {'https', 'http'}.contains(uri.scheme) &&
              uri.host.isNotEmpty &&
              uri.userInfo.isEmpty,
        );
    final url =
        urls.where((uri) => uri.scheme == 'https').firstOrNull ??
        urls.firstOrNull;
    final failure = audio['fail_process'] ?? audio['failProcess'];
    final requestedDuration = song.durationMs;
    if (status != 1 ||
        (audio['extName'] ?? audio['ext_name']) != 'mp3' ||
        size == null ||
        size <= 0 ||
        size > 64 * 1024 * 1024 ||
        duration == null ||
        duration <= 0 ||
        (requestedDuration != null &&
            requestedDuration > 10000 &&
            duration * 1000 + 3000 < requestedDuration) ||
        url == null ||
        _number(audio['is_free_part'] ?? audio['isFreePart']) == 1 ||
        (failure is List && failure.isNotEmpty) ||
        (failure is String && failure.isNotEmpty)) {
      throw const KugouException('酷狗未提供当前账号可保存的完整 MP3。');
    }
    await _saveAudio(
      Directory(directory),
      destination,
      hash,
      url.replace(scheme: 'https'),
      song,
      size,
      duration,
    );
    return true;
  }

  Future<void> _saveAudio(
    Directory staging,
    String destination,
    String hash,
    Uri url,
    KugouSong song,
    int expectedBytes,
    int expectedSeconds,
  ) async {
    const timeout = Duration(seconds: 15);
    final temporary = await staging.createTemp('.download-');
    try {
      final file = File('${temporary.path}/audio.mp3');
      final request = await _client.getUrl(url).timeout(timeout);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(
        timeout,
        onTimeout: () {
          request.abort();
          throw TimeoutException('Audio request timed out');
        },
      );
      if (response.statusCode != HttpStatus.ok ||
          (response.contentLength >= 0 &&
              response.contentLength != expectedBytes)) {
        request.abort();
        throw const KugouException('酷狗未返回完整的音频文件。');
      }
      var written = 0;
      final output = await file.open(mode: FileMode.write);
      try {
        await for (final bytes in response.timeout(timeout)) {
          written += bytes.length;
          if (written > expectedBytes) {
            throw const KugouException('音频大小与酷狗返回的信息不一致。');
          }
          await output.writeFrom(bytes);
        }
        await output.flush();
      } finally {
        await output.close();
      }
      if (written != expectedBytes) {
        throw const KugouException('音频下载不完整，请重试。');
      }
      final length = await _offline.invokeMethod<int>(
        'audioDuration',
        file.path,
      );
      if (length == null ||
          length <= 0 ||
          length + 2000 < expectedSeconds * 1000) {
        throw const KugouException('文件无法作为完整 MP3 播放。');
      }
      await _offline.invokeMethod<void>('writeToUsb', {
        'destination': destination,
        'hash': hash,
        'title': song.title,
        'artist': song.artist,
        'duration': length,
        'path': file.path,
      });
    } finally {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    }
  }

  Future<({String key, Uint8List image})> createQr() async {
    final data = await _request(
      _loginHost,
      '/v2/qrcode',
      params: const {
        'appid': '1001',
        'clientver': '11040',
        'type': '1',
        'plat': '4',
        'srcappid': '2919',
        'qrcode_txt':
            'https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=3116&',
      },
    );
    final key = data['qrcode'];
    final image = data['qrcode_img'];
    if (key is! String || key.isEmpty || image is! String || image.isEmpty) {
      throw const KugouException('酷狗未返回登录二维码，请重试。');
    }
    final base64 = image.startsWith('data:') ? image.split(',').last : image;
    return (key: key, image: base64Decode(base64));
  }

  Future<({int status, KugouSession? session})> checkQr(String key) async {
    final data = await _request(
      _loginHost,
      '/v2/get_userinfo_qrcode',
      params: {'plat': '4', 'srcappid': '2919', 'qrcode': key},
    );
    final status = _number(data['status']);
    if (status == null) {
      throw const KugouException('酷狗未返回扫码状态，请重试。');
    }
    return (
      status: status,
      session: status == 4 ? KugouSession.fromJson(data) : null,
    );
  }

  Future<KugouResult<KugouPlaylist>> playlists(
    KugouSession session,
    int page,
  ) async {
    final data = await _request(
      _gateway,
      '/v7/get_all_list',
      session: session,
      router: _cloudRouter,
      params: const {'plat': '1'},
      body: {
        'userid': session.userId,
        'token': session.token,
        'total_ver': 979,
        'type': 2,
        'page': page,
        'pagesize': _pageSize,
      },
    );
    return _page(
      data['info'],
      data['list_count'],
      page,
      KugouPlaylist.fromJson,
    );
  }

  Future<KugouResult<KugouSong>> songs(
    KugouSession session,
    KugouPlaylist playlist,
    int page,
  ) async {
    if (playlist.id.isNotEmpty && playlist.id != '0') {
      final data = await _request(
        _gateway,
        '/v4/get_list_all_file',
        session: session,
        router: _cloudRouter,
        body: {
          'listid': playlist.id,
          'userid': session.userId,
          'area_code': 1,
          'show_relate_goods': 0,
          'pagesize': _pageSize,
          'allplatform': 1,
          'show_cover': 1,
          'type': 0,
          'token': session.token,
          'page': page,
        },
      );
      return _page(
        data['info'] ?? data['songs'],
        data['count'] ?? data['total'],
        page,
        KugouSong.fromJson,
      );
    }
    if (playlist.globalId.isEmpty) {
      throw const KugouException('酷狗未返回歌单 ID。');
    }
    final data = await _request(
      _gateway,
      '/pubsongs/v2/get_other_list_file_nofilt',
      session: session,
      params: {
        'area_code': '1',
        'begin_idx': '${(page - 1) * _pageSize}',
        'plat': '1',
        'type': '1',
        'mode': '1',
        'personal_switch': '1',
        'extend_fields': 'abtags,hot_cmt,popularization',
        'pagesize': '$_pageSize',
        'global_collection_id': playlist.globalId,
      },
    );
    return _page(data['songs'], data['count'], page, KugouSong.fromJson);
  }

  KugouResult<T> _page<T>(
    Object? source,
    Object? total,
    int page,
    T Function(_Json) parse,
  ) {
    final count = _number(total);
    if (source == null && count == 0) return (items: <T>[], hasMore: false);
    if (source is! List) {
      throw const KugouException('酷狗返回的歌单数据格式有误。');
    }
    return (
      items: source.whereType<_Json>().map(parse).toList(),
      hasMore:
          source.isNotEmpty &&
          (count == null
              ? source.length >= _pageSize
              : page * _pageSize < count),
    );
  }

  // Request and response contracts follow Linsxyx/KugouMusic.NET (MIT).
  Future<_Json> _request(
    String host,
    String path, {
    Map<String, String> params = const {},
    KugouSession? session,
    String? router,
    _Json? body,
  }) async {
    final result = _decode(
      utf8.decode(
        await _exchange(
          host,
          path,
          session: session,
          router: router,
          params: params,
          payload: body == null ? null : jsonEncode(body),
        ),
      ),
    );
    final error = _number(result['error_code'] ?? result['errcode']) ?? 0;
    if (_number(result['status']) != 1 || error != 0) {
      if (session != null && error == 20017) {
        throw const KugouException('酷狗登录可能已过期，请退出后重新扫码。');
      }
      throw KugouException(
        '酷狗请求失败（${error == 0 ? result['status'] ?? '未知' : error}）。',
      );
    }
    final data = result['data'];
    if (data is! _Json) throw const KugouException('酷狗未返回所需数据。');
    return data;
  }

  Future<Uint8List> _exchange(
    String host,
    String path, {
    Map<String, String> params = const {},
    KugouSession? session,
    String? router,
    String? payload,
    ContentType? contentType,
    String dfid = '-',
    String? trackKey,
  }) async {
    final time = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final mid = BigInt.parse(_md5(dfid), radix: 16).toString();
    final query = {
      'appid': '3116',
      'clientver': '11440',
      'dfid': dfid,
      'mid': mid,
      'uuid': _md5('$dfid$mid'),
      'userid': session?.userId ?? '0',
      'clienttime': time,
      if (session != null) 'token': session.token,
      ...params,
    };
    if (trackKey != null) {
      query['key'] = _md5(
        '${trackKey}185672dd44712f60bb1736df5a377e823116$mid${session!.userId}',
      );
    }
    final salt = host == _loginHost
        ? 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt'
        : 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
    final fields = query.keys.toList()..sort();
    final signed = fields.map((key) => '$key=${query[key]}').join();
    query['signature'] = _md5('$salt$signed${payload ?? ''}$salt');

    const timeout = Duration(seconds: 12);
    final request = await _client
        .openUrl(payload == null ? 'GET' : 'POST', Uri.https(host, path, query))
        .timeout(timeout);
    request.followRedirects = false;
    request.headers
      ..set(
        HttpHeaders.userAgentHeader,
        'Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi',
      )
      ..set('dfid', dfid)
      ..set('mid', mid)
      ..set('clienttime', time)
      ..set('kg-rc', '1')
      ..set('kg-thash', '5d816a0')
      ..set('kg-rec', '1')
      ..set('kg-rf', 'B9EDA08A64250DEFFBCADDEE00F8F25F');
    if (router != null) request.headers.set('x-router', router);
    if (payload != null) {
      request.headers.contentType = contentType ?? ContentType.json;
      request.add(utf8.encode(payload));
    }
    final response = await request.close().timeout(
      timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('Kugou request timed out');
      },
    );
    if (response.statusCode != HttpStatus.ok) {
      request.abort();
      throw KugouException('酷狗连接失败（HTTP ${response.statusCode}）。');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final part in response.timeout(timeout)) {
      if (bytes.length + part.length > 4 * 1024 * 1024) {
        throw const KugouException('酷狗返回的数据过大。');
      }
      bytes.add(part);
    }
    return bytes.takeBytes();
  }

  static _Json _decode(String content) {
    final result = jsonDecode(content);
    if (result is! _Json) {
      throw const KugouException('酷狗返回了无法识别的数据。');
    }
    return result;
  }

  static String _md5(String value) =>
      md5.convert(utf8.encode(value)).toString();
}

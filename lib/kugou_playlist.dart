import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart' as pc;
import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;

part 'kugou_download_metadata.dart';
part 'lx_catalog.dart';
part 'lx_sources.dart';

typedef KugouPageResult<T> = ({List<T> items, bool hasMore});

class KugouSong {
  const KugouSong(
    this.title,
    this.artist, {
    this.hash = '',
    this.albumId = '0',
    this.audioId = '0',
    this.songId = '0',
    this.albumName = '',
    this.picture = '',
    this.durationMs,
    this.qualities = const {},
  });

  final String title,
      artist,
      hash,
      albumId,
      audioId,
      songId,
      albumName,
      picture;
  final Map<String, Map<String, Object?>> qualities;
  final int? durationMs;

  bool get canDownload => _hashPattern.hasMatch(hash);
  static final _hashPattern = RegExp(r'^[a-f0-9]{32}$', caseSensitive: false);

  Map<String, Object?> toLxMusicInfo() {
    final seconds = (durationMs ?? 0) ~/ 1000;
    final interval =
        '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
    return {
      'source': 'kg',
      'name': title,
      'singer': artist,
      'hash': hash,
      'songmid': songId == '0' ? audioId : songId,
      'albumId': albumId,
      'albumAudioId': audioId,
      'albumName': albumName,
      'img': picture,
      'interval': interval,
      'types': [
        for (final entry in qualities.entries)
          {'type': entry.key, ...entry.value},
      ],
      '_types': qualities,
      'typeUrl': <String, String>{},
    };
  }
}

enum KugouDownloadQuality {
  standard('128', '128k', '128 kbps', 'mp3', 64),
  high('320', '320k', '320 kbps', 'mp3', 64),
  lossless('flac', 'flac', 'FLAC 无损', 'flac', 256);

  const KugouDownloadQuality(
    this.id,
    this.lxType,
    this.label,
    this.extension,
    this.maxMiB,
  );

  final String id, lxType, label, extension;
  final int maxMiB;
}

typedef LxDownloadSource = ({
  String name,
  String? url,
  List<KugouDownloadQuality> qualities,
  Map<String, List<KugouDownloadQuality>> platforms,
});

enum KugouDownloadResult { saved, savedViaCloud, savedViaBackup, alreadySaved }

typedef KugouQr = ({String key, Uint8List image});
typedef KugouQrResult = ({KugouQrStatus status, KugouSession? session});

enum KugouQrStatus { expired, waiting, confirm, signedIn }

class KugouException implements Exception {
  const KugouException(this.message);

  final String message;
}

class KugouSession {
  const KugouSession(this.userId, this.token, this.nickname);

  factory KugouSession.fromJson(Map<String, dynamic> data) {
    final userId = data['userid']?.toString() ?? '';
    final token = _field(data['token']);
    if ((_number(userId) ?? 0) <= 0 || token == null) {
      throw const FormatException('Invalid Kugou session');
    }
    return KugouSession(userId, token, _field(data['nickname']) ?? '');
  }

  final String userId, token, nickname;

  Map<String, String> toJson() => {
    'userid': userId,
    'token': token,
    'nickname': nickname,
  };
}

class KugouPlaylist {
  const KugouPlaylist(this.id, this.globalId, this.name, this.count);

  static const cloud = KugouPlaylist('private-cloud', '', '我的云盘', null);
  bool get isCloud => identical(this, cloud);

  factory KugouPlaylist.fromJson(Map<String, dynamic> data) => KugouPlaylist(
    data['listid']?.toString() ?? '',
    _field(data['global_collection_id']) ??
        _field(data['list_create_gid']) ??
        '',
    _field(data['name']) ?? '未命名歌单',
    _number(data['count']),
  );

  final String id, globalId, name;
  final int? count;
}

String? _field(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? _number(Object? value) => int.tryParse(value?.toString() ?? '');

class KugouPlaylistApi {
  static const _offline = MethodChannel('diplayer/kugou-download');
  static const _lx = MethodChannel('diplayer/lx-source');
  static const _backup = MethodChannel('diplayer/lx-source-backup');
  bool _backupOnly = false;
  bool _preferBackup = false;
  bool get prefersBackup => _preferBackup;

  Future<String> checkScript({required bool backup}) async {
    final channel = backup ? _backup : _lx;
    try {
      return await channel.invokeMethod<String>('checkScript') ?? '未加载';
    } on PlatformException {
      return '检测失败';
    } on MissingPluginException {
      return '当前平台不支持';
    }
  }

  Future<void> preferBackup(bool enabled) async {
    await _backup.invokeMethod<void>('preferBackup', {'enabled': enabled});
    _preferBackup = enabled;
  }

  static const _loginHost = 'login-user.kugou.com';
  static const _gateway = 'gateway.kugou.com';
  static const _cloudRouter = 'cloudlist.service.kugou.com';
  static const _pageSize = 50;
  static const _timeout = Duration(seconds: 15);
  HttpClient? _http;

  HttpClient get _client {
    if (_closed) throw const KugouException('酷狗操作已结束。');
    return _http ??= (HttpClient()
      ..connectionTimeout = const Duration(seconds: 10));
  }

  bool _closed = false;

  void close() {
    _closed = true;
    _http?.close(force: true);
  }

  Future<LxDownloadSource?> downloadSource({String? url}) async {
    final entries = await readLxEntries();
    if (entries != null) {
      if (url != null) {
        if (entries.any((e) => e.url == url)) {
          throw const KugouException('该音源已添加。');
        }
        final source = await _loadSlot(_lx, url, activate: true);
        if (source == null || source.qualities.isEmpty) {
          throw const KugouException('音源未提供可用音质。');
        }
        await saveLxEntries([LxEntry(source.name, url), ...entries]);
        return source;
      }
      Exception? failure;
      for (final entry in entries.where((e) => e.enabled)) {
        try {
          final source = await _loadSlot(_lx, entry.url, activate: true);
          if (source != null && source.qualities.isNotEmpty) return source;
        } on PlatformException catch (error) {
          if (error.code != 'lx_source') rethrow;
          failure = error;
        }
      }
      if (failure != null) throw failure;
      return null;
    }
    try {
      final primary = await _loadSlot(_lx, url);
      _backupOnly = false;
      return primary;
    } on PlatformException catch (error) {
      if (url != null || error.code != 'lx_source') rethrow;
      final secondary = await _availableBackup();
      if (secondary == null) rethrow;
      _backupOnly = true;
      return (
        name: '备用 · ${secondary.name}',
        url: null,
        qualities: secondary.qualities,
        platforms: secondary.platforms,
      );
    }
  }

  Future<LxDownloadSource?> backupSource({String? url}) =>
      _loadSlot(_backup, url);

  Future<void> clearBackup() => _backup.invokeMethod<void>('clearBackup');

  Future<LxDownloadSource?> _availableBackup() async {
    try {
      return await backupSource();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  String preferredLxPlatform = 'kg';

  Future<void> selectLxPlatform(String code) async {
    if (!lxLabels.containsKey(code)) return;
    await _lx.invokeMethod<void>('setLxPlatform', {'platform': code});
    preferredLxPlatform = code;
  }

  Future<LxDownloadSource?> _loadSlot(
    MethodChannel channel,
    String? url, {
    bool activate = false,
  }) async {
    final source = await channel.invokeMapMethod<String, dynamic>(
      activate
          ? 'activate'
          : url == null
          ? 'source'
          : 'setSourceUrl',
      url == null ? null : {'url': url},
    );
    if (source == null) return null;
    _preferBackup = !activate && source['preferBackup'] == true;
    preferredLxPlatform = _field(source['lxPlatform']) ?? 'kg';
    final raw = source['platforms'];
    final entries = raw is Map ? raw : {'kg': source['qualities']};
    final platforms = <String, List<KugouDownloadQuality>>{};
    for (final code in lxLabels.keys) {
      final offered = entries[code];
      if (offered is! List) continue;
      final supported = KugouDownloadQuality.values
          .where((q) => offered.contains(q.lxType))
          .toList();
      if (supported.isNotEmpty) platforms[code] = supported;
    }
    return (
      name: _field(source['name']) ?? '洛雪自定义音源',
      url: _field(source['url']),
      platforms: platforms,
      qualities: KugouDownloadQuality.values
          .where((q) => platforms.values.any((list) => list.contains(q)))
          .toList(),
    );
  }

  Future<String?> downloadDestination() =>
      _offline.invokeMethod<String>('destination');

  Future<String?> selectedDownloadDestination() =>
      _offline.invokeMethod<String>('selectedDestination');

  Future<String?> chooseDownloadDestination() =>
      _offline.invokeMethod<String>('chooseDestination');

  Future<KugouDownloadQuality?> downloadQualityPreference() async {
    final id = await _offline.invokeMethod<String>('qualityPreference');
    return KugouDownloadQuality.values
        .where((item) => item.id == id)
        .firstOrNull;
  }

  Future<void> setDownloadQualityPreference(KugouDownloadQuality? quality) =>
      _offline.invokeMethod<void>('setQualityPreference', quality?.id);

  Future<void> refreshDownloads(String destination) =>
      _offline.invokeMethod<void>('refresh', destination);

  // Resolve the selected edition on demand. Never send the login to the CDN.
  Future<Uri> _cloudUrl(
    KugouSession session,
    KugouSong song,
    String hash,
  ) async {
    const pid = '20026';
    const salt = 'ebd1ac3134c880bda6a2194537843caa0162e2e7';
    final bytes = await _exchange(
      _gateway,
      '/bsstrackercdngz/v2/query_musicclound_url',
      session: session,
      params: {
        'hash': hash,
        'ssa_flag': 'is_fromtrack',
        'version': '20102',
        'ssl': '1',
        'album_audio_id': song.audioId,
        'audio_id': song.songId,
        'pid': pid,
        'kv_id': '2',
        'key': _md5('musicclound$hash$pid$salt'),
        'bucket': 'musicclound',
        'name': '',
        'with_res_tag': '0',
      },
    );
    final root = _decode(utf8.decode(bytes));
    final data = root['data'];
    final result = data is Map<String, dynamic> ? data : root;
    final urls = result['url'] ?? result['urls'];
    if ((_number(root['error_code'] ?? root['errcode']) ?? 0) == 0 &&
        (_number(root['status']) ?? 1) == 1) {
      for (final value in urls is List ? urls : [urls]) {
        if (value is! String) continue;
        final uri = Uri.tryParse(value);
        if (uri != null &&
            uri.scheme == 'https' &&
            uri.userInfo.isEmpty &&
            (uri.host.endsWith('.kugou.com') ||
                uri.host.endsWith('.kugou.net') ||
                uri.host.endsWith('.kgimg.com'))) {
          return uri;
        }
      }
    }
    throw const KugouException('私人云盘没有返回该音质的可用地址。');
  }

  Future<KugouDownloadResult> download(
    KugouSong song,
    String destination, {
    required String playlistName,
    KugouSession? cloudSession,
    bool cloudOnly = false,
    String lxPlatform = 'kg',
    KugouDownloadQuality quality = KugouDownloadQuality.standard,
  }) async {
    if (!song.canDownload) throw const KugouException('曲目缺少有效的音频 ID。');
    final hash = song.hash.toLowerCase();
    final existing = await _offline.invokeMethod<bool>('existsOnUsb', {
      'destination': destination,
      'playlistName': playlistName,
      'hash': hash,
      'quality': quality.id,
    });
    if (existing == true) return KugouDownloadResult.alreadySaved;
    final directory = await _offline.invokeMethod<String>('directory');
    if (directory == null) throw const KugouException('无法创建下载临时文件。');

    var writing = false;
    if (cloudSession != null) {
      final edition =
          song.qualities[quality.lxType]?['hash'] ??
          (quality == KugouDownloadQuality.standard ? hash : null);
      try {
        if (edition is! String || !KugouSong._hashPattern.hasMatch(edition)) {
          throw const KugouException('歌单缺少该音质的文件哈希。');
        }
        final digest = edition.toLowerCase();
        final url = await _cloudUrl(cloudSession, song, digest);
        await _saveAudio(
          Directory(directory),
          destination,
          playlistName,
          hash,
          url,
          song,
          quality,
          () => writing = true,
          expectedHash: digest,
        );
        return KugouDownloadResult.savedViaCloud;
      } on Exception catch (error) {
        if (writing ||
            error is FileSystemException ||
            error is PlatformException && error.code != 'invalid_audio') {
          rethrow;
        }
        if (cloudOnly) {
          if (error is KugouException) rethrow;
          throw const KugouException('私人云盘下载失败，请检查登录状态和网络。');
        }
      }
    } else if (cloudOnly) {
      throw const KugouException('请先登录酷狗。');
    }
    final musicInfo = lxPlatform == 'kg'
        ? song.toLxMusicInfo()
        : await _lookupTrack(song, lxPlatform, quality);
    final preferred = !_backupOnly && _preferBackup
        ? await _availableBackup()
        : null;
    var viaBackup =
        _backupOnly ||
        preferred?.platforms[lxPlatform]?.contains(quality) == true;
    Future<void> attempt(MethodChannel channel) async {
      final address = await channel.invokeMethod<String>('resolve', {
        'quality': quality.lxType,
        'musicInfo': musicInfo,
      });
      final url = address == null ? null : Uri.tryParse(address);
      if (url == null ||
          !{'http', 'https'}.contains(url.scheme) ||
          url.host.isEmpty ||
          url.userInfo.isNotEmpty) {
        throw const KugouException('洛雪音源未返回有效的下载地址。');
      }
      await _saveAudio(
        Directory(directory),
        destination,
        playlistName,
        hash,
        url,
        song,
        quality,
        () => writing = true,
      );
    }

    bool retryable(Exception error) =>
        error is KugouException ||
        error is TimeoutException ||
        error is SocketException ||
        error is HttpException ||
        error is HandshakeException ||
        error is PlatformException &&
            (error.code == 'lx_source' || error.code == 'invalid_audio');
    final entries = await readLxEntries();
    if (entries != null) {
      final failures = <String>[];
      final enabled = entries.where((e) => e.enabled);
      for (final (index, entry) in enabled.indexed) {
        try {
          final source = await _loadSlot(_lx, entry.url, activate: true);
          if (source?.platforms[lxPlatform]?.contains(quality) != true)
            continue;
          await attempt(_lx);
          return index == 0
              ? KugouDownloadResult.saved
              : KugouDownloadResult.savedViaBackup;
        } on Exception catch (error) {
          if (writing || !retryable(error)) rethrow;
          failures.add(entry.name);
        }
      }
      throw KugouException(
        failures.isEmpty ? '没有已启用的音源支持该平台和音质。' : '下载失败：${failures.join("、")}',
      );
    }
    try {
      await attempt(viaBackup ? _backup : _lx);
    } on Exception catch (error) {
      if (writing || _backupOnly || !retryable(error)) rethrow;
      if (!viaBackup) {
        final backup = preferred ?? await _availableBackup();
        if (backup == null ||
            backup.platforms[lxPlatform]?.contains(quality) != true)
          rethrow;
      }
      viaBackup = !viaBackup;
      try {
        await attempt(viaBackup ? _backup : _lx);
      } on Exception catch (second) {
        if (writing || second is FileSystemException) rethrow;
        String reason(Exception failure) => switch (failure) {
          TimeoutException() => '请求超时',
          IOException() => '网络异常',
          PlatformException(code: 'invalid_audio') => '音频校验失败',
          PlatformException(:final message?) => message,
          KugouException(:final message) => message,
          _ => '解析失败',
        };
        final firstName = viaBackup ? '主源' : '备用源';
        final nextName = viaBackup ? '备用源' : '主源';
        throw KugouException(
          '$firstName：${reason(error)} · $nextName：${reason(second)}',
        );
      }
    }
    return viaBackup
        ? KugouDownloadResult.savedViaBackup
        : KugouDownloadResult.saved;
  }

  Future<void> _saveAudio(
    Directory staging,
    String destination,
    String playlistName,
    String hash,
    Uri url,
    KugouSong song,
    KugouDownloadQuality quality,
    void Function() beforeWrite, {
    String? expectedHash,
  }) async {
    const timeout = Duration(seconds: 15);
    final temporary = await staging.createTemp('.download-');
    try {
      final file = File('${temporary.path}/audio.${quality.extension}');
      final request = await _client.getUrl(url).timeout(timeout);
      request.maxRedirects = 5;
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close().timeout(
        timeout,
        onTimeout: () {
          request.abort();
          throw TimeoutException('Audio request timed out');
        },
      );
      final byteLimit = quality.maxMiB * 1024 * 1024;
      final expectedBytes = response.contentLength;
      if (response.statusCode != HttpStatus.ok ||
          expectedBytes == 0 ||
          expectedBytes > byteLimit) {
        request.abort();
        throw const KugouException('音源未返回可下载的完整音频。');
      }
      var written = 0;
      final output = await file.open(mode: FileMode.write);
      try {
        await for (final bytes in response.timeout(timeout)) {
          written += bytes.length;
          if (written > byteLimit ||
              expectedBytes >= 0 && written > expectedBytes) {
            throw const KugouException('音频大小超过限制或与下载响应不符。');
          }
          await output.writeFrom(bytes);
        }
        await output.flush();
      } finally {
        await output.close();
      }
      if (written == 0 || expectedBytes >= 0 && written != expectedBytes) {
        throw const KugouException('音频下载不完整，请重试。');
      }
      if (expectedHash != null &&
          (await md5.bind(file.openRead()).single).toString() != expectedHash) {
        throw const KugouException('云盘文件与所选音质的哈希不符。');
      }
      final length = await _offline.invokeMethod<int>('audioDuration', {
        'path': file.path,
        'quality': quality.id,
      });
      final duration = song.durationMs ?? 0;
      if (length == null ||
          length <= 0 ||
          duration > 10000 && (length - duration).abs() > 3000) {
        throw KugouException('文件无法作为完整的 ${quality.label} 音频播放。');
      }
      final (cover, lyrics) = await (
        _optionalDownloadMetadata(() => _downloadCover(_client, song)),
        _optionalDownloadMetadata(() => _downloadLyrics(_client, song)),
      ).wait;
      beforeWrite();
      await _offline.invokeMethod<void>('writeToUsb', {
        'destination': destination,
        'playlistName': playlistName,
        'hash': hash,
        'quality': quality.id,
        'title': song.title,
        'artist': song.artist,
        'path': file.path,
        if (cover != null) 'cover': cover,
        if (lyrics != null) 'lyrics': lyrics,
      });
    } finally {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    }
  }

  Future<KugouQr> createQr() async {
    final data = await _request(
      '/v2/qrcode',
      host: _loginHost,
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
    final key = _field(data['qrcode']);
    final image = _field(data['qrcode_img']);
    if (key == null || image == null) {
      throw const KugouException('酷狗未返回登录二维码，请重试。');
    }
    return (
      key: key,
      image: base64Decode(
        image.startsWith('data:') ? image.split(',').last : image,
      ),
    );
  }

  Future<KugouQrResult> checkQr(String key) async {
    final data = await _request(
      '/v2/get_userinfo_qrcode',
      host: _loginHost,
      params: {'appid': '3116', 'plat': '4', 'srcappid': '2919', 'qrcode': key},
    );
    final status = switch (_number(data['status'])) {
      0 => KugouQrStatus.expired,
      1 => KugouQrStatus.waiting,
      2 => KugouQrStatus.confirm,
      4 => KugouQrStatus.signedIn,
      _ => throw const KugouException('扫码登录已结束，请重新获取二维码。'),
    };
    return (
      status: status,
      session: status == KugouQrStatus.signedIn
          ? KugouSession.fromJson(data)
          : null,
    );
  }

  Future<KugouPageResult<KugouPlaylist>> playlists(
    KugouSession session,
    int page,
  ) async {
    final data = await _request(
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

  Future<KugouPageResult<KugouSong>> songs(
    KugouSession session,
    KugouPlaylist playlist,
    int page,
  ) async {
    if (playlist.isCloud) return _cloudSongs(session, page);
    if ((_number(playlist.id) ?? 0) > 0) {
      final data = await _request(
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
        _song,
      );
    }
    if (playlist.globalId.isEmpty) {
      throw const KugouException('酷狗未返回该歌单的 ID。');
    }
    final data = await _request(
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
    return _page(data['songs'], data['count'], page, _song);
  }

  // Kugou concept edition uses a binary envelope for the private cloud list.
  Future<KugouPageResult<KugouSong>> _cloudSongs(
    KugouSession session,
    int page,
  ) async {
    final random = Random.secure();
    const alphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final seed = List.generate(
      6,
      (_) => alphabet[random.nextInt(alphabet.length)],
    ).join();
    final digest = _md5(seed);
    Uint8List crypt(bool encrypt, Uint8List bytes) {
      final cipher = pc.PaddedBlockCipher('AES/CBC/PKCS7')
        ..init(
          encrypt,
          pc.PaddedBlockCipherParameters<
            pc.ParametersWithIV<pc.KeyParameter>,
            Null
          >(
            pc.ParametersWithIV(
              pc.KeyParameter(utf8.encode(digest.substring(0, 16))),
              utf8.encode(digest.substring(16)),
            ),
            null,
          ),
        );
      return cipher.process(bytes);
    }

    final modulus = BigInt.parse(
      'c40a2d0da76511f3bb1cc2bbd3afbd8bea83b4d6b05b6c13eb8920c53f1af767'
      '9b32ba0d0edb843240ef1b836efed3ee240734c14c1399fd6594d16af22f5252'
      '5d14d72e0155c6dcc8638d4f7bb94f3a0b1f4c29f991972f2a160a25eb0a9e72'
      '4336be7f69bbd319ffab1c6dd8470b021dc434f3faba89f4a2a01b33bdbdd08b',
      radix: 16,
    );
    final rsa = pc.PKCS1Encoding(pc.RSAEngine())
      ..init(
        true,
        pc.PublicKeyParameter<pc.RSAPublicKey>(
          pc.RSAPublicKey(modulus, BigInt.from(65537)),
        ),
      );
    final credentials = utf8.encode(
      jsonEncode({'aes': seed, 'uid': session.userId, 'token': session.token}),
    );
    if (credentials.length > rsa.inputBlockSize) {
      throw const KugouException('云盘登录信息过长，请重新扫码。');
    }
    final envelope = rsa.process(credentials);
    final time = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final uri = Uri.https('mcloudservice.kugou.com', '/v1/get_list', {
      'appid': '3116',
      'clientver': '11440',
      'clienttime': time,
      'mid': BigInt.parse(_md5('-'), radix: 16).toString(),
      'key': _md5('3116LnT6xpN3khm36zse0QzvmgTZ3waWdRSA11440$time'),
      'p': envelope
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join()
          .toUpperCase(),
    });
    final body = crypt(
      true,
      utf8.encode(
        jsonEncode({'page': page, 'pagesize': _pageSize, 'getkmr': 1}),
      ),
    );
    final request = await _client.postUrl(uri).timeout(_timeout);
    request.followRedirects = false;
    request.headers.contentType = ContentType.binary;
    request.contentLength = body.length;
    request.add(body);
    final bytes = await _readResponse(request);
    final Map<String, dynamic> root;
    try {
      root = _decode(utf8.decode(crypt(false, bytes)));
    } catch (_) {
      throw const KugouException('无法读取云盘数据，请重试或重新扫码。');
    }
    return parseCloudPage(_checkedData(root, session), page);
  }

  static KugouPageResult<KugouSong> parseCloudPage(
    Map<String, dynamic> data,
    int page,
  ) {
    final rows = data['list'];
    final empty = rows == null || rows is String && rows.trim().isEmpty;
    return _page(
      empty && (_number(data['list_count']) ?? 0) == 0 ? [] : rows,
      data['list_count'],
      page,
      (row) {
        final hash = _field(row['hash']) ?? _field(row['hash_std']);
        final ext = _field(row['ext'])?.toLowerCase();
        return _song({
          ...row,
          'hash': hash,
          'filesize': row['size'],
          if (ext == 'flac' || ext == '.flac') 'hash_flac': hash,
          if (ext == 'mp3' && (_number(row['bitrate']) ?? 0) >= 320)
            'hash_320': hash,
        });
      },
    );
  }

  static KugouPageResult<T> _page<T>(
    Object? source,
    Object? total,
    int page,
    T Function(Map<String, dynamic>) parse,
  ) {
    final count = _number(total);
    if (source == null && count == 0) {
      return (items: <T>[], hasMore: false);
    }
    if (source is! List) {
      throw const KugouException('酷狗返回的歌单数据格式有误。');
    }
    final items = <T>[];
    for (final row in source) {
      if (row is! Map<String, dynamic>) {
        throw const KugouException('酷狗返回的歌单数据格式有误。');
      }
      items.add(parse(row));
    }
    return (
      items: items,
      hasMore:
          items.isNotEmpty &&
          (count == null
              ? items.length >= _pageSize
              : page * _pageSize < count),
    );
  }

  // QR and cloud-list contracts follow KugouMusic.NET's RawLoginApi,
  // RawUserApi, and RawPlaylistApi.
  Future<Map<String, dynamic>> _request(
    String path, {
    String host = _gateway,
    Map<String, String> params = const {},
    KugouSession? session,
    String? router,
    Map<String, Object>? body,
  }) async {
    final result = _decode(
      utf8.decode(
        await _exchange(
          host,
          path,
          params: params,
          session: session,
          router: router,
          payload: body == null ? null : jsonEncode(body),
        ),
      ),
    );
    return _checkedData(result, session);
  }

  static Map<String, dynamic> _checkedData(
    Map<String, dynamic> result,
    KugouSession? session,
  ) {
    final error = _number(result['error_code'] ?? result['errcode']) ?? 0;
    final status = _number(result['status']);
    if (error != 0 || (status != null && status != 1)) {
      if (session != null && error == 20017) {
        throw const KugouException('酷狗登录已过期，请退出后重新扫码。');
      }
      throw KugouException('酷狗请求失败（${error == 0 ? status : error}）。');
    }
    final data = result['data'];
    if (data is! Map<String, dynamic>) {
      throw const KugouException('酷狗未返回所需数据。');
    }
    return data;
  }

  Future<Uint8List> _exchange(
    String host,
    String path, {
    Map<String, String> params = const {},
    KugouSession? session,
    String? router,
    String? payload,
  }) async {
    const dfid = '-';
    final mid = BigInt.parse(_md5(dfid), radix: 16).toString();
    final time = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final query = {
      'appid': '3116',
      'clientver': '11440',
      'clienttime': time,
      'dfid': dfid,
      'mid': mid,
      'uuid': _md5('$dfid$mid'),
      'userid': session?.userId ?? '0',
      if (session != null) 'token': session.token,
      ...params,
    };
    final salt = host == _loginHost
        ? 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt'
        : 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA';
    final keys = query.keys.toList()..sort();
    final fields = keys.map((key) => '$key=${query[key]}').join();
    query['signature'] = _md5('$salt$fields${payload ?? ''}$salt');

    final request = await _client
        .openUrl(payload == null ? 'GET' : 'POST', Uri.https(host, path, query))
        .timeout(_timeout);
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
      final encoded = utf8.encode(payload);
      request.headers.contentType = ContentType.json;
      request.contentLength = encoded.length;
      request.add(encoded);
    }
    return _readResponse(request);
  }

  Future<Map<String, Object?>> _lookupTrack(
    KugouSong song,
    String code,
    KugouDownloadQuality quality,
  ) async {
    final uri = _catalogUri(code, '${song.title} ${song.artist}');
    Object? data;
    try {
      final request = await _client.getUrl(uri).timeout(_timeout);
      request.headers.set('Referer', 'https://${uri.host}/');
      data = jsonDecode(utf8.decode(await _readResponse(request)));
    } on Exception {
      throw KugouException('${lxLabels[code]}曲库查询失败，请稍后重试。');
    }
    return matchLxTrack(song, code, data, quality);
  }

  Future<Uint8List> _readResponse(HttpClientRequest request) async {
    final response = await request.close().timeout(
      _timeout,
      onTimeout: () {
        request.abort();
        throw TimeoutException('Kugou request timed out.');
      },
    );
    if (response.statusCode != HttpStatus.ok) {
      unawaited(response.drain<void>().catchError((Object _) {}));
      throw KugouException('酷狗连接失败（HTTP ${response.statusCode}）。');
    }

    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(_timeout)) {
      if (bytes.length + chunk.length > 4 * 1024 * 1024) {
        throw const KugouException('酷狗返回的数据过大。');
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  static Map<String, dynamic> _decode(String content) {
    final result = jsonDecode(content);
    if (result is! Map<String, dynamic>) {
      throw const KugouException('酷狗返回的数据格式有误。');
    }
    return result;
  }

  static String _md5(String value) =>
      md5.convert(utf8.encode(value)).toString();

  static KugouSong _song(Map<String, dynamic> row) {
    final singers = row['singerinfo'];
    final names = singers is List
        ? singers
              .whereType<Map<String, dynamic>>()
              .map((singer) => _field(singer['name']))
              .whereType<String>()
              .join(' / ')
        : '';
    final displayName = _field(row['name']) ?? _field(row['filename']) ?? '';
    final split = displayName.indexOf(' - ');
    final audio = row['audio_info'];
    final metadata = audio is Map<String, dynamic>
        ? audio
        : const <String, dynamic>{};
    final album = row['album_info'];
    final albumData = album is Map<String, dynamic>
        ? album
        : const <String, dynamic>{};
    final hash = _field(row['hash']) ?? _field(metadata['hash']) ?? '';
    final qualityHashes = {
      '128k': (hash, _number(metadata['filesize'] ?? row['filesize'])),
      '320k': (
        _field(metadata['hash_320'] ?? row['hash_320'] ?? row['320hash']),
        _number(
          metadata['filesize_320'] ?? row['filesize_320'] ?? row['320filesize'],
        ),
      ),
      'flac': (
        _field(metadata['hash_flac'] ?? row['hash_flac'] ?? row['sqhash']),
        _number(
          metadata['filesize_flac'] ??
              row['filesize_flac'] ??
              row['sqfilesize'],
        ),
      ),
      'flac24bit': (
        _field(metadata['hash_high'] ?? row['hash_high']),
        _number(metadata['filesize_high'] ?? row['filesize_high']),
      ),
    };
    final qualities = <String, Map<String, Object?>>{
      for (final MapEntry(key: type, value: (fileHash, bytes))
          in qualityHashes.entries)
        if (fileHash != null &&
            KugouSong._hashPattern.hasMatch(fileHash) &&
            bytes != 0)
          type: {
            'hash': fileHash,
            'size': bytes == null
                ? null
                : '${(bytes / 1048576).toStringAsFixed(2)} MB',
          },
    };
    final title =
        _field(row['songname']) ??
        (split < 0
            ? _field(displayName)
            : _field(displayName.substring(split + 3))) ??
        '未知歌曲';
    return KugouSong(
      title.replaceFirst(
        RegExp(r'\.(mp3|flac|wav|m4a|aac|ogg)$', caseSensitive: false),
        '',
      ),
      _field(names) ??
          _field(row['singername']) ??
          _field(row['author_name']) ??
          (split < 0 ? '' : displayName.substring(0, split)),
      hash: hash,
      albumId:
          (_number(
                    row['album_id'] ??
                        row['albumid'] ??
                        albumData['album_id'] ??
                        metadata['album_id'],
                  ) ??
                  0)
              .toString(),
      audioId:
          (_number(
                    row['album_audio_id'] ??
                        row['mixsongid'] ??
                        metadata['album_audio_id'] ??
                        metadata['audio_group_id'],
                  ) ??
                  0)
              .toString(),
      songId: (_number(row['audio_id'] ?? metadata['audio_id']) ?? 0)
          .toString(),
      albumName: _field(row['album_name'] ?? albumData['album_name']) ?? '',
      picture: _field(row['cover'] ?? row['img']) ?? '',
      durationMs: _number(row['timelen'] ?? metadata['timelength']),
      qualities: qualities,
    );
  }
}

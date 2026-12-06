part of 'kugou_playlist.dart';

const _lyricLimit = 256 * 1024;
const _coverLimit = 4 * 1024 * 1024;
const _metadataTimeout = Duration(seconds: 8);
const _krcMask = [
  0x40,
  0x47,
  0x61,
  0x77,
  0x5e,
  0x32,
  0x74,
  0x47,
  0x51,
  0x36,
  0x31,
  0x2d,
  0xce,
  0xd2,
  0x6e,
  0x69,
];

Future<T?> _optionalDownloadMetadata<T>(Future<T?> Function() fetch) async {
  try {
    return await fetch();
  } on Exception {
    return null;
  }
}

Future<Uint8List?> _downloadCover(HttpClient client, KugouSong song) async {
  final supplied = await _optionalDownloadMetadata(
    () => _fetchCover(client, song.picture),
  );
  if (supplied != null) return supplied;

  final data = await _metadataJson(
    client,
    Uri.https('m.kugou.com', '/app/i/getSongInfo.php', {
      'cmd': 'playInfo',
      'hash': song.hash.toUpperCase(),
    }),
  );
  final image = data['album_img'];
  return image is String ? _fetchCover(client, image) : null;
}

Future<Uint8List?> _fetchCover(HttpClient client, String address) async {
  final parsed = Uri.tryParse(address.trim().replaceAll('{size}', '400'));
  if (parsed == null || parsed.host.isEmpty || parsed.userInfo.isNotEmpty) {
    return null;
  }
  // Kugou sometimes returns a legacy HTTP or scheme-relative CDN URL.
  final url = parsed.scheme == 'http' || !parsed.hasScheme
      ? parsed.replace(scheme: 'https')
      : parsed;
  if (url.scheme != 'https') return null;
  return _metadataBytes(client, url, limit: _coverLimit);
}

Future<String?> _downloadLyrics(HttpClient client, KugouSong song) async {
  const host = 'lyrics.kugou.com';
  final search = await _metadataJson(
    client,
    Uri.https(host, '/search', {
      'ver': '1',
      'man': 'yes',
      'client': 'pc',
      'keyword': song.title,
      'hash': song.hash.toLowerCase(),
      'timelength': '${song.durationMs ?? 0}',
      'lrctxt': '1',
    }),
  );
  final candidates = search['candidates'];
  final match = candidates is List ? candidates.firstOrNull : null;
  if (match is! Map || match['id'] == null || match['accesskey'] is! String) {
    return null;
  }
  final format =
      '${match['krctype']}' == '1' && '${match['contenttype']}' != '1'
      ? 'krc'
      : 'lrc';
  final download = await _metadataJson(
    client,
    Uri.https(host, '/download', {
      'ver': '1',
      'client': 'pc',
      'id': '${match['id']}',
      'accesskey': match['accesskey'] as String,
      'fmt': format,
      'charset': 'utf8',
    }),
  );
  final content = download['content'];
  if (content is! String || content.isEmpty) return null;
  final bytes = base64Decode(content);
  final lyric = switch (download['fmt']) {
    'lrc' => bytes.length <= _lyricLimit ? utf8.decode(bytes) : '',
    'krc' => _krcToLrc(bytes),
    _ => '',
  };
  return RegExp(r'^\[\d+:\d{2}(?:\.\d+)?\]', multiLine: true).hasMatch(lyric)
      ? lyric
      : null;
}

String _krcToLrc(Uint8List bytes) {
  if (bytes.length <= 4 || ascii.decode(bytes.sublist(0, 4)) != 'krc1') {
    return '';
  }
  final compressed = Uint8List.sublistView(bytes, 4);
  for (var i = 0; i < compressed.length; i++) {
    compressed[i] ^= _krcMask[i % _krcMask.length];
  }
  final output = _BoundedLyricSink();
  final decoder = zlib.decoder.startChunkedConversion(output);
  decoder.add(compressed);
  decoder.close();
  final lineTime = RegExp(r'^\[(\d+),\d+\]', multiLine: true);
  final wordTime = RegExp(r'<\d+,\d+(?:,\d+)?>');
  final language = RegExp(r'^\[language:.*\]\r?\n?', multiLine: true);
  return utf8
      .decode(output.bytes.takeBytes())
      .replaceAll(language, '')
      .replaceAllMapped(lineTime, (match) {
        final time = int.parse(match[1]!);
        final minutes = (time ~/ 60000).toString().padLeft(2, '0');
        final seconds = (time ~/ 1000 % 60).toString().padLeft(2, '0');
        final millis = (time % 1000).toString().padLeft(3, '0');
        return '[$minutes:$seconds.$millis]';
      })
      .replaceAll(wordTime, '');
}

class _BoundedLyricSink implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > _lyricLimit) {
      throw const FormatException('KRC is too large');
    }
    bytes.add(data);
  }

  @override
  void close() {}
}

Future<Map<String, dynamic>> _metadataJson(HttpClient client, Uri url) async {
  final bytes = await _metadataBytes(client, url, limit: 512 * 1024);
  final result = jsonDecode(utf8.decode(bytes));
  if (result is! Map<String, dynamic>) {
    throw const FormatException('Invalid Kugou metadata response');
  }
  return result;
}

Future<Uint8List> _metadataBytes(
  HttpClient client,
  Uri url, {
  required int limit,
}) async {
  final request = await client.getUrl(url).timeout(_metadataTimeout);
  request.maxRedirects = 3;
  if (url.host == 'lyrics.kugou.com') {
    request.headers.set('KG-RC', '1');
    request.headers.set('User-Agent', 'KuGou2012-9020-ExpandSearchManager');
  }
  final response = await request.close().timeout(
    _metadataTimeout,
    onTimeout: () {
      request.abort();
      throw TimeoutException('Kugou metadata request timed out');
    },
  );
  // Cancel the body stream on failure rather than buffering an unwanted response.
  final data = BytesBuilder(copy: false);
  final deadline = Stopwatch()..start();
  await for (final chunk in response.timeout(_metadataTimeout)) {
    if (response.statusCode != HttpStatus.ok ||
        deadline.elapsed > _metadataTimeout ||
        data.length + chunk.length > limit) {
      throw const FormatException('Invalid Kugou metadata download');
    }
    data.add(chunk);
  }
  if (response.statusCode != HttpStatus.ok || data.isEmpty) {
    throw const FormatException('Empty Kugou metadata download');
  }
  return data.takeBytes();
}

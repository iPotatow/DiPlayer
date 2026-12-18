part of 'kugou_playlist.dart';

const lxLabels = {'kg': '酷狗', 'kw': '酷我', 'tx': 'QQ 音乐', 'wy': '网易云音乐'};

String activeLxPlatform(LxDownloadSource? source, String preferred) {
  final codes = source?.platforms.keys;
  if (codes == null || codes.isEmpty) return 'kg';
  return codes.contains(preferred) ? preferred : codes.first;
}

Uri _catalogUri(String code, String keyword) => switch (code) {
  'wy' => Uri.https('music.163.com', '/api/search/get', {
    's': keyword, 'type': '1', 'limit': '20', 'offset': '0',
  }),
  'tx' => Uri.https('c.y.qq.com', '/soso/fcgi-bin/client_search_cp', {
    'format': 'json', 'w': keyword, 'p': '1', 'n': '20',
  }),
  'kw' => Uri.https('search.kuwo.cn', '/r.s', {
    'all': keyword, 'ft': 'music', 'encoding': 'utf8', 'rformat': 'json',
    'mobi': '1', 'pn': '0', 'rn': '20', 'client': 'kt',
    'strategy': '2012', 'show_copyright_off': '1',
  }),
  _ => throw const KugouException('不支持该洛雪平台。'),
};

Map<String, Object?> matchLxTrack(
  KugouSong song, String code, Object? response, KugouDownloadQuality quality,
) {
  Object? at(Object? value, String key) => value is Map ? value[key] : null;
  final rows = switch (code) {
    'wy' => at(at(response, 'result'), 'songs'),
    'tx' => at(at(at(response, 'data'), 'song'), 'list'),
    'kw' => at(response, 'abslist'),
    _ => null,
  };
  String normalize(Object? value) => (_field(value) ?? '')
      .toLowerCase().replaceAll(RegExp(r'\s+'), '');
  String singers(Object? value) {
    if (value is List) value = value.map((v) => at(v, 'name')).join('&');
    final names = normalize(value).replaceAll('&amp;', '&')
        .split(RegExp(r'[、,&，;/+]+'))..sort();
    return names.join('&');
  }

  final title = normalize(song.title);
  final artist = singers(song.artist);
  if (rows is List && title.isNotEmpty && artist.isNotEmpty) {
    for (final row in rows.whereType<Map>()) {
      if (normalize(row['name'] ?? row['songname'] ?? row['SONGNAME']) != title ||
          singers(row['artists'] ?? row['singer'] ?? row['ARTIST']) != artist) {
        continue;
      }
      final length = _number(row['duration'] ?? row['interval'] ?? row['DURATION']);
      if (length != null && song.durationMs != null &&
          ((code == 'wy' ? length : length * 1000) - song.durationMs!).abs() > 3000) {
        continue;
      }
      final id = switch (code) {
        'wy' => row['id'],
        'tx' => row['songmid'],
        _ => _field(row['MUSICRID'])?.replaceFirst(RegExp(r'^MUSIC_'), ''),
      };
      if (id == null || !RegExp(r'^[a-zA-Z0-9]+$').hasMatch('$id') || '$id' == '0') {
        continue;
      }
      return {
        'source': code, 'songmid': id, 'name': song.title, 'singer': song.artist,
        'interval': song.toLxMusicInfo()['interval'],
        'albumId': at(row['album'], 'id') ?? row['albummid'] ?? row['ALBUMID'],
        'albumName': at(row['album'], 'name') ?? row['albumname'] ?? row['ALBUM'],
        if (code == 'tx') ...{
          'songId': row['songid'], 'strMediaMid': row['strMediaMid'] ?? id,
        },
        'types': [{'type': quality.lxType}],
        '_types': {quality.lxType: <String, Object?>{}},
        'typeUrl': <String, String>{},
      };
    }
  }
  throw KugouException('${lxLabels[code]}未匹配到同名同歌手的对应版本。');
}

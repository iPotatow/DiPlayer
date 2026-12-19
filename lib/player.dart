import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:lpinyin/lpinyin.dart';

bool matchesMusicName(String name, String query) {
  final label = name.toLowerCase();
  final pinyin = _pinyinTerms(label);
  final terms = query.trim().toLowerCase().split(RegExp(r'\s+'));
  return terms.every(
    (term) =>
        label.contains(term) ||
        (_romanizedTerm.hasMatch(term) && pinyin.contains(term)),
  );
}

class Track {
  Track(Map<String, dynamic> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      artist = data['artist'] as String,
      album = data['album'] as String? ?? '',
      albumArtist = data['albumArtist'] as String? ?? '',
      folder = data['folder'] as String,
      folderPath = data['folderPath'] as String? ?? data['folder'] as String,
      fileName = data['file'] as String? ?? '',
      duration = data['ms'] as int,
      hasLyrics = data['lyrics'] == true;

  final String id, title, artist, album, albumArtist, folder;
  final String fileName, folderPath;
  String get playlistName => folder.substring(folder.lastIndexOf('/') + 1);
  final int duration;
  final bool hasLyrics;
  late final _searchText = [
    title,
    artist,
    fileName,
    folder,
  ].join(' ').toLowerCase();
  late final _pinyin = _pinyinTerms(_searchText);

  bool matchesSearch(String term) =>
      _searchText.contains(term) ||
      _romanizedTerm.hasMatch(term) && _pinyin.contains(term);
}

final _naturalPart = RegExp(r'\d+|\D+');
final _hanRuns = RegExp(r'[\u3400-\u9fff]+');
final _romanizedTerm = RegExp(r'^[a-z]+$');

String _pinyinTerms(String text) => _hanRuns
    .allMatches(text)
    .expand((match) {
      const separator = '\u0001';
      try {
        final syllables = PinyinHelper.getPinyin(
          match.group(0)!,
          separator: separator,
        ).split(separator).where((part) => part.isNotEmpty).toList();
        return [syllables.join(), syllables.map((part) => part[0]).join()];
      } on PinyinException {
        return const <String>[];
      }
    })
    .join(' ');

int naturalCompare(String a, String b) {
  final left = _naturalPart.allMatches(a.toLowerCase()).iterator;
  final right = _naturalPart.allMatches(b.toLowerCase()).iterator;
  while (left.moveNext()) {
    if (!right.moveNext()) return 1;
    final x = left.current.group(0)!;
    final y = right.current.group(0)!;
    final nx = int.tryParse(x);
    final ny = int.tryParse(y);
    final comparison = nx != null && ny != null
        ? nx.compareTo(ny)
        : x.compareTo(y);
    if (comparison != 0) return comparison;
  }
  return right.moveNext() ? -1 : a.compareTo(b);
}

enum RepeatMode {
  off('顺序播放'),
  all('列表循环'),
  one('单曲循环');

  const RepeatMode(this.label);
  final String label;
}

class LocalPlaylist {
  LocalPlaylist(this.id, this.name, this.ids, {this.scanned = false});

  final String id;
  String name;
  final List<String> ids;
  final bool scanned;

  Map<String, Object> toJson() => {'id': id, 'name': name, 'tracks': ids};
}

class Lyric {
  static final _credits = RegExp(
    r'^(?:作词|作曲|词曲|填词|谱曲|词|曲|编曲|编词|制作人?|监制|录音(?:师|室)?|混音(?:师)?|母带(?:处理|工程师)?|和声(?:编写)?|吉他|贝斯|鼓手|演唱|歌手|出品人?|发行|策划|统筹|配唱制作人?|音乐总监|lyrics by|composed by|arranged by|produced by|mixed by|recorded by)\s*[:：]',
    caseSensitive: false,
  );
  static final _invalid = RegExp(
    r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F\u200B\uFEFF\uFFFD]',
  );

  Lyric(this.time, this.text);
  final int time;
  final String text;

  static List<Lyric> parse(String source, {bool clean = true}) {
    final offset =
        int.tryParse(
          RegExp(
                r'\[offset\s*:\s*([+-]?\d+)\]',
                caseSensitive: false,
              ).firstMatch(source)?[1] ??
              '',
        ) ??
        0;
    final stamp = RegExp(r'\[(\d{1,4}):(\d{2})(?:[.:](\d{1,3}))?\]');
    final lines = <Lyric>[];
    for (final line in const LineSplitter().convert(source)) {
      final raw = line.replaceAll(stamp, '').trim();
      final text = clean ? raw.replaceAll(_invalid, '').trim() : raw;
      if (clean && _credits.hasMatch(text)) continue;
      if (text.isEmpty) continue;
      for (final match in stamp.allMatches(line)) {
        final time =
            int.parse(match[1]!) * 60000 +
            int.parse(match[2]!) * 1000 +
            int.parse((match[3] ?? '').padRight(3, '0')) +
            offset;
        lines.add(Lyric(time < 0 ? 0 : time, text));
      }
    }
    return lines..sort((a, b) => a.time.compareTo(b.time));
  }
}

class Player extends ChangeNotifier {
  static const channel = MethodChannel('diplayer/player');

  List<Track> tracks = [];
  Map<String, Track> _library = {};
  List<String> order = [];
  List<Lyric> lyrics = [];
  String? _rawLyrics;
  bool cleanLyrics = true;
  static const _preferences = MethodChannel('diplayer/preferences');
  int _lyricsRevision = 0;

  Future<void> setCleanLyrics([bool? value]) async {
    final revision = ++_lyricsRevision;
    try {
      final enabled = await _preferences.invokeMethod<bool>(
        'cleanLyrics',
        value,
      );
      if (disposed || revision != _lyricsRevision || enabled == null) return;
      cleanLyrics = enabled;
      if (_rawLyrics != null) {
        lyrics = Lyric.parse(_rawLyrics!, clean: enabled);
        timing.value++;
      }
      notifyListeners();
    } on Exception {
      if (!disposed && value != null) notice.value = '歌词设置保存失败';
    }
  }

  String? id;
  String source = '';
  String scanSource = '';
  String? error;
  bool loading = true, playing = false, _failed = false, disposed = false;
  bool available = true;
  bool scanCancelled = false;
  int scanned = 0;
  int position = 0, duration = 0, _request = 0;
  late int _anchor;
  int _lastSaved = 0;
  int _seekRequested = -1000;
  int _saveSuspendedUntil = 0;
  final _wall = Stopwatch()..start();
  final _covers = LinkedHashMap<String, Future<Uint8List?>>();
  final notice = ValueNotifier<String?>(null);
  final timing = ValueNotifier<int>(0);
  Map<String, dynamic> _resume = {};
  final _orderedQueue = <String>[];
  int _queueRevision = 0;
  final _favorites = <String>[];
  final _recent = <String>[];
  final playlists = <LocalPlaylist>[];
  final _scannedPlaylists = <String, LocalPlaylist>{};

  Iterable<LocalPlaylist> get libraryPlaylists sync* {
    yield* playlists;
    yield* _scannedPlaylists.values;
  }

  final _random = Random();
  bool shuffle = false;
  RepeatMode repeat = RepeatMode.off;
  String? _recordedTrack;

  Track? get track => _library[id];
  List<Track> get queue => tracksFor(order);
  List<Track> get favorites => tracksFor(_favorites);
  List<Track> get recent => tracksFor(_recent);
  bool isFavorite(Track track) => _favorites.contains(track.id);
  List<Track> tracksFor(Iterable<String> ids) => [
    for (final key in ids)
      if (_library[key] case final track?) track,
  ];

  List<Track> search(String query) {
    final terms = query.toLowerCase().trim().split(RegExp(r'\s+'));
    if (terms.every((term) => term.isEmpty)) return const [];
    return tracks.where((track) => terms.every(track.matchesSearch)).toList();
  }

  int get displayedPosition {
    if (duration <= 0) return position;
    final elapsed = playing ? _wall.elapsedMilliseconds - _anchor : 0;
    return (position + elapsed).clamp(0, duration);
  }

  int get activeLyric {
    var low = 0;
    var high = lyrics.length;
    final elapsed = playing ? displayedPosition : position;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (lyrics[middle].time <= elapsed) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low - 1;
  }

  Future<void> start() async {
    unawaited(setCleanLyrics());
    _anchor = _wall.elapsedMilliseconds;
    channel.setMethodCallHandler(_receive);
    try {
      final value = await channel.invokeMethod<String>('ready');
      if (value != null) {
        final decoded = jsonDecode(value);
        if (decoded is Map<String, dynamic>) {
          _resume = decoded;
          shuffle = decoded['shuffle'] == true;
          repeat =
              RepeatMode.values.asNameMap()[decoded['repeat']] ??
              RepeatMode.off;
        }
      }
    } on FormatException {
      // A damaged resume record should still let the library load.
    } on PlatformException {
      // The library remains usable if Android cannot read the resume record.
    }
    try {
      final value = await channel.invokeMethod<String>('catalog');
      if (value != null) _loadCatalog(jsonDecode(value));
    } on FormatException {
      // A damaged catalog should not prevent playback.
    } on PlatformException {
      // Older hosts may not have saved a catalog yet.
    }
    if (!disposed) await send('scan');
  }

  Future<void> send(String method, [Object? args]) async {
    try {
      await channel.invokeMethod<void>(method, args);
    } on PlatformException {
      if (!disposed) notice.value = '操作失败，请重试。';
    }
  }

  Future<Uint8List?> cover(String id) {
    final cached = _covers.remove(id);
    if (cached != null) return _covers[id] = cached;
    if (_covers.length >= 12) _covers.remove(_covers.keys.first);
    return _covers[id] = channel.invokeMethod<Uint8List>('cover', id);
  }

  void select(Track track, {bool play = true, int start = 0}) {
    if (play && !available) {
      notice.value = '请重新连接 U 盘后播放。';
      return;
    }
    if (id != track.id) _recordedTrack = null;
    id = track.id;
    duration = track.duration;
    position = duration == 0 ? start : start.clamp(0, duration);
    playing = false;
    _rawLyrics = null;
    lyrics = [];
    _failed = false;
    _seekRequested = -1000;
    _saveSuspendedUntil = 0;
    save();
    unawaited(
      send('load', {
        'id': id,
        'position': position,
        'play': play,
        'title': track.title,
        'artist': track.artist,
        'duration': track.duration,
      }),
    );
    final request = ++_request;
    if (track.hasLyrics)
      unawaited(send('lyrics', {'id': id, 'request': request}));
    notifyListeners();
    timing.value++;
  }

  void playGroup(List<Track> group, Track track) {
    if (!available) {
      select(track);
      return;
    }
    _queueRevision++;
    _orderedQueue
      ..clear()
      ..addAll(group.map((track) => track.id).toSet());
    order = shuffle
        ? [track.id, ..._shuffled(_orderedQueue.where((id) => id != track.id))]
        : List.of(_orderedQueue);
    select(track);
  }

  void step(int delta) {
    final current = id;
    if (current == null || order.isEmpty) return;
    var next = order.indexOf(current) + delta;
    if (repeat == RepeatMode.all) next %= order.length;
    if (next < 0 || next >= order.length) return;
    if (_library[order[next]] case final track?) select(track);
  }

  void toggle() {
    final current = track;
    if (current == null) return;
    if (!available) {
      notice.value = '请重新连接 U 盘后播放。';
      return;
    }
    if (_failed) {
      select(current, start: position);
    } else {
      unawaited(send('toggle'));
    }
  }

  void seek(int target) {
    position = target;
    _anchor = _wall.elapsedMilliseconds;
    _seekRequested = _anchor;
    _saveSuspendedUntil = _anchor + 750;
    unawaited(send('seek', target));
    save();
    timing.value++;
  }

  void reorder(int from, int to) {
    order.insert(to, order.removeAt(from));
    _queueChanged();
  }

  List<String> _shuffled(Iterable<String> ids) =>
      ids.toList()..shuffle(_random);

  void toggleShuffle() {
    shuffle = !shuffle;
    final current = id;
    if (shuffle && current != null && order.contains(current)) {
      final after = order.indexOf(current) + 1;
      order = [...order.take(after), ..._shuffled(order.skip(after))];
    } else if (!shuffle) {
      order = List.of(_orderedQueue);
    }
    _queueChanged();
  }

  void setRepeat(RepeatMode mode) {
    repeat = mode;
    _queueChanged();
  }

  void enqueue(Track track, {bool next = false}) {
    if (track.id == id) return;
    void insert(List<String> ids) {
      ids.remove(track.id);
      ids.insert(next ? ids.indexOf(id ?? '') + 1 : ids.length, track.id);
    }

    insert(order);
    if (shuffle) insert(_orderedQueue);
    _queueChanged();
    notice.value = next ? '已设为下一首' : '已加入队尾';
  }

  bool Function()? removeFromQueue(Track track) {
    final index = order.indexOf(track.id);
    if (track.id == id || index < 0) return null;
    final orderedIndex = _orderedQueue.indexOf(track.id);
    order.removeAt(index);
    _orderedQueue.remove(track.id);
    _queueChanged();
    final revision = _queueRevision;
    return () {
      if (revision != _queueRevision || disposed) return false;
      order.insert(index, track.id);
      if (orderedIndex >= 0) _orderedQueue.insert(orderedIndex, track.id);
      _queueChanged();
      return true;
    };
  }

  void clearUpcoming() {
    final current = order.indexOf(id ?? '');
    if (current < 0) return;
    final upcoming = order.skip(current + 1).toSet();
    order.removeWhere(upcoming.contains);
    _orderedQueue.removeWhere(upcoming.contains);
    _queueChanged();
  }

  void _queueChanged() {
    _queueRevision++;
    if (!shuffle) {
      _orderedQueue
        ..clear()
        ..addAll(order);
    }
    save();
    notifyListeners();
  }

  void save() {
    _resume = {
      ..._resume,
      if (id != null) ...{
        'id': id,
        'pos': displayedPosition,
        'order': List.of(order),
        'orderedQueue': shuffle ? List.of(_orderedQueue) : null,
      },
      'shuffle': shuffle,
      'repeat': repeat.name,
    };
    _lastSaved = _wall.elapsedMilliseconds;
    unawaited(send('save', jsonEncode(_resume)));
  }

  List<String> _savedIds(Object? value) =>
      value is List ? value.whereType<String>().toSet().toList() : [];

  void _loadCatalog(Object? data) {
    if (data is! Map<String, dynamic>) return;
    _favorites.addAll(_savedIds(data['favorites']));
    _recent.addAll(_savedIds(data['recent']));
    final saved = data['playlists'];
    if (saved is! List) return;
    for (final item in saved.whereType<Map<String, dynamic>>()) {
      final id = item['id'];
      final name = item['name'];
      if (id is String && name is String && name.isNotEmpty) {
        playlists.add(LocalPlaylist(id, name, _savedIds(item['tracks'])));
      }
    }
  }

  void _catalogChanged() {
    unawaited(
      send(
        'saveCatalog',
        jsonEncode({
          'favorites': _favorites,
          'recent': _recent,
          'playlists': playlists.map((playlist) => playlist.toJson()).toList(),
        }),
      ),
    );
    notifyListeners();
  }

  void toggleFavorite(Track track) {
    if (!_favorites.remove(track.id)) _favorites.insert(0, track.id);
    _catalogChanged();
  }

  void clearRecent() {
    _recent.clear();
    _catalogChanged();
  }

  void _recordPlay() {
    final current = id;
    if (current == null || _recordedTrack == current) return;
    _recordedTrack = current;
    _recent
      ..remove(current)
      ..insert(0, current);
    if (_recent.length > 100) _recent.removeLast();
    _catalogChanged();
  }

  void createPlaylist(String name, [Track? first]) {
    playlists.add(
      LocalPlaylist(
        '${DateTime.now().microsecondsSinceEpoch}-${_random.nextInt(1 << 30)}',
        name,
        [if (first != null) first.id],
      ),
    );
    _catalogChanged();
  }

  void renamePlaylist(LocalPlaylist playlist, String name) {
    playlist.name = name;
    _catalogChanged();
  }

  void deletePlaylist(LocalPlaylist playlist) {
    playlists.remove(playlist);
    _catalogChanged();
  }

  void addToPlaylist(LocalPlaylist playlist, Track track) {
    if (playlist.ids.contains(track.id)) return;
    playlist.ids.add(track.id);
    _catalogChanged();
    notice.value = '已加入${playlist.name}';
  }

  void removeFromPlaylist(LocalPlaylist playlist, Track track) {
    if (playlist.ids.remove(track.id)) _catalogChanged();
  }

  void movePlaylistTrack(LocalPlaylist playlist, Track track, Track other) {
    final from = playlist.ids.indexOf(track.id);
    final to = playlist.ids.indexOf(other.id);
    if (from < 0 || to < 0 || from == to) return;
    playlist.ids.insert(to, playlist.ids.removeAt(from));
    _catalogChanged();
  }

  List<Track> _incoming = [];

  Future<void> _receive(MethodCall call) async {
    if (disposed || call.method != 'event') return;
    final arguments = call.arguments as List<Object?>;
    final type = arguments[0] as String;
    final value = arguments[1];
    switch (type) {
      case 'loading':
        _incoming = [];
        loading = true;
        scanCancelled = false;
        scanned = 0;
        scanSource = '';
        error = null;
      case 'scanProgress':
        if (value case [final String label, final int count]) {
          scanSource = label;
          scanned = count;
        } else if (value is int) {
          scanned = value;
        }
      case 'scanCancelled':
        _incoming = [];
        loading = false;
        scanCancelled = true;
      case 'scanError':
        _incoming = [];
        loading = false;
        error = value as String;
      case 'disconnected':
        _incoming = [];
        final wasAvailable = available;
        position = displayedPosition;
        playing = false;
        loading = false;
        available = false;
        error = value as String;
        if (id != null) save();
        if (wasAvailable && id != null) notice.value = error;
        timing.value++;
      case 'failure':
        playing = false;
        _failed = true;
        notice.value = value as String;
        timing.value++;
      case 'libraryPage':
        final page = value as List;
        if (page.first == true) _incoming = [];
        _incoming.addAll(_readTracks(jsonDecode(page.last as String)));
        return;
      case 'library':
        _loadLibrary(jsonDecode(value as String) as Map<String, dynamic>);
        return;
      case 'mediaStep':
        step(value as int);
        return;
      case 'mediaPlaySearch':
        final query = (value as String).trim();
        final matches = search(query);
        if (matches.isEmpty) {
          notice.value = '曲库里没有找到「$query」。';
        } else {
          final exact = matches
              .where(
                (track) => track.title.toLowerCase() == query.toLowerCase(),
              )
              .firstOrNull;
          playGroup(matches, exact ?? matches.first);
        }
        return;
      case 'mediaSeekTo':
      case 'mediaSeekBy':
        if (track != null && duration > 0) {
          final target = type == 'mediaSeekTo'
              ? value as int
              : displayedPosition + (value as int);
          seek(target.clamp(0, duration));
        }
        return;
      case 'lyrics':
        final data = jsonDecode(value as String) as Map<String, dynamic>;
        if (data['id'] != id || data['request'] != _request) return;
        _rawLyrics = data['text'] as String;
        lyrics = Lyric.parse(_rawLyrics!, clean: cleanLyrics);
        timing.value++;
      case 'ended':
        final current = track;
        if (value != id || current == null) return;
        if (repeat == RepeatMode.one) {
          select(current);
        } else if (repeat == RepeatMode.all ||
            order.indexOf(current.id) < order.length - 1) {
          step(1);
        } else {
          select(current, play: false);
        }
        return;
      case 'time':
        final data = jsonDecode(value as String) as Map<String, dynamic>;
        if (data['id'] != id) return;
        final now = _wall.elapsedMilliseconds;
        final wasPlaying = playing;
        playing = data['playing'] as bool;
        duration = data['duration'] as int;
        if (now - _seekRequested >= 350) {
          position = data['ms'] as int;
          _anchor = now;
        }
        timing.value++;
        if (playing && !wasPlaying) _recordPlay();
        if (now >= _saveSuspendedUntil &&
            ((playing && now - _lastSaved > 2000) ||
                (wasPlaying && !playing))) {
          save();
        }
        if (playing == wasPlaying) return;
    }
    notifyListeners();
  }

  void _loadLibrary(Map<String, dynamic> data) {
    final count = data['pageCountTracks'];
    final pending = _incoming;
    _incoming = [];
    if (count != null && count != 0 && pending.length != count) {
      loading = false;
      error = '曲库数据不完整，请重新扫描。';
      notifyListeners();
      return;
    }
    _queueRevision++;
    final cached = data['cached'] == true;
    final keep = data['sameSource'] == true;
    final previous = track;
    final wasAvailable = available;
    loading = cached;
    scanCancelled = false;
    available = data['available'] != false;
    error = null;
    source = data['label'] as String;
    tracks = count == null ? _readTracks(data['tracks']) : (count == 0 ? <Track>[] : pending);
    _sortTracks();
    _covers.clear();
    _indexTracks();
    if (keep && previous != null) {
      // A refresh must not stop the decoder that already has the current file open.
      if (!_library.containsKey(previous.id) && playing) {
        _library[previous.id] = previous;
      }
      if (_library[id] case final current?) {
        order = order.where(_library.containsKey).toList();
        _orderedQueue.removeWhere((key) => !_library.containsKey(key));
        if (!order.contains(current.id)) order.insert(0, current.id);
        if (!_orderedQueue.contains(current.id))
          _orderedQueue.insert(0, current.id);
        if (!wasAvailable && available) {
          select(current, play: false, start: position);
        } else {
          save();
          notifyListeners();
        }
        return;
      }
    }
    final savedId = _resume['id'];
    final savedOrder = _resume['order'];
    final restored = _library[savedId];
    order = restored != null && savedOrder is List
        ? savedOrder
              .whereType<String>()
              .where(_library.containsKey)
              .toSet()
              .toList()
        : [];
    final restoredQueue = order.contains(savedId);
    if (!restoredQueue) {
      order = tracks.map((track) => track.id).toList();
    }
    final validIds = order.toSet();
    final orderedIds = _savedIds(
      _resume['orderedQueue'],
    ).where(validIds.contains).toSet();
    _orderedQueue
      ..clear()
      ..addAll(orderedIds)
      ..addAll(order.where((key) => !orderedIds.contains(key)));
    if (!restoredQueue && shuffle && order.isNotEmpty) {
      final first = restored?.id ?? order.first;
      order = [first, ..._shuffled(order.where((id) => id != first))];
    }
    if (tracks.isEmpty) {
      id = null;
      playing = false;
      position = duration = 0;
      _rawLyrics = null;
      lyrics = [];
      notifyListeners();
      timing.value++;
      return;
    }
    final savedPosition = _resume['pos'];
    select(
      restored ?? tracks.first,
      play: false,
      start: restored != null && savedPosition is num
          ? savedPosition.toInt().clamp(0, 2147483647)
          : 0,
    );
  }

  void _sortTracks() {
    tracks.sort((a, b) {
      final folder = naturalCompare(a.folder, b.folder);
      return folder == 0
          ? naturalCompare(
              a.fileName.isEmpty ? a.title : a.fileName,
              b.fileName.isEmpty ? b.title : b.fileName,
            )
          : folder;
    });
  }

  List<Track> _readTracks(Object? tracks) => (tracks as List? ?? [])
      .cast<Map<String, dynamic>>()
      .map(Track.new)
      .toList();

  void _indexTracks() {
    _library = {for (final track in tracks) track.id: track};
    _scannedPlaylists.clear();
    for (final track in tracks) {
      final path = track.folderPath;
      _scannedPlaylists
          .putIfAbsent(
            path,
            () => LocalPlaylist(
              'usb:$path',
              track.playlistName,
              [],
              scanned: true,
            ),
          )
          .ids
          .add(track.id);
    }
  }

  @override
  void dispose() {
    disposed = true;
    channel.setMethodCallHandler(null);
    timing.dispose();
    notice.dispose();
    super.dispose();
  }
}

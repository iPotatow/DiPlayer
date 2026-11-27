import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class Track {
  Track(Map<String, dynamic> data)
    : id = data['id'] as String,
      title = data['title'] as String,
      artist = data['artist'] as String,
      folder = data['folder'] as String,
      duration = data['ms'] as int,
      hasLyrics = data['lyrics'] == true;

  final String id, title, artist, folder;
  final int duration;
  final bool hasLyrics;
}

class Lyric {
  Lyric(this.time, this.text);
  final int time;
  final String text;

  static List<Lyric> parse(String source) {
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
      final text = line.replaceAll(stamp, '').trim();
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
  List<Track> _scannedTracks = [];
  List<Track> _downloadedTracks = [];
  Map<String, Track> _library = {};
  List<String> order = [];
  List<Lyric> lyrics = [];
  String? id;
  String source = '';
  String? error;
  bool loading = true, playing = false, _failed = false, disposed = false;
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

  Track? get track => _library[id];
  List<Track> get queue => [for (final key in order) _library[key]!];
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
    _anchor = _wall.elapsedMilliseconds;
    channel.setMethodCallHandler(_receive);
    try {
      final value = await channel.invokeMethod<String>('ready');
      if (value != null) {
        final decoded = jsonDecode(value);
        if (decoded is Map<String, dynamic>) _resume = decoded;
      }
    } on FormatException {
      // A damaged resume record should still let the library load.
    } on PlatformException {
      // The library remains usable if Android cannot read the resume record.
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
    if (_covers.length >= 32) _covers.remove(_covers.keys.first);
    return _covers[id] = channel.invokeMethod<Uint8List>('cover', id);
  }

  void select(Track track, {bool play = true, int start = 0}) {
    id = track.id;
    duration = track.duration;
    position = duration == 0 ? start : start.clamp(0, duration);
    playing = false;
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
    order = group.map((track) => track.id).toList();
    select(track);
  }

  void step(int delta) {
    final current = id;
    if (current == null || order.isEmpty) return;
    final next = (order.indexOf(current) + delta) % order.length;
    select(_library[order[next]]!);
  }

  void toggle() {
    final current = track;
    if (current == null) return;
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
    save();
    notifyListeners();
  }

  void save() {
    if (id == null) return;
    _resume = {'id': id, 'pos': displayedPosition, 'order': List.of(order)};
    _lastSaved = _wall.elapsedMilliseconds;
    unawaited(send('save', jsonEncode(_resume)));
  }

  Future<void> _receive(MethodCall call) async {
    if (disposed || call.method != 'event') return;
    final arguments = call.arguments as List<Object?>;
    final type = arguments[0] as String;
    final value = arguments[1];
    switch (type) {
      case 'loading':
        loading = true;
        error = null;
      case 'scanError':
        loading = false;
        error = value as String;
      case 'failure':
        playing = false;
        _failed = true;
        notice.value = value as String;
        timing.value++;
      case 'library':
        _loadLibrary(jsonDecode(value as String) as Map<String, dynamic>);
        return;
      case 'mediaStep':
        step(value as int);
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
      case 'usbTrack':
        final track = Track(
          jsonDecode(value as String) as Map<String, dynamic>,
        );
        _scannedTracks = [
          for (final item in _scannedTracks)
            if (item.id != track.id) item,
          track,
        ];
        _sortScannedTracks();
        _mergeTracks();
        if (this.track == null) {
          order = tracks.map((item) => item.id).toList();
          select(track, play: false);
          return;
        }
      case 'downloads':
        _downloadedTracks = _readTracks(jsonDecode(value as String));
        _mergeTracks();
        if (track == null && tracks.isNotEmpty) {
          final restored = _library[_resume['id']];
          final savedPosition = _resume['pos'];
          order = tracks.map((track) => track.id).toList();
          select(
            restored ?? tracks.first,
            play: false,
            start: restored != null && savedPosition is num
                ? savedPosition.toInt().clamp(0, 2147483647)
                : 0,
          );
          return;
        }
      case 'lyrics':
        final data = jsonDecode(value as String) as Map<String, dynamic>;
        if (data['id'] != id || data['request'] != _request) return;
        lyrics = Lyric.parse(data['text'] as String);
        timing.value++;
      case 'ended':
        final current = track;
        if (value != id || current == null) return;
        if (order.indexOf(current.id) < order.length - 1) {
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
    loading = false;
    error = null;
    source = data['label'] as String;
    _scannedTracks = _readTracks(data['tracks']);
    _downloadedTracks = _readTracks(data['downloads']);
    if (data['demo'] != true) _sortScannedTracks();
    _covers.clear();
    _mergeTracks();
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
    if (!order.contains(savedId))
      order = tracks.map((track) => track.id).toList();
    if (tracks.isEmpty) {
      id = null;
      playing = false;
      position = duration = 0;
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

  void _sortScannedTracks() {
    _scannedTracks.sort((a, b) {
      final folder = a.folder.compareTo(b.folder);
      return folder == 0 ? a.title.compareTo(b.title) : folder;
    });
  }

  List<Track> _readTracks(Object? tracks) => (tracks as List? ?? [])
      .cast<Map<String, dynamic>>()
      .map(Track.new)
      .toList();

  void _mergeTracks() {
    tracks = [..._scannedTracks, ..._downloadedTracks];
    _library = {for (final track in tracks) track.id: track};
    order = order.where(_library.containsKey).toList();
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

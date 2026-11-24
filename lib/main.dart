import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(
  MaterialApp(
    title: 'DiPlayer',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff865134),
      useMaterial3: true,
    ),
    home: const Dashboard(),
  ),
);

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> {
  static const native = MethodChannel('cn.yantu.music/player');
  final tracks = <String, Map<String, dynamic>>{};
  List<String> queue = [];
  int tab = 0, position = 0, duration = 0, request = 0, lastSaved = -1;
  String id = '', label = '', folder = '', status = '';
  bool playing = false;
  Uint8List? cover;
  List<(int, String)> lyrics = [];

  @override
  void initState() {
    super.initState();
    native.setMethodCallHandler(receive);
    native.invokeMethod('ready');
  }

  Future<void> receive(MethodCall call) async {
    if (!mounted) return;
    final raw = call.arguments;
    switch (call.method) {
      case 'loading':
        setState(() => status = '正在扫描音乐目录…');
      case 'library':
        final data = jsonDecode(raw);
        final saved = jsonDecode(
          await native.invokeMethod<String>('resume') ?? '{}',
        );
        if (!mounted) return;
        tracks.clear();
        for (final t in data['tracks']) {
          tracks[t['id']] = Map<String, dynamic>.from(t);
        }
        final remembered = tracks.containsKey(saved['id']);
        final previous =
            remembered ? List<String>.from(saved['order'] ?? []) : <String>[];
        queue =
            {...previous.where(tracks.containsKey), ...tracks.keys}.toList();
        setState(() {
          folder = '';
          label = data['label'];
          id = '';
          playing = false;
          cover = null;
          status = queue.isEmpty ? '此目录没有可播放的音乐' : '';
        });
        if (queue.isNotEmpty)
          select(
            remembered ? saved['id'] : queue.first,
            play: false,
            start: remembered ? (saved['pos'] ?? 0) : 0,
          );
      case 'scanError':
      case 'failure':
        setState(() {
          status = raw;
          playing = false;
        });
      case 'ended':
        if (raw == id) advance(1);
      case 'time':
        final t = jsonDecode(raw);
        if (t['id'] != id) return;
        setState(() {
          position = t['ms'];
          duration = t['duration'];
          playing = t['playing'];
        });
        if (position ~/ 1000 != lastSaved) save();
      case 'lyrics':
        final data = jsonDecode(raw);
        if (data['id'] != id || data['request'] != request) return;
        final lines = <(int, String)>[];
        final stamp = RegExp(r'\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]');
        for (final line in (data['text'] as String).split('\n')) {
          for (final t in stamp.allMatches(line)) {
            final ms =
                (int.parse(t[1]!) * 60 + int.parse(t[2]!)) * 1000 +
                int.parse((t[3] ?? '').padRight(3, '0'));
            lines.add((ms, line.replaceAll(stamp, '').trim()));
          }
        }
        lines.sort((a, b) => a.$1.compareTo(b.$1));
        setState(() => lyrics = lines);
    }
  }

  void save() {
    lastSaved = position ~/ 1000;
    native.invokeMethod(
      'save',
      jsonEncode({'id': id, 'pos': position, 'order': queue}),
    );
  }

  Future<void> select(String key, {bool play = true, int start = 0}) async {
    final t = tracks[key]!;
    final ticket = ++request;
    setState(() {
      id = key;
      position = start;
      duration = t['ms'];
      lyrics = [];
      cover = null;
      status = '';
      playing = false;
    });
    await native.invokeMethod('load', {
      'id': key,
      'position': start,
      'play': play,
    });
    if (!mounted || ticket != request) return;
    save();
    if (t['lyrics'] == true)
      native.invokeMethod('lyrics', {'id': key, 'request': ticket});
    final art = t['art'] as String;
    final bytes =
        art.startsWith('data:')
            ? base64Decode(art.split(',').last)
            : await native.invokeMethod<Uint8List>('cover', {'id': key});
    if (mounted && ticket == request) setState(() => cover = bytes);
  }

  void advance(int step) {
    if (queue.isNotEmpty)
      select(queue[(queue.indexOf(id) + step) % queue.length]);
  }

  Widget tile(String key) => ListTile(
    key: ValueKey(key),
    selected: id == key,
    leading: const Icon(Icons.music_note),
    title: Text(tracks[key]!['title']),
    subtitle: Text(tracks[key]!['artist']),
    onTap: () => select(key),
  );

  Widget library() {
    final folders =
        tracks.values.map((t) => t['folder'] as String).toSet().toList()
          ..sort();
    if (folder.isEmpty)
      return ListView.builder(
        itemCount: folders.length,
        itemBuilder:
            (_, i) => ListTile(
              leading: const Icon(Icons.folder_outlined),
              title: Text(folders[i]),
              onTap: () => setState(() => folder = folders[i]),
            ),
      );
    final keys =
        tracks.keys.where((k) => tracks[k]!['folder'] == folder).toList();
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.arrow_back),
          title: Text(folder),
          onTap: () => setState(() => folder = ''),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: keys.length,
            itemBuilder: (_, i) => tile(keys[i]),
          ),
        ),
      ],
    );
  }

  Widget player() {
    final line = lyrics.where((v) => v.$1 <= position).lastOrNull;
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child:
                cover == null
                    ? const Icon(Icons.album, size: 90)
                    : Image.memory(cover!, fit: BoxFit.contain),
          ),
        ),
        Expanded(
          flex: 2,
          child: Center(
            child: ListView(
              shrinkWrap: true,
              children: [
                Text(
                  tracks[id]?['title'] ?? '尚未选择曲目',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                Text(tracks[id]?['artist'] ?? ''),
                if (line != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(line.$2),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = tracks[id];
    return Scaffold(
      appBar: AppBar(
        title: const Text('DiPlayer'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.usb),
            label: const Text('选择音乐目录'),
            onPressed: () => native.invokeMethod('pick'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (status.isNotEmpty) Text(status),
            Expanded(
              child: switch (tab) {
                0 => ListView(
                  children: [
                    ListTile(
                      title: const Text('继续播放'),
                      subtitle: Text(t?['title'] ?? '暂无记录'),
                      leading: const Icon(Icons.play_circle_outline),
                      onTap:
                          t == null
                              ? null
                              : () {
                                setState(() => tab = 2);
                                if (!playing) native.invokeMethod('toggle');
                              },
                    ),
                    ListTile(
                      title: const Text('本地音乐'),
                      subtitle: Text('$label · ${tracks.length} 首'),
                      leading: const Icon(Icons.library_music),
                      onTap: () => setState(() => tab = 1),
                    ),
                    TextButton(
                      onPressed: () => native.invokeMethod('demo'),
                      child: const Text('试听示例唱片'),
                    ),
                  ],
                ),
                1 => library(),
                2 => player(),
                _ => ReorderableListView.builder(
                  itemCount: queue.length,
                  itemBuilder: (_, i) => tile(queue[i]),
                  onReorder: (from, to) {
                    setState(() {
                      final key = queue.removeAt(from);
                      queue.insert(to > from ? to - 1 : to, key);
                    });
                    save();
                  },
                ),
              },
            ),
            if (t != null)
              Row(
                children: [
                  IconButton(
                    tooltip: '上一首',
                    icon: const Icon(Icons.skip_previous),
                    onPressed: () => advance(-1),
                  ),
                  IconButton(
                    tooltip: playing ? '暂停' : '播放',
                    icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                    onPressed: () => native.invokeMethod('toggle'),
                  ),
                  IconButton(
                    tooltip: '下一首',
                    icon: const Icon(Icons.skip_next),
                    onPressed: () => advance(1),
                  ),
                  Expanded(
                    child: Slider(
                      value: position.clamp(0, duration).toDouble(),
                      max: duration > 0 ? duration.toDouble() : 1,
                      onChanged:
                          duration == 0
                              ? null
                              : (v) {
                                setState(() => position = v.round());
                                native.invokeMethod('seek', {'ms': position});
                              },
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      bottomNavigationBar: NavigationBar(
        height: 60,
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), label: '首页'),
          NavigationDestination(icon: Icon(Icons.folder_outlined), label: '曲库'),
          NavigationDestination(icon: Icon(Icons.album), label: '正在播放'),
          NavigationDestination(icon: Icon(Icons.queue_music), label: '队列'),
        ],
      ),
    );
  }

  @override
  void dispose() {
    native.setMethodCallHandler(null);
    super.dispose();
  }
}

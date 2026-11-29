import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'deck_icons.dart';
import 'player.dart';
import 'relief_theme.dart';

const defaultCover = 'android/app/src/main/assets/sunset.jpg';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    ),
  );
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: const Color(0xff242621),
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: const Color(0xff242621),
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const DiPlayer());
}

class DiPlayer extends StatelessWidget {
  const DiPlayer({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'DiPlayer',
    theme: ThemeData(
      useMaterial3: true,
      fontFamily: 'Roboto',
      colorScheme: ColorScheme.fromSeed(seedColor: accent, surface: paper)
          .copyWith(
            primary: accentInk,
            onSurface: ink,
            surfaceContainerHighest: selected,
          ),
      scaffoldBackgroundColor: paper,
      dividerColor: line,
      sliderTheme: const SliderThemeData(
        activeTrackColor: Color(0xff0088ff),
        inactiveTrackColor: Color(0xffc7c7cc),
        thumbColor: Color(0xff0076e0),
        trackHeight: 5,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accentInk,
          foregroundColor: Colors.white,
        ),
      ),
      listTileTheme: const ListTileThemeData(minTileHeight: 56, textColor: ink),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: ink,
          side: const BorderSide(color: line),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      ),
    ),
    home: const Deck(),
  );
}

enum Page { home, library, playing }

class Deck extends StatefulWidget {
  const Deck({super.key});

  @override
  State<Deck> createState() => _DeckState();
}

class _DeckState extends State<Deck>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final player = Player();
  late final AnimationController drawer;
  Page page = Page.home;
  Page playbackOrigin = Page.home;
  bool allSongs = false;
  String? folder;
  bool queueOpen = false;
  double drawerDrag = 0;
  bool get reduced => MediaQuery.disableAnimationsOf(context);
  bool scanFailed = false;

  @override
  void initState() {
    super.initState();
    drawer =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 280),
        )..addStatusListener((status) {
          if (status == AnimationStatus.dismissed && !queueOpen && mounted)
            setState(() {});
        });
    WidgetsBinding.instance.addObserver(this);
    player.addListener(_update);
    player.notice.addListener(_notice);
    unawaited(player.start());
  }

  void _update() {
    setState(() {
      final failed = player.error != null;
      if (failed && !scanFailed) {
        page = Page.library;
        folder = null;
      }
      if (player.loading) {
        folder = null;
      } else if (!failed && player.tracks.isEmpty && page == Page.playing) {
        page = Page.library;
      }
      scanFailed = failed;
    });
  }

  void _notice() {
    final text = player.notice.value;
    if (text == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
    player.notice.value = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) player.save();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    player.save();
    player.dispose();
    drawer.dispose();
    super.dispose();
  }

  void navigate(Page next, {bool? songs}) {
    setState(() {
      if (next == Page.playing && page != Page.playing) playbackOrigin = page;
      page = next;
      if (songs != null) {
        allSongs = songs;
        folder = null;
      }
    });
  }

  void setQueue(bool open, {double? velocity}) {
    final speed = velocity ?? drawer.velocity;
    setState(() => queueOpen = open);
    final target = open ? 1.0 : 0.0;
    if (reduced || drawer.value == target) {
      drawer.value = target;
      return;
    }
    final spring = SpringSimulation(
      const SpringDescription(mass: 1, stiffness: 380, damping: 39),
      drawer.value,
      target,
      speed,
    );
    if (open) {
      drawer.animateWith(spring);
    } else {
      drawer.animateBackWith(spring);
    }
  }

  void back() {
    if (queueOpen) {
      setQueue(false);
    } else if (page == Page.playing) {
      navigate(playbackOrigin);
    } else if (page == Page.library && folder != null) {
      setState(() => folder = null);
    } else if (page != Page.home) {
      navigate(Page.home);
    }
  }

  void playGroup(List<Track> group, Track track) {
    player.playGroup(group, track);
    if (queueOpen) setQueue(false);
    navigate(Page.playing);
  }

  @override
  Widget build(BuildContext context) {
    final current = player.track;
    return PopScope(
      canPop: !queueOpen && page == Page.home,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) back();
      },
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final width = bounds.maxWidth <= 700
                  ? math.min(480.0, bounds.maxWidth)
                  : (bounds.maxWidth * .54).clamp(450, 780).toDouble();
              return Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeSemantics(
                    excluding: queueOpen,
                    child: Column(
                      children: [
                        topBar(bounds.maxWidth),
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: reduced
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            switchInCurve: Curves.easeOut,
                            switchOutCurve: Curves.easeIn,
                            layoutBuilder: (current, previous) => Stack(
                              fit: StackFit.expand,
                              children: [
                                for (final child in previous)
                                  IgnorePointer(
                                    child: ExcludeSemantics(child: child),
                                  ),
                                if (current != null) current,
                              ],
                            ),
                            child: KeyedSubtree(
                              key: ValueKey(page),
                              child: switch (page) {
                                Page.home => home(current),
                                Page.library => library(),
                                Page.playing =>
                                  current == null
                                      ? libraryState('还没有可播放的歌曲')
                                      : nowPlaying(current, bounds.maxWidth),
                              },
                            ),
                          ),
                        ),
                        if (current != null && page != Page.playing)
                          dock(current, bounds.maxWidth),
                      ],
                    ),
                  ),
                  if (queueOpen || !drawer.isDismissed)
                    AnimatedBuilder(
                      animation: drawer,
                      child: queuePanel(width),
                      builder: (context, child) {
                        final amount = drawer.value.clamp(0.0, 1.0);
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            Semantics(
                              label: '关闭播放队列',
                              button: true,
                              child: GestureDetector(
                                onTap: () => setQueue(false),
                                child: ColoredBox(
                                  color: const Color(
                                    0xff25202f,
                                  ).withValues(alpha: amount * .35),
                                ),
                              ),
                            ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: Transform.translate(
                                offset: Offset(
                                  reduced ? 0 : (1 - amount) * width,
                                  0,
                                ),
                                child: child,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  double edge(double width) =>
      width <= 700 ? 12 : (width * .03).clamp(22, 54).toDouble();

  Widget tabs<T>({
    required Map<T, String> items,
    required T value,
    required ValueChanged<T> onSelected,
    required double width,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in items.entries)
          Semantics(
            selected: item.key == value,
            child: TextButton(
              onPressed: () => onSelected(item.key),
              style: TextButton.styleFrom(
                foregroundColor: item.key == value ? accentInk : ink,
                minimumSize: const Size(0, 46),
                padding: EdgeInsets.symmetric(
                  horizontal: (width * .021).clamp(13, 34).toDouble(),
                ),
                textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontSize: (width * .018).clamp(15, 24).toDouble(),
                  fontWeight: FontWeight.w700,
                ),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      width: 3,
                      color: item.key == value ? accent : Colors.transparent,
                    ),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Text(item.value),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget topBar(double width) {
    final backLabel = switch (playbackOrigin) {
      Page.library => folder ?? '本地曲库',
      _ => '首页',
    };
    final returnButton = TextButton.icon(
      onPressed: back,
      icon: const Icon(DeckIcons.back),
      label: title(backLabel),
    );
    if (page == Page.playing && width <= 760) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: edge(width)),
        child: Row(
          children: [
            Flexible(child: returnButton),
            const Spacer(),
            const Text('正在播放', style: TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );
    }
    final brand = page == Page.playing
        ? returnButton
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: (width * .033).clamp(29, 44).toDouble(),
                child: Icon(
                  DeckIcons.record,
                  color: accentInk,
                  size: (width * .033).clamp(29, 44).toDouble(),
                ),
              ),
              const SizedBox(width: 9),
              Text(
                'DiPlayer',
                style: TextStyle(
                  color: ink,
                  fontSize: (width * .024).clamp(20, 36).toDouble(),
                  fontWeight: FontWeight.w800,
                  fontStyle: FontStyle.italic,
                  letterSpacing: -.8,
                ),
              ),
            ],
          );
    final navigation = tabs(
      items: const {
        Page.home: '首页',
        Page.library: '本地曲库',
        Page.playing: '正在播放',
      },
      value: page,
      onSelected: navigate,
      width: width,
    );
    final pick = OutlinedButton.icon(
      onPressed: () => player.send('pick'),
      icon: const Icon(DeckIcons.usb, size: 22),
      label: const Text('选择音乐目录', style: TextStyle(fontSize: 17)),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(edge(width), 1, edge(width), 3),
      child: width <= 760
          ? Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: navigation,
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: '选择音乐目录',
                  onPressed: () => player.send('pick'),
                  icon: const Icon(DeckIcons.usb),
                ),
              ],
            )
          : SizedBox(
              height: 52,
              child: Row(
                children: [
                  Expanded(
                    child: Align(alignment: Alignment.centerLeft, child: brand),
                  ),
                  navigation,
                  Expanded(
                    child: Align(alignment: Alignment.centerRight, child: pick),
                  ),
                ],
              ),
            ),
    );
  }

  Widget home(Track? current) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth;
      final wide = width > 700;
      final compact = bounds.maxHeight < 270;
      final gap = wide ? 32.0 : 14.0;
      final samples = <String, Track>{};
      for (final track in player.tracks) {
        samples.putIfAbsent(track.folder, () => track);
        if (samples.length == 3) break;
      }
      final art = current == null
          ? Image.asset(defaultCover, fit: BoxFit.cover)
          : cover(current, radius: 16);
      return Padding(
        padding: EdgeInsets.fromLTRB(
          edge(width),
          compact ? 5 : 18,
          edge(width),
          compact ? 8 : 20,
        ),
        child: Row(
          children: [
            Expanded(
              flex: wide ? 10 : 8,
              child: Center(
                child: AspectRatio(
                  aspectRatio: compact ? 1.45 : 1,
                  child: DecoratedBox(
                    decoration: relief(18),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Material(
                        clipBehavior: Clip.antiAlias,
                        borderRadius: BorderRadius.circular(16),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            art,
                            if (current != null)
                              Material(
                                type: MaterialType.transparency,
                                child: InkWell(
                                  onTap: () => navigate(Page.playing),
                                  child: Semantics(
                                    button: true,
                                    label: '打开正在播放',
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(width: gap),
            Expanded(
              flex: 11,
              child: ListView(
                key: const PageStorageKey('home-folders'),
                children: [
                  heading(
                    current?.title ?? '继续播放',
                    size: compact
                        ? 26
                        : (width * .045).clamp(30, 68).toDouble(),
                  ),
                  Text(
                    current?.artist ?? (player.loading ? '正在读取曲库…' : '暂无播放记录'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: muted, fontSize: compact ? 15 : 21),
                  ),
                  if (current == null && !player.loading)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => player.send('demo'),
                        icon: const Icon(DeckIcons.playCircle),
                        label: const Text('试听示例唱片'),
                      ),
                    ),
                  SizedBox(height: compact ? 4 : 14),
                  const Divider(height: 1, color: line),
                  Row(
                    children: [
                      Expanded(
                        child: heading('我的文件夹', size: compact ? 18 : 24),
                      ),
                      TextButton(
                        onPressed: () => navigate(Page.library, songs: false),
                        child: const Text('查看全部'),
                      ),
                    ],
                  ),
                  if (samples.isEmpty)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () => player.send('pick'),
                        icon: const Icon(DeckIcons.usb),
                        label: const Text('选择音乐目录'),
                      ),
                    )
                  else
                    for (final entry in samples.entries)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 4,
                        ),
                        minTileHeight: compact ? 48 : 66,
                        leading: SizedBox.square(
                          dimension: compact ? 38 : 50,
                          child: cover(entry.value),
                        ),
                        title: heading(entry.key, size: compact ? 16 : 20),
                        trailing: const Icon(DeckIcons.chevron, size: 20),
                        onTap: () => setState(() {
                          allSongs = false;
                          folder = entry.key;
                          page = Page.library;
                        }),
                      ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  Widget sectionHeading(String label, IconData icon) => Row(
    children: [
      Icon(icon, color: accentOutline, size: 34),
      const SizedBox(width: 12),
      Flexible(
        child: heading(
          label,
          size: (MediaQuery.sizeOf(context).width * .032)
              .clamp(27, 51)
              .toDouble(),
        ),
      ),
    ],
  );

  Widget libraryState(String label, {String? error}) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            error == null ? DeckIcons.folder : DeckIcons.warning,
            color: accentOutline,
            size: 36,
          ),
          const SizedBox(height: 8),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: ink,
              fontSize: 24,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (error != null) Text(error, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 6,
            children: [
              FilledButton(
                onPressed: () => player.send('pick'),
                child: Text(error == null ? '选择音乐目录' : '重新选择目录'),
              ),
              OutlinedButton(
                onPressed: () => player.send('demo'),
                child: const Text('试听示例唱片'),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget library() {
    final groups = <String, List<Track>>{};
    for (final track in player.tracks) {
      (groups[track.folder] ??= []).add(track);
    }
    final group = folder == null ? player.tracks : groups[folder] ?? [];
    final folders = groups.entries.toList(growable: false);
    final width = MediaQuery.sizeOf(context).width;
    final compact = MediaQuery.sizeOf(context).height <= 450;
    final libraryTabs = tabs(
      items: const {false: '文件夹', true: '全部歌曲'},
      value: allSongs,
      width: width,
      onSelected: (value) => setState(() => allSongs = value),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(edge(width), 8, edge(width), 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (folder == null && compact)
            Row(
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: libraryTabs,
                  ),
                ),
                if (player.source.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  const Icon(DeckIcons.usb, size: 16, color: muted),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      player.source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted),
                    ),
                  ),
                ],
              ],
            )
          else if (folder == null) ...[
            Row(
              children: [
                Flexible(child: sectionHeading('本地曲库', DeckIcons.playCircle)),
                if (player.source.isNotEmpty) ...[
                  const SizedBox(width: 16),
                  const Icon(DeckIcons.usb, color: muted, size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      player.source,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 9),
            Align(alignment: Alignment.centerLeft, child: libraryTabs),
          ] else ...[
            if (!compact)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: back,
                  icon: const Icon(DeckIcons.back),
                  style: TextButton.styleFrom(foregroundColor: ink),
                  label: const Text('文件夹'),
                ),
              ),
            if (group.isNotEmpty || compact)
              Row(
                children: [
                  if (compact)
                    IconButton(
                      tooltip: '返回文件夹',
                      onPressed: back,
                      icon: const Icon(DeckIcons.back),
                    )
                  else
                    SizedBox.square(dimension: 72, child: cover(group.first)),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        heading(folder!, size: compact ? 21 : 30),
                        Text(
                          '${group.length} 首歌曲',
                          style: const TextStyle(color: muted),
                        ),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: group.isEmpty
                        ? null
                        : () => playGroup(group, group.first),
                    icon: const Icon(DeckIcons.play),
                    label: const Text('全部播放'),
                  ),
                ],
              ),
          ],
          SizedBox(height: compact ? 5 : 13),
          if (player.error case final error? when player.tracks.isNotEmpty)
            Text(error, style: const TextStyle(color: muted)),
          Expanded(
            child: ReliefPanel(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: switch ((player.loading, player.error, group.isEmpty)) {
                (true, _, _) => const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('正在扫描音乐目录…'),
                    ],
                  ),
                ),
                (false, final String error, true) when player.tracks.isEmpty =>
                  libraryState('无法读取音乐目录', error: error),
                (false, _, true) => libraryState('这个目录里没有可播放的歌曲'),
                _ when allSongs || folder != null => ListView.builder(
                  key: PageStorageKey((allSongs, folder)),
                  itemCount: group.length,
                  itemBuilder: (_, i) =>
                      trackRow(group[i], () => playGroup(group, group[i])),
                ),
                _ => ListView.builder(
                  key: const PageStorageKey('folders'),
                  itemCount: folders.length,
                  itemBuilder: (_, i) {
                    final entry = folders[i];
                    final name = entry.key;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: ListTile(
                        minTileHeight: 78,
                        leading: SizedBox.square(
                          dimension: 54,
                          child: cover(entry.value.first),
                        ),
                        title: heading(name, size: 23),
                        subtitle: Text(
                          '${entry.value.length} 首歌曲',
                          style: const TextStyle(color: muted),
                        ),
                        trailing: const Icon(DeckIcons.chevron),
                        onTap: () => setState(() => folder = name),
                      ),
                    );
                  },
                ),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget nowPlaying(Track current, double width) {
    final controls = LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxHeight < 360) {
          return Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: AspectRatio(
                        aspectRatio: 1,
                        child: cover(current, radius: 14),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            heading(current.title, size: 22),
                            title(current.artist),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Progress(player, key: ValueKey(current.id)),
              transport(gap: 6, size: 52),
            ],
          );
        }
        final titleSize = (width * .028).clamp(24, 42).toDouble();
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, area) {
                    final side = math.min(
                      420.0,
                      math.min(area.maxWidth, area.maxHeight),
                    );
                    return Center(
                      child: SizedBox.square(
                        dimension: side,
                        child: AnimatedSwitcher(
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          child: cover(
                            current,
                            radius: 24,
                            key: ValueKey(current.id),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 6),
              heading(current.title, size: titleSize),
              Text(
                current.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 16),
              ),
              Progress(player, key: ValueKey(current.id)),
              transport(
                size: (bounds.maxHeight * .14).clamp(48, 68).toDouble(),
              ),
            ],
          ),
        );
      },
    );
    final side = Column(
      children: [
        Row(
          children: [
            Expanded(
              child: heading(
                player.lyrics.isEmpty ? '接下来播放' : '同步歌词',
                size: 20,
              ),
            ),
            queueButton(width < 650),
          ],
        ),
        Expanded(
          child: player.lyrics.isEmpty
              ? upcoming()
              : LyricsView(player, key: ValueKey(current.id)),
        ),
      ],
    );
    return CoverTint(
      art: player.cover(current.id),
      child: Padding(
        padding: EdgeInsets.fromLTRB(edge(width), 8, edge(width), 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 9, child: controls),
            SizedBox(width: (width * .05).clamp(24, 75).toDouble()),
            Expanded(
              flex: 11,
              child: ReliefPanel(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                child: side,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget upcoming() {
    final queue = player.queue;
    final upcoming = queue
        .skip(queue.indexWhere((track) => track.id == player.id) + 1)
        .toList();
    if (upcoming.isEmpty) return const Center(child: Text('暂无待播曲目'));
    return ListView.builder(
      itemCount: upcoming.length,
      itemBuilder: (_, i) =>
          trackRow(upcoming[i], () => player.select(upcoming[i])),
    );
  }

  Widget dock(Track track, double width) {
    final compact = width <= 760;
    final details = InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => navigate(Page.playing),
      child: Row(
        children: [
          SizedBox.square(dimension: compact ? 42 : 56, child: cover(track)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading(track.title, size: compact ? 17 : 22),
                Text(
                  track.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: muted, fontSize: 15),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final progress = Row(
      children: [
        ValueListenableBuilder(
          valueListenable: player.timing,
          builder: (_, _, _) => Text(
            formatTime(player.position),
            style: const TextStyle(
              color: muted,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Progress(player, compact: true, key: ValueKey(track.id)),
        ),
        if (!compact) ...[
          const SizedBox(width: 8),
          Text(
            formatTime(player.duration),
            style: const TextStyle(color: muted),
          ),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        edge(width),
        0,
        edge(width),
        compact ? 6 : 12,
      ),
      child: DecoratedBox(
        decoration: relief(18),
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 18,
              vertical: compact ? 3 : 10,
            ),
            child: Row(
              children: [
                if (compact)
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [details, progress],
                    ),
                  )
                else ...[
                  Expanded(flex: 3, child: details),
                  const SizedBox(width: 20),
                  Expanded(flex: 5, child: progress),
                ],
                SizedBox(width: compact ? 10 : 24),
                transport(gap: compact ? 3 : 14),
                SizedBox(width: compact ? 4 : 18),
                queueButton(compact),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget queuePanel(double width) {
    final queue = player.queue;
    return SizedBox(
      width: width,
      child: ReliefPanel(
        radius: 22,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Column(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (_) {
                drawerDrag = 0;
                if (!reduced) drawer.stop();
              },
              onHorizontalDragUpdate: (event) {
                final delta = event.delta.dx / width;
                drawerDrag += delta;
                if (!reduced) drawer.value -= delta;
              },
              onHorizontalDragEnd: (event) {
                final speed = (event.primaryVelocity ?? 0) / width;
                final remaining = reduced ? 1 - drawerDrag : drawer.value;
                setQueue(remaining - speed * .14 > .68, velocity: -speed);
              },
              onHorizontalDragCancel: () => setQueue(queueOpen),
              child: ListTile(
                leading: const Icon(DeckIcons.grip),
                contentPadding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                title: Row(
                  children: [
                    Flexible(child: heading('播放队列', size: 28)),
                    const SizedBox(width: 12),
                    Text(
                      '${queue.length} 首歌曲',
                      style: const TextStyle(color: muted, fontSize: 14),
                    ),
                  ],
                ),
                trailing: IconButton(
                  tooltip: '关闭播放队列',
                  onPressed: () => setQueue(false),
                  icon: const Icon(DeckIcons.close),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: queue.isEmpty
                  ? const Center(child: Text('暂无待播曲目'))
                  : ListView.builder(
                      itemCount: queue.length,
                      itemBuilder: (_, i) {
                        final track = queue[i];
                        return trackRow(
                          track,
                          () {
                            player.select(track);
                            navigate(Page.playing);
                            setQueue(false);
                          },
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '上移',
                                onPressed: i == 0
                                    ? null
                                    : () => player.reorder(i, i - 1),
                                icon: const Icon(DeckIcons.up),
                              ),
                              IconButton(
                                tooltip: '下移',
                                onPressed: i + 1 == queue.length
                                    ? null
                                    : () => player.reorder(i, i + 1),
                                icon: const Icon(DeckIcons.down),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget queueButton(bool compact) => compact
      ? IconButton(
          tooltip: '播放队列',
          onPressed: () => setQueue(true),
          icon: const Icon(DeckIcons.queue),
        )
      : OutlinedButton.icon(
          onPressed: () => setQueue(true),
          icon: const Icon(DeckIcons.queue),
          label: const Text('播放队列', style: TextStyle(fontSize: 17)),
        );

  Widget transport({double gap = 20, double size = 52}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      transportButton(DeckIcons.prev, '上一首', () => player.step(-1)),
      SizedBox(width: gap),
      transportButton(
        player.playing ? DeckIcons.pause : DeckIcons.play,
        player.playing ? '暂停' : '播放',
        player.toggle,
        size: size,
        primary: true,
      ),
      SizedBox(width: gap),
      transportButton(DeckIcons.next, '下一首', () => player.step(1)),
    ],
  );

  Widget transportButton(
    IconData icon,
    String label,
    VoidCallback activate, {
    double size = 48,
    bool primary = false,
  }) => IconButton(
    tooltip: label,
    onPressed: activate,
    style:
        IconButton.styleFrom(
          fixedSize: Size.square(size),
          foregroundColor: primary ? Colors.white : ink,
          padding: EdgeInsets.zero,
        ).copyWith(
          backgroundBuilder: (context, states, child) => DecoratedBox(
            decoration: relief(
              size,
              color: primary ? accent : surface,
              pressed: states.contains(WidgetState.pressed),
            ),
            child: child,
          ),
        ),
    icon: Icon(icon, size: size * .44),
  );

  Widget trackRow(Track track, VoidCallback onTap, {Widget? trailing}) =>
      ListTile(
        key: ValueKey(track.id),
        selected: track.id == player.id,
        selectedTileColor: highlight,
        minTileHeight: 62,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Colors.transparent),
        ),
        leading: SizedBox.square(
          dimension: 48,
          child: Stack(
            fit: StackFit.expand,
            children: [
              cover(track),
              if (track.id == player.id)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xb3182539),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    player.playing ? DeckIcons.waveform : DeckIcons.pause,
                    color: Colors.white,
                    size: 24,
                    semanticLabel: player.playing ? '正在播放' : '当前曲目，已暂停',
                  ),
                ),
            ],
          ),
        ),
        title: heading(track.title, size: 18),
        subtitle: Text(
          track.artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: muted),
        ),
        trailing:
            trailing ??
            Text(
              formatTime(track.duration),
              style: const TextStyle(color: muted),
            ),
        onTap: onTap,
      );

  Widget cover(Track track, {double radius = 8, Key? key}) => ClipRRect(
    key: key,
    borderRadius: BorderRadius.circular(radius),
    child: Artwork(player.cover(track.id)),
  );
}

Widget title(String text) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
Widget heading(String text, {double size = 24}) => Text(
  text,
  maxLines: 1,
  overflow: TextOverflow.ellipsis,
  style: TextStyle(
    color: ink,
    fontSize: size,
    fontWeight: FontWeight.w800,
    letterSpacing: -.6,
  ),
);

String formatTime(int ms) {
  final seconds = ms ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class Artwork extends StatelessWidget {
  const Artwork(this.bytes, {super.key});
  final Future<Uint8List?> bytes;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: bytes,
    builder: (context, snapshot) {
      final placeholder = Image.asset(
        defaultCover,
        fit: BoxFit.cover,
        excludeFromSemantics: true,
      );
      final data = snapshot.data;
      return SizedBox.expand(
        child: data == null
            ? placeholder
            : Image.memory(
                data,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => placeholder,
              ),
      );
    },
  );
}

class Progress extends StatefulWidget {
  const Progress(this.player, {this.compact = false, super.key});
  final Player player;
  final bool compact;

  @override
  State<Progress> createState() => _ProgressState();
}

class _ProgressState extends State<Progress> {
  Timer? timer;
  double? drag;

  @override
  void initState() {
    super.initState();
    widget.player.timing.addListener(_refresh);
    _refresh();
  }

  void _refresh() {
    if (!mounted) return;
    if (widget.player.playing) {
      timer ??= Timer.periodic(const Duration(milliseconds: 80), (_) {
        if (drag == null && !MediaQuery.disableAnimationsOf(context))
          setState(() {});
      });
    } else {
      timer?.cancel();
      timer = null;
    }
    setState(() {});
  }

  @override
  void dispose() {
    timer?.cancel();
    widget.player.timing.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final end = widget.player.duration;
    final maximum = math.max(1, end).toDouble();
    final value = (drag ?? widget.player.displayedPosition.toDouble()).clamp(
      0.0,
      maximum,
    );
    final slider = Slider(
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 1 : 10),
      value: value,
      max: maximum,
      label: formatTime(value.round()),
      semanticFormatterCallback: (value) => '播放进度 ${formatTime(value.round())}',
      onChanged: end <= 0 ? null : (value) => setState(() => drag = value),
      onChangeEnd: (value) {
        setState(() => drag = null);
        widget.player.seek(value.round());
      },
    );
    if (widget.compact) return SizedBox(height: 24, child: slider);
    return Row(
      children: [
        Text(formatTime(value.round())),
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: CustomPaint(
                    painter: PlaybackWave(
                      value / maximum,
                      widget.player.playing,
                    ),
                  ),
                ),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Colors.transparent,
                  inactiveTrackColor: Colors.transparent,
                  disabledActiveTrackColor: Colors.transparent,
                  disabledInactiveTrackColor: Colors.transparent,
                ),
                child: slider,
              ),
            ],
          ),
        ),
        Text(formatTime(end)),
      ],
    );
  }
}

class LyricsView extends StatefulWidget {
  const LyricsView(this.player, {super.key});
  final Player player;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  double rowHeight = 52;
  final scroll = ScrollController();
  int active = -2;
  double viewport = 0;

  @override
  void initState() {
    super.initState();
    widget.player.timing.addListener(_sync);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  void _sync() {
    final next = widget.player.activeLyric;
    if (!mounted || next == active) return;
    setState(() => active = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients || active != next) return;
      final offset = (next * rowHeight).clamp(
        0.0,
        scroll.position.maxScrollExtent,
      );
      if (MediaQuery.disableAnimationsOf(context)) {
        scroll.jumpTo(offset);
      } else {
        unawaited(
          scroll.animateTo(
            offset,
            duration: const Duration(milliseconds: 225),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });
  }

  @override
  void dispose() {
    widget.player.timing.removeListener(_sync);
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      viewport = constraints.maxHeight;
      rowHeight = (viewport * .135).clamp(48, 78).toDouble();
      final lyricSize = (MediaQuery.sizeOf(context).width * .025)
          .clamp(20, 36)
          .toDouble();
      final reduced = MediaQuery.disableAnimationsOf(context);
      return ListView.builder(
        controller: scroll,
        itemExtent: rowHeight,
        padding: EdgeInsets.only(
          top: 8,
          bottom: math.max(0, viewport - rowHeight - 8),
        ),
        itemCount: widget.player.lyrics.length,
        itemBuilder: (_, i) => Semantics(
          selected: i == active,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: AnimatedDefaultTextStyle(
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                style: TextStyle(
                  color: i == active ? accentInk : muted,
                  fontSize: lyricSize,
                  fontWeight: i == active ? FontWeight.w800 : FontWeight.w500,
                ),
                child: Text(
                  widget.player.lyrics[i].text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class PlaybackWave extends CustomPainter {
  const PlaybackWave(this.played, this.isPlaying);
  final double played;
  final bool isPlaying;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.height / 2;
    final path = Path()..moveTo(0, middle);
    final cycles = math.max(1, (size.width / 22).round());
    for (var i = 1; i <= cycles * 8; i++) {
      final phase = i / (cycles * 8);
      final height = isPlaying
          ? math.sin(phase * cycles * 2 * math.pi) * 2.5
          : 0.0;
      path.lineTo(size.width * phase, middle + height);
    }
    final brush = Paint()
      ..color = const Color(0xffa4a4ad)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, brush);
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(0, 0, size.width * played, size.height));
    brush.color = const Color(0xff0088ff);
    canvas.drawPath(path, brush);
    canvas.restore();
  }

  @override
  bool shouldRepaint(PlaybackWave oldDelegate) =>
      played != oldDelegate.played || isPlaying != oldDelegate.isPlaying;
}

class CoverTint extends StatefulWidget {
  const CoverTint({required this.art, required this.child, super.key});

  final Future<Uint8List?> art;
  final Widget child;

  @override
  State<CoverTint> createState() => _CoverTintState();
}

class _CoverTintState extends State<CoverTint> {
  static const fallback = Color(0xff8ebcf2);
  Color tint = fallback;

  @override
  void initState() {
    super.initState();
    unawaited(sample(widget.art));
  }

  @override
  void didUpdateWidget(CoverTint oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.art != widget.art) unawaited(sample(widget.art));
  }

  Future<void> sample(Future<Uint8List?> art) async {
    Color color = fallback;
    try {
      final bytes = await art;
      if (bytes != null && mounted && art == widget.art) {
        final codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: 12,
          targetHeight: 12,
        );
        try {
          final image = (await codec.getNextFrame()).image;
          try {
            final pixels = (await image.toByteData())!;
            final totals = [0, 0, 0];
            var totalWeight = 0;
            for (var i = 0; i < pixels.lengthInBytes; i += 4) {
              final r = pixels.getUint8(i);
              final g = pixels.getUint8(i + 1);
              final b = pixels.getUint8(i + 2);
              final peak = math.max<int>(r, math.max<int>(g, b));
              final low = math.min<int>(r, math.min<int>(g, b));
              final weight = peak - low + 12;
              totals[0] += r * weight;
              totals[1] += g * weight;
              totals[2] += b * weight;
              totalWeight += weight;
            }
            color = Color.fromARGB(
              255,
              (totals[0] / totalWeight).round(),
              (totals[1] / totalWeight).round(),
              (totals[2] / totalWeight).round(),
            );
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
      }
    } on Exception {
      // Use the original fallback tint if the cover is unreadable.
    }
    if (mounted && art == widget.art) setState(() => tint = color);
  }

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 220),
    decoration: BoxDecoration(
      gradient: RadialGradient(
        center: const Alignment(.98, .32),
        radius: .88,
        colors: [tint.withValues(alpha: .19), tint.withValues(alpha: 0)],
      ),
    ),
    child: widget.child,
  );
}

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'deck_icons.dart';
import 'kugou_page.dart';
import 'player.dart';
import 'relief_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Color(0xff1e2120),
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xff080a0c),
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
      scaffoldBackgroundColor: Colors.transparent,
      dividerColor: line,
      dialogTheme: const DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        constraints: BoxConstraints(minWidth: 280, maxWidth: 466),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
        ),
        titleTextStyle: TextStyle(
          color: ink,
          fontSize: 24,
          fontWeight: FontWeight.w800,
        ),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(16)),
        ),
      ),
      sliderTheme: const SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: Color(0xffc7c7cc),
        thumbColor: accentInk,
        trackHeight: 5,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: accent,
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
    home: const DecoratedBox(decoration: windowBackdrop, child: Deck()),
  );
}

enum Page { home, library, playing, search }

enum TrackAction { next, append, favorite, playlist, remove }

enum LibraryTab {
  folders('文件夹'),
  songs('全部歌曲'),
  artists('歌手'),
  saved('收藏与歌单');

  const LibraryTab(this.label);
  final String label;
}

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
  Page searchOrigin = Page.home;
  LibraryTab libraryTab = LibraryTab.folders;
  String? selectedGroup;
  final searchInput = TextEditingController();
  final searchFocus = FocusNode();
  final kugouNavigator = GlobalKey<NavigatorState>();
  bool kugouOpen = false;
  bool kugouVisible = false;
  bool get showingKugou => kugouVisible && page == Page.library;

  bool queueOpen = false;
  bool playingQueueTab = false;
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
      if (failed && !scanFailed && player.tracks.isEmpty) {
        page = Page.library;
        selectedGroup = null;
      }
      if (player.loading && player.tracks.isEmpty) {
        selectedGroup = null;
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
    searchInput.dispose();
    searchFocus.dispose();
    super.dispose();
  }

  void navigate(Page next, {LibraryTab? tab}) {
    if (queueOpen) setQueue(false);
    if (page == Page.search && next != Page.search) searchFocus.unfocus();
    setState(() {
      if (next == Page.playing && page != Page.playing) playbackOrigin = page;
      if (next == Page.search && page != Page.search) searchOrigin = page;
      if (next == Page.library && page == Page.library) kugouVisible = false;
      page = next;
      if (tab != null) {
        libraryTab = tab;
        selectedGroup = null;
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

  void openKugou() => setState(() {
    kugouOpen = true;
    kugouVisible = true;
  });

  void closeKugou() => setState(() {
    kugouOpen = false;
    kugouVisible = false;
  });

  Future<void> backFromKugou() async {
    final handled = await kugouNavigator.currentState?.maybePop() ?? false;
    if (mounted && showingKugou && !handled) closeKugou();
  }

  void back() {
    if (queueOpen) {
      setQueue(false);
    } else if (showingKugou) {
      unawaited(backFromKugou());
    } else if (page == Page.search) {
      searchFocus.unfocus();
      navigate(searchOrigin);
    } else if (page == Page.playing) {
      navigate(playbackOrigin);
    } else if (page == Page.library && selectedGroup != null) {
      setState(() => selectedGroup = null);
    } else if (page != Page.home) {
      navigate(Page.home);
    } else if (player.playing) {
      unawaited(player.send('background'));
    }
  }

  void playGroup(List<Track> group, Track track, {bool openLyrics = true}) {
    player.playGroup(group, track);
    if (!player.available) return;
    searchFocus.unfocus();
    if (openLyrics) navigate(Page.playing);
  }

  void openSearch() {
    navigate(Page.search);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && page == Page.search) searchFocus.requestFocus();
    });
  }

  void openSaved(String group) {
    navigate(Page.library, tab: LibraryTab.saved);
    setState(() => selectedGroup = group);
  }

  @override
  Widget build(BuildContext context) {
    final current = player.track;
    return PopScope(
      canPop: !queueOpen && page == Page.home && !player.playing,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) back();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: page != Page.search,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) {
              final wide = bounds.maxWidth >= 900;
              if (wide) return wideDeck(current, bounds.maxWidth);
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
                                Page.home => home(),
                                Page.library => library(),
                                Page.search => searchPage(),
                                Page.playing =>
                                  current == null
                                      ? libraryState('还没有可播放的歌曲')
                                      : nowPlaying(current, bounds.maxWidth),
                              },
                            ),
                          ),
                        ),
                        if (current != null &&
                            page != Page.search &&
                            (page != Page.playing || bounds.maxWidth <= 760))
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

  Widget wideDeck(Track? current, double width) {
    const railWidth = 110.0;
    final panelWidth = width - railWidth;
    final queueWidth = panelWidth * .40;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: railWidth, child: wideNavigation()),
        Expanded(
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ExcludeSemantics(
                  excluding: queueOpen,
                  child: IgnorePointer(
                    ignoring: queueOpen,
                    child: DecoratedBox(
                      decoration: carSurface,
                      child: Column(
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (!showingKugou)
                                  KeyedSubtree(
                                    key: ValueKey(page),
                                    child: switch (page) {
                                      Page.home => wideHome(current),
                                      Page.library => DeckPage(
                                        maxWidth: panelWidth,
                                        child: library(panelWidth: panelWidth),
                                      ),
                                      Page.search => DeckPage(
                                        maxWidth: panelWidth,
                                        child: searchPage(wide: true),
                                      ),
                                      Page.playing => widePlaying(current),
                                    },
                                  ),
                                if (kugouOpen)
                                  Offstage(
                                    offstage: !showingKugou,
                                    child: ExcludeFocus(
                                      excluding: !showingKugou,
                                      child: TickerMode(
                                        enabled: showingKugou,
                                        child: DeckPage(
                                          maxWidth: panelWidth,
                                          child: Navigator(
                                            key: kugouNavigator,
                                            requestFocus: false,
                                            onGenerateRoute: (_) =>
                                                MaterialPageRoute<void>(
                                                  builder: (_) => KugouPage(
                                                    onClose: closeKugou,
                                                  ),
                                                ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (page == Page.library &&
                              !showingKugou &&
                              current != null)
                            dock(current, panelWidth, wide: true),
                        ],
                      ),
                    ),
                  ),
                ),
                if (queueOpen || !drawer.isDismissed)
                  AnimatedBuilder(
                    animation: drawer,
                    child: queuePanel(queueWidth, openLyrics: false),
                    builder: (context, child) {
                      final amount = drawer.value.clamp(0.0, 1.0);
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          GestureDetector(
                            onTap: () => setQueue(false),
                            child: ColoredBox(
                              color: const Color(
                                0xff25202f,
                              ).withValues(alpha: amount * .19),
                            ),
                          ),
                          Align(
                            alignment: Alignment.centerRight,
                            child: Transform.translate(
                              offset: Offset(
                                reduced ? 0 : (1 - amount) * queueWidth,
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
            ),
          ),
        ),
      ],
    );
  }

  Widget wideNavigation() {
    final destinations = [
      (Page.home, '首页', Icons.home_rounded),
      (Page.library, '曲库', Icons.library_music_rounded),
      (Page.playing, '正在播放', Icons.equalizer_rounded),
      (Page.search, '搜索本地音乐', Icons.search_rounded),
    ];
    return DecoratedBox(
      key: const ValueKey('car-navigation'),
      decoration: const BoxDecoration(
        color: paper,
        border: Border(right: BorderSide(color: surfaceOutline)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          children: [
            const ExcludeSemantics(
              child: Icon(
                Icons.play_circle_fill_rounded,
                color: accent,
                size: 40,
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 14),
                itemCount: destinations.length,
                separatorBuilder: (_, _) => const SizedBox(height: 9),
                itemBuilder: (_, index) {
                  final (destination, label, icon) = destinations[index];
                  return IconButton(
                    key: ValueKey(('car-navigation', destination)),
                    tooltip: label,
                    isSelected: page == destination,
                    onPressed: destination == Page.search
                        ? openSearch
                        : () => navigate(destination),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(60, 56),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: Icon(icon, size: 29, color: ink),
                    selectedIcon: DecoratedBox(
                      decoration: BoxDecoration(
                        color: selected,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: SizedBox(
                        width: 62,
                        height: 48,
                        child: Icon(icon, color: accentInk, size: 29),
                      ),
                    ),
                  );
                },
              ),
            ),
            IconButton(
              key: const ValueKey('car-music-directory'),
              tooltip: '选择音乐目录',
              onPressed: () => player.send('pick'),
              icon: const Icon(DeckIcons.usb, size: 29),
            ),
          ],
        ),
      ),
    );
  }

  Widget wideHome(Track? current) {
    if (player.tracks.isEmpty) {
      return player.loading ? scanningLibrary() : emptyLibrary();
    }
    final folders = <String, int>{};
    for (final track in player.tracks) {
      folders.update(track.folder, (count) => count + 1, ifAbsent: () => 1);
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        final artSize = (bounds.maxHeight * .35).clamp(110.0, 262.0).toDouble();
        return ListView(
          key: const PageStorageKey('car-home'),
          padding: const EdgeInsets.fromLTRB(32, 22, 32, 24),
          children: [
            Row(
              children: [
                Expanded(child: heading('首页', size: 38)),
                if (player.available && player.source.isNotEmpty)
                  const Text('U 盘已连接', style: TextStyle(color: muted)),
              ],
            ),
            if (player.loading || player.error != null) scanStatus(),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      heading('继续播放', size: 28),
                      const SizedBox(height: 18),
                      if (current == null)
                        const DeckStatus(message: '从曲库选择一首歌')
                      else ...[
                        Row(
                          children: [
                            Flexible(
                              child: SizedBox.square(
                                dimension: artSize,
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(18),
                                  onTap: () => navigate(Page.playing),
                                  child: cover(current, radius: 18),
                                ),
                              ),
                            ),
                            const SizedBox(width: 22),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  heading(current.title, size: 30),
                                  if (current.artist.isNotEmpty)
                                    Text(
                                      current.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: muted,
                                        fontSize: 19,
                                      ),
                                    ),
                                  const SizedBox(height: 15),
                                  carPlayButton(size: 66),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Progress(
                          player,
                          key: ValueKey(current.id),
                          straight: true,
                        ),
                        carTransport(home: true),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 42),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: heading('我的文件夹', size: 28)),
                          TextButton.icon(
                            onPressed: () =>
                                navigate(Page.library, tab: LibraryTab.folders),
                            iconAlignment: IconAlignment.end,
                            icon: const Icon(DeckIcons.chevron, size: 17),
                            label: const Text('查看全部'),
                          ),
                        ],
                      ),
                      for (final entry in folders.entries.take(3)) ...[
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: libraryGroupIcon(DeckIcons.folder),
                          title: heading(entry.key, size: 22),
                          subtitle: Text(
                            '${entry.value} 首歌曲',
                            style: const TextStyle(color: muted),
                          ),
                          trailing: const Icon(DeckIcons.chevron),
                          onTap: () {
                            navigate(Page.library, tab: LibraryTab.folders);
                            setState(() => selectedGroup = entry.key);
                          },
                        ),
                        const Divider(height: 1),
                      ],
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: homeShortcuts(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget widePlaying(Track? current) {
    if (current == null) {
      return Center(
        child: DeckStatus(
          message: '还没有可播放的歌曲',
          action: OutlinedButton.icon(
            onPressed: () => navigate(Page.library, tab: LibraryTab.folders),
            icon: const Icon(DeckIcons.folder),
            label: const Text('浏览曲库'),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 8, 32, 14),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FilledButton.tonal(
                onPressed: () => setState(() => playingQueueTab = false),
                style: FilledButton.styleFrom(
                  backgroundColor: playingQueueTab ? paper : selected,
                  foregroundColor: ink,
                ),
                child: const Text('正在播放'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: () => setState(() => playingQueueTab = true),
                style: FilledButton.styleFrom(
                  backgroundColor: playingQueueTab ? selected : paper,
                  foregroundColor: ink,
                ),
                child: const Text('播放队列'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 11,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      heading(current.title, size: 28),
                      Text(current.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 18)),
                      const SizedBox(height: 12),
                      const SizedBox(width: 48, child: Divider(color: muted)),
                      Expanded(
                        child: playingQueueTab
                            ? upcoming()
                            : player.lyrics.isNotEmpty
                                ? LyricsView(player, key: ValueKey(current.id), car: true)
                                : const Center(child: Text('暂无歌词', style: TextStyle(color: muted))),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 32),
                Expanded(
                  flex: 9,
                  child: LayoutBuilder(
                    builder: (context, area) {
                      final size = math.min(area.maxWidth, area.maxHeight) * .86;
                      return Center(
                        child: Transform.rotate(
                          angle: .10,
                          child: Container(
                            width: size,
                            height: size,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              boxShadow: [
                                BoxShadow(color: ink.withValues(alpha: .20),
                                    blurRadius: 32, offset: const Offset(0, 16)),
                              ],
                            ),
                            child: cover(current, radius: 22, key: ValueKey(current.id)),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            key: const ValueKey('car-full-controls'),
            children: [
              Expanded(child: Progress(player, key: ValueKey(current.id), straight: true, capsule: true)),
              const SizedBox(width: 12),
              playbackModeButton(),
              const SizedBox(width: 8),
              DecoratedBox(
                decoration: BoxDecoration(color: paper, borderRadius: BorderRadius.circular(24)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(tooltip: '上一首', onPressed: player.available ? () => player.step(-1) : null, icon: const Icon(DeckIcons.prev)),
                    carPlayButton(size: 54),
                    IconButton(tooltip: '下一首', onPressed: player.available ? () => player.step(1) : null, icon: const Icon(DeckIcons.next)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              queueButton(true),
            ],
          ),
        ],
      ),
    );
  }

  Widget carPlayButton({required double size}) => IconButton(
    tooltip: player.playing ? '暂停' : '播放',
    onPressed: player.available ? player.toggle : null,
    style: IconButton.styleFrom(
      fixedSize: Size.square(size),
      backgroundColor: accent,
      foregroundColor: Colors.white,
      disabledBackgroundColor: selected,
      disabledForegroundColor: muted,
    ),
    icon: Icon(
      player.playing ? DeckIcons.pause : DeckIcons.play,
      size: size * .42,
    ),
  );

  Widget carTransport({bool home = false}) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      if (!home) playbackModeButton(),
      IconButton(
        tooltip: '上一首',
        onPressed: player.available ? () => player.step(-1) : null,
        icon: const Icon(DeckIcons.prev, size: 28),
      ),
      if (!home) carPlayButton(size: 68) else queueButton(true),
      IconButton(
        tooltip: '下一首',
        onPressed: player.available ? () => player.step(1) : null,
        icon: const Icon(DeckIcons.next, size: 28),
      ),
      if (!home) queueButton(true),
    ],
  );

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
                  fontSize: (width * .018).clamp(15, 21).toDouble(),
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
      Page.library => selectedGroup ?? '曲库',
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
    final navigation = tabs(
      items: const {Page.home: '首页', Page.library: '曲库', Page.playing: '正在播放'},
      value: page == Page.search ? searchOrigin : page,
      onSelected: navigate,
      width: width,
    );
    final pick = OutlinedButton.icon(
      onPressed: () => player.send('pick'),
      icon: const Icon(DeckIcons.usb, size: 22),
      label: const Text('选择音乐目录', style: TextStyle(fontSize: 17)),
    );
    final search = IconButton(
      tooltip: '搜索本地音乐',
      onPressed: openSearch,
      icon: const Icon(Icons.search_rounded),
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
                search,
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
                  if (page == Page.playing) returnButton,
                  navigation,
                  const Spacer(),
                  search,
                  pick,
                ],
              ),
            ),
    );
  }

  Widget home() {
    final width = MediaQuery.sizeOf(context).width;
    final samples = <String>{};
    for (final track in player.tracks) {
      samples.add(track.folder);
      if (samples.length == 3) break;
    }
    return ListView(
      key: const PageStorageKey('home-folders'),
      padding: EdgeInsets.symmetric(horizontal: edge(width), vertical: 12),
      children: [
        if (player.loading && player.tracks.isNotEmpty || player.error != null)
          scanStatus(),
        if (player.tracks.isNotEmpty)
          Wrap(spacing: 8, runSpacing: 4, children: homeShortcuts()),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(child: heading('我的文件夹')),
            TextButton.icon(
              onPressed: () => navigate(Page.library, tab: LibraryTab.folders),
              label: const Text('查看全部'),
              icon: const Icon(DeckIcons.chevron, size: 18),
              iconAlignment: IconAlignment.end,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (samples.isEmpty)
          player.loading ? scanningLibrary() : emptyLibrary()
        else
          ReliefPanel(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                for (final (index, name) in samples.indexed) ...[
                  if (index > 0) deckListDivider(context, index),
                  ListTile(
                    minTileHeight: 64,
                    leading: const Icon(DeckIcons.folder, color: accentInk),
                    title: heading(name, size: 21),
                    trailing: const Icon(DeckIcons.chevron),
                    onTap: () => setState(() {
                      libraryTab = LibraryTab.folders;
                      selectedGroup = name;
                      page = Page.library;
                    }),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  List<Widget> homeShortcuts() {
    final shortcuts = [
      ('我的收藏', Icons.favorite_border_rounded, () => openSaved('favorites')),
      ('最近播放', Icons.history_rounded, () => openSaved('recent')),
      (
        '我的歌单',
        Icons.playlist_play_rounded,
        () => navigate(Page.library, tab: LibraryTab.saved),
      ),
    ];
    return [
      for (final (label, icon, open) in shortcuts)
        OutlinedButton.icon(
          onPressed: open,
          icon: Icon(icon),
          label: Text(label),
        ),
    ];
  }

  Widget libraryState(
    String label, {
    String? description,
    String? error,
    bool retry = false,
  }) => Align(
    alignment: Alignment.center,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: ReliefPanel(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(
                error == null ? DeckIcons.folder : DeckIcons.warning,
                color: accentOutline,
                size: 36,
              ),
              const SizedBox(height: 10),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: ink,
                  fontSize: 27,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if ((error ?? description) case final String message)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: muted, fontSize: 17),
                  ),
                ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: () =>
                        player.send(retry || error != null ? 'scan' : 'pick'),
                    child: Text(
                      error != null
                          ? player.source.isNotEmpty && !player.available
                                ? '重新扫描'
                                : '重试'
                          : retry
                          ? '重新扫描'
                          : '选择音乐目录',
                    ),
                  ),
                  if (retry || error != null)
                    OutlinedButton(
                      onPressed: () => player.send('pick'),
                      child: const Text('重新选择目录'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget scanningLibrary() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          heading('正在扫描音乐目录', size: 25),
          const SizedBox(height: 8),
          Text(
            player.scanSource.isEmpty
                ? '已找到 ${player.scanned} 首'
                : '${player.scanSource} · 已找到 ${player.scanned} 首',
            style: const TextStyle(color: muted, fontSize: 17),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => player.send('cancelScan'),
            child: const Text('取消扫描'),
          ),
        ],
      ),
    ),
  );

  Widget emptyLibrary() {
    final error = player.error;
    if (error != null) {
      return libraryState(
        player.source.isNotEmpty && !player.available ? '音乐目录已断开' : '无法读取音乐目录',
        error: error,
      );
    }
    if (player.scanCancelled) return libraryState('已取消扫描', retry: true);
    return player.source.isEmpty
        ? libraryState('选择音乐目录', description: '插入 U 盘，授权音乐文件夹后即可浏览曲库。')
        : libraryState(
            '此目录没有可播放歌曲',
            description: '确认「${player.source}」中已有音乐文件，再重新扫描或选择其他目录。',
            retry: true,
          );
  }

  Widget refreshLibraryButton() =>
      player.loading || player.error != null || player.source.isEmpty
      ? const SizedBox.shrink()
      : IconButton(
          tooltip: '刷新曲库',
          onPressed: () => player.send('scan'),
          icon: const Icon(Icons.refresh_rounded, size: 22),
        );

  Widget scanStatus() => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      liveRegion: true,
      child: ReliefPanel(
        radius: 12,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(
              player.loading ? Icons.sync_rounded : DeckIcons.warning,
              color: accentInk,
              size: 21,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                player.loading
                    ? '正在扫描${player.scanSource.isEmpty ? '' : '「${player.scanSource}」'} · 已找到 ${player.scanned} 首'
                    : player.error ?? '',
                style: const TextStyle(color: ink, fontSize: 16),
              ),
            ),
            TextButton.icon(
              onPressed: () =>
                  player.send(player.loading ? 'cancelScan' : 'scan'),
              icon: Icon(
                player.loading ? Icons.close : Icons.refresh_rounded,
                size: 18,
              ),
              label: Text(player.loading ? '取消扫描' : '刷新曲库'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget searchPage({bool wide = false}) {
    final results = player.search(searchInput.text);
    final hasQuery = searchInput.text.trim().isNotEmpty;
    return LayoutBuilder(
      builder: (context, bounds) => Padding(
        padding: EdgeInsets.fromLTRB(
          wide ? 0 : 16,
          wide ? 0 : 8,
          wide ? 0 : 16,
          math.min(
            math.max(wide ? 0 : 12, MediaQuery.viewInsetsOf(context).bottom),
            math.max(0, bounds.maxHeight - 94),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide && MediaQuery.viewInsetsOf(context).bottom == 0) ...[
              deckSectionHeading('搜索曲库', Icons.search_rounded),
              const SizedBox(height: 14),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: wide ? bounds.maxWidth : 680,
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '关闭搜索',
                      onPressed: back,
                      icon: const Icon(DeckIcons.back),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: searchInput,
                        focusNode: searchFocus,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => searchFocus.unfocus(),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          labelText: '搜索本地音乐',
                          hintText: '歌名、歌手、文件或拼音',
                          filled: true,
                          fillColor: surface,
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: !hasQuery
                              ? null
                              : IconButton(
                                  tooltip: '清除搜索',
                                  onPressed: () => setState(searchInput.clear),
                                  icon: const Icon(Icons.close),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            if (wide &&
                hasQuery &&
                results.isNotEmpty &&
                MediaQuery.viewInsetsOf(context).bottom <
                    bounds.maxHeight - 180)
              Padding(
                padding: const EdgeInsets.only(bottom: 8, left: 12),
                child: Text(
                  '找到 ${results.length} 首歌曲',
                  style: const TextStyle(color: muted, fontSize: 16),
                ),
              ),
            Expanded(
              child: ReliefPanel(
                flat: wide,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: !hasQuery || results.isEmpty
                    ? Center(
                        child: DeckStatus(
                          message: hasQuery
                              ? '没有找到符合条件的歌曲。试试歌名、歌手、文件或拼音。'
                              : '输入歌名、歌手、文件或拼音来查找歌曲。',
                        ),
                      )
                    : ListView.separated(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: results.length,
                        separatorBuilder: deckListDivider,
                        itemBuilder: (_, i) => trackRow(
                          results[i],
                          () => playGroup(results, results[i]),
                          columns: wide,
                          showFolder: wide,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget wideLibraryHeader(double width, {bool showSource = true}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(child: deckSectionHeading('曲库', DeckIcons.playCircle)),
          if (showSource && player.source.isNotEmpty) ...[
            const Icon(DeckIcons.usb, color: muted, size: 20),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: Text(
                player.source,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: const TextStyle(color: muted, fontSize: 16),
              ),
            ),
            refreshLibraryButton(),
          ],
        ],
      ),
      const SizedBox(height: 10),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: tabs(
          items: {for (final tab in LibraryTab.values) tab: tab.label},
          value: libraryTab,
          width: math.min(width, 1160),
          onSelected: (tab) => navigate(Page.library, tab: tab),
        ),
      ),
      const SizedBox(height: 10),
    ],
  );

  Widget savedPage(double? panelWidth) {
    final selection = selectedGroup;
    final playlist = player.playlists
        .where((item) => item.id == selection)
        .firstOrNull;
    final songs = switch (selection) {
      'favorites' => player.favorites,
      'recent' => player.recent,
      _ => playlist == null ? <Track>[] : player.tracksFor(playlist.ids),
    };
    final title = switch (selection) {
      'favorites' => '我的收藏',
      'recent' => '最近播放',
      _ => playlist?.name ?? '收藏与歌单',
    };
    final missing = playlist == null ? 0 : playlist.ids.length - songs.length;
    final width = panelWidth ?? MediaQuery.sizeOf(context).width;
    return Padding(
      padding: panelWidth != null
          ? EdgeInsets.zero
          : EdgeInsets.fromLTRB(edge(width), 8, edge(width), 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (panelWidth != null && selection == null)
            wideLibraryHeader(width)
          else if (panelWidth == null && selection == null)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: tabs(
                items: {for (final tab in LibraryTab.values) tab: tab.label},
                value: libraryTab,
                width: width,
                onSelected: (tab) => navigate(Page.library, tab: tab),
              ),
            ),
          Row(
            children: [
              if (selection != null)
                IconButton(
                  tooltip: '返回收藏与歌单',
                  onPressed: back,
                  icon: const Icon(DeckIcons.back),
                ),
              Expanded(child: heading(title, size: 25)),
              if (selection == null) ...[
                OutlinedButton.icon(
                  onPressed: panelWidth == null
                      ? () => Navigator.of(context).push<void>(
                          MaterialPageRoute(builder: (_) => const KugouPage()),
                        )
                      : openKugou,
                  icon: const Icon(DeckIcons.queue),
                  label: const Text('我的酷狗歌单'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: newPlaylist,
                  icon: const Icon(Icons.add),
                  label: const Text('新建歌单'),
                ),
              ] else ...[
                if (songs.isNotEmpty)
                  TextButton(
                    onPressed: () => playGroup(songs, songs.first),
                    child: const Text('全部播放'),
                  ),
                if (playlist != null)
                  PopupMenuButton<String>(
                    tooltip: '歌单操作',
                    onSelected: (action) => managePlaylist(playlist, action),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'rename', child: Text('重命名')),
                      PopupMenuItem(value: 'delete', child: Text('删除歌单')),
                    ],
                  )
                else if (selection == 'recent' && songs.isNotEmpty)
                  IconButton(
                    tooltip: '清空最近播放',
                    onPressed: clearHistory,
                    icon: const Icon(Icons.delete_outline),
                  ),
              ],
            ],
          ),
          if (missing > 0)
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 6),
              child: Text('$missing 首歌曲当前不可用，歌单会保留这些条目。'),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: ReliefPanel(
              flat: panelWidth != null,
              radius: 18,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: selection == null
                  ? ListView(
                      shrinkWrap: panelWidth != null,
                      children: [
                        ListTile(
                          minTileHeight: 64,
                          leading: libraryGroupIcon(
                            Icons.favorite_border_rounded,
                          ),
                          title: const Text('我的收藏'),
                          trailing: Text('${player.favorites.length} 首'),
                          onTap: () => openSaved('favorites'),
                        ),
                        ListTile(
                          minTileHeight: 64,
                          leading: libraryGroupIcon(Icons.history_rounded),
                          title: const Text('最近播放'),
                          trailing: Text('${player.recent.length} 首'),
                          onTap: () => openSaved('recent'),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                          child: heading('本地歌单', size: 18),
                        ),
                        if (player.playlists.isEmpty)
                          const ListTile(
                            title: Text('还没有本地歌单'),
                            subtitle: Text('点「新建歌单」，或从曲目菜单添加歌曲。'),
                          ),
                        for (final item in player.playlists)
                          ListTile(
                            minTileHeight: 64,
                            leading: libraryGroupIcon(
                              Icons.playlist_play_rounded,
                            ),
                            title: heading(item.name, size: 20),
                            trailing: Text('${item.ids.length} 首'),
                            onTap: () => openSaved(item.id),
                          ),
                      ],
                    )
                  : songs.isEmpty
                  ? const Center(child: Text('这里暂时没有可播放的歌曲'))
                  : ListView.separated(
                      key: ValueKey(selection),
                      separatorBuilder: deckListDivider,
                      itemCount: songs.length,
                      itemBuilder: (_, i) {
                        final song = songs[i];
                        return trackRow(
                          song,
                          () => playGroup(songs, song),
                          columns: panelWidth != null,
                          trailing: playlist == null
                              ? null
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: '在歌单中上移',
                                      onPressed: i == 0
                                          ? null
                                          : () => player.movePlaylistTrack(
                                              playlist,
                                              song,
                                              songs[i - 1],
                                            ),
                                      icon: const Icon(DeckIcons.up),
                                    ),
                                    IconButton(
                                      tooltip: '在歌单中下移',
                                      onPressed: i + 1 == songs.length
                                          ? null
                                          : () => player.movePlaylistTrack(
                                              playlist,
                                              song,
                                              songs[i + 1],
                                            ),
                                      icon: const Icon(DeckIcons.down),
                                    ),
                                    trackMenu(song, playlist: playlist),
                                  ],
                                ),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<String?> playlistName(String title, {String initial = ''}) {
    var name = initial;
    final form = GlobalKey<FormState>();
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Form(
          key: form,
          child: TextFormField(
            autofocus: true,
            initialValue: initial,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: '歌单名称',
              border: OutlineInputBorder(),
            ),
            style: const TextStyle(fontSize: 20),
            onChanged: (text) => name = text.trim(),
            validator: (text) => (text ?? '').trim().isEmpty ? '请输入歌单名称' : null,
            onFieldSubmitted: (_) {
              if (form.currentState!.validate()) Navigator.pop(context, name);
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, name);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> newPlaylist([Track? first]) async {
    final name = await playlistName('新建歌单');
    if (mounted && name != null) player.createPlaylist(name, first);
  }

  Future<bool> confirm(String title, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> managePlaylist(LocalPlaylist playlist, String action) async {
    if (action == 'rename') {
      final name = await playlistName('重命名歌单', initial: playlist.name);
      if (mounted && name != null) player.renamePlaylist(playlist, name);
    } else if (await confirm('删除「${playlist.name}」？', '删除') && mounted) {
      player.deletePlaylist(playlist);
      setState(() => selectedGroup = null);
    }
  }

  Future<void> clearUpcoming() async {
    if (await confirm('清空待播歌曲？', '清空') && mounted) {
      player.clearUpcoming();
    }
  }

  Future<void> clearHistory() async {
    if (await confirm('清空最近播放记录？', '清空') && mounted) player.clearRecent();
  }

  Future<void> pickPlaylist(Track track) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('加入歌单'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'new'),
            child: const Text('新建歌单'),
          ),
          for (final playlist in player.playlists)
            SimpleDialogOption(
              onPressed: playlist.ids.contains(track.id)
                  ? null
                  : () => Navigator.pop(context, playlist.id),
              child: Text(
                playlist.ids.contains(track.id)
                    ? '${playlist.name}（已加入）'
                    : playlist.name,
              ),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'new') {
      await newPlaylist(track);
    } else if (player.playlists.where((item) => item.id == choice).firstOrNull
        case final playlist?) {
      player.addToPlaylist(playlist, track);
    }
  }

  Widget trackMenu(
    Track track, {
    LocalPlaylist? playlist,
    bool queue = false,
  }) => PopupMenuButton<TrackAction>(
    tooltip: '曲目操作',
    icon: const Icon(Icons.more_horiz),
    onSelected: (action) {
      switch (action) {
        case TrackAction.next:
          player.enqueue(track, next: true);
        case TrackAction.append:
          player.enqueue(track);
        case TrackAction.favorite:
          player.toggleFavorite(track);
        case TrackAction.playlist:
          pickPlaylist(track);
        case TrackAction.remove:
          if (queue) {
            player.removeFromQueue(track);
          } else if (playlist != null) {
            player.removeFromPlaylist(playlist, track);
          }
      }
    },
    itemBuilder: (_) => [
      if (track.id != player.id) ...[
        const PopupMenuItem(value: TrackAction.next, child: Text('下一首播放')),
        const PopupMenuItem(value: TrackAction.append, child: Text('加入队尾')),
      ],
      PopupMenuItem(
        value: TrackAction.favorite,
        child: Text(player.isFavorite(track) ? '取消收藏' : '收藏歌曲'),
      ),
      const PopupMenuItem(value: TrackAction.playlist, child: Text('加入歌单')),
      if (playlist != null || queue && track.id != player.id)
        PopupMenuItem(
          value: TrackAction.remove,
          child: Text(queue ? '移出队列' : '移出歌单'),
        ),
    ],
  );

  Widget playbackModeButton({bool labeled = false}) => PopupMenuButton<String>(
    tooltip: player.shuffle
        ? '播放模式 · 随机 · ${player.repeat.label}'
        : '播放模式 · ${player.repeat.label}',
    icon: labeled
        ? null
        : Icon(
            player.shuffle
                ? Icons.shuffle_rounded
                : player.repeat == RepeatMode.one
                ? Icons.repeat_one_rounded
                : player.repeat == RepeatMode.all
                ? Icons.repeat_rounded
                : Icons.format_list_numbered_rounded,
            color: player.shuffle || player.repeat != RepeatMode.off
                ? accentInk
                : muted,
          ),
    child: labeled
        ? Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  player.shuffle ? Icons.shuffle_rounded : Icons.repeat_rounded,
                  size: 21,
                  color: accentInk,
                ),
                const SizedBox(width: 6),
                Text(player.shuffle ? '随机播放' : player.repeat.label),
                const Icon(Icons.arrow_drop_down_rounded, size: 20),
              ],
            ),
          )
        : null,
    onSelected: (mode) {
      if (mode == 'shuffle') {
        player.toggleShuffle();
      } else {
        player.setRepeat(RepeatMode.values.byName(mode));
      }
    },
    itemBuilder: (_) => [
      CheckedPopupMenuItem(
        value: 'shuffle',
        checked: player.shuffle,
        child: const Text('随机播放'),
      ),
      const PopupMenuDivider(),
      for (final mode in RepeatMode.values)
        CheckedPopupMenuItem(
          value: mode.name,
          checked: player.repeat == mode,
          child: Text(mode.label),
        ),
    ],
  );

  Widget library({double? panelWidth}) {
    if (libraryTab == LibraryTab.saved) return savedPage(panelWidth);
    if (panelWidth != null && page == Page.home) {
      if (player.loading && player.tracks.isEmpty) return scanningLibrary();
      if (player.tracks.isEmpty) return emptyLibrary();
    }
    final byArtist = libraryTab == LibraryTab.artists;
    final groupName = selectedGroup;
    final groups = <String, List<Track>>{};
    if (libraryTab != LibraryTab.songs) {
      for (final track in player.tracks) {
        final artist = track.artist.trim();
        final name = byArtist
            ? (artist.isEmpty ? '未知歌手' : artist)
            : track.folder;
        (groups[name] ??= []).add(track);
      }
    }
    final group = groupName == null ? player.tracks : groups[groupName] ?? [];
    final entries = groups.entries.toList();
    if (byArtist) {
      entries.sort((a, b) => naturalCompare(a.key, b.key));
    }
    final width = panelWidth ?? MediaQuery.sizeOf(context).width;
    final compact = MediaQuery.sizeOf(context).height <= 450;
    final libraryTabs = tabs(
      items: {for (final tab in LibraryTab.values) tab: tab.label},
      value: libraryTab,
      width: width,
      onSelected: (tab) => setState(() {
        libraryTab = tab;
        selectedGroup = null;
      }),
    );
    return Padding(
      padding: panelWidth != null
          ? EdgeInsets.zero
          : EdgeInsets.fromLTRB(edge(width), 8, edge(width), 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (panelWidth != null && groupName == null)
            wideLibraryHeader(width)
          else if (panelWidth == null && groupName == null && compact)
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
                refreshLibraryButton(),
              ],
            )
          else if (panelWidth == null && groupName == null) ...[
            Row(
              children: [
                Flexible(child: deckSectionHeading('曲库', DeckIcons.playCircle)),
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
                refreshLibraryButton(),
              ],
            ),
            const SizedBox(height: 9),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: libraryTabs,
            ),
          ] else if (groupName != null) ...[
            if (!compact && panelWidth == null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: back,
                  icon: const Icon(DeckIcons.back),
                  style: TextButton.styleFrom(foregroundColor: ink),
                  label: Text(libraryTab.label),
                ),
              ),
            Row(
              children: [
                if (compact || panelWidth != null)
                  IconButton(
                    tooltip: '返回${libraryTab.label}',
                    onPressed: back,
                    icon: const Icon(DeckIcons.back),
                  )
                else if (group.isNotEmpty && panelWidth == null)
                  SizedBox.square(dimension: 72, child: cover(group.first)),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      heading(groupName, size: compact ? 21 : 30),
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
                      : () => playGroup(
                          group,
                          group.first,
                          openLyrics: panelWidth == null,
                        ),
                  icon: const Icon(DeckIcons.play),
                  label: const Text('全部播放'),
                ),
              ],
            ),
          ],
          SizedBox(height: compact ? 5 : 13),
          if (player.tracks.isNotEmpty &&
              (player.loading || player.error != null))
            scanStatus(),
          Flexible(
            fit: panelWidth == null ? FlexFit.tight : FlexFit.loose,
            child: ReliefPanel(
              flat: panelWidth != null,
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: panelWidth == null ? 0 : 4,
              ),
              child: switch ((player.loading, player.error, group.isEmpty)) {
                (true, _, true) when player.tracks.isEmpty => scanningLibrary(),
                (_, _, true) when groupName != null => const Center(
                  child: Text('这里暂时没有歌曲'),
                ),
                (_, _, true) => emptyLibrary(),
                _ when libraryTab == LibraryTab.songs || groupName != null =>
                  ListView.separated(
                    shrinkWrap: panelWidth != null,
                    separatorBuilder: deckListDivider,
                    key: PageStorageKey((libraryTab, groupName)),
                    itemCount: group.length,
                    itemBuilder: (_, i) => trackRow(
                      group[i],
                      () => playGroup(
                        group,
                        group[i],
                        openLyrics: panelWidth == null,
                      ),
                      columns: panelWidth != null,
                      showFolder: panelWidth != null && groupName == null,
                    ),
                  ),
                _ => ListView.separated(
                  shrinkWrap: panelWidth != null,
                  key: PageStorageKey(libraryTab),
                  separatorBuilder: deckListDivider,
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final entry = entries[i];
                    final name = entry.key;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: ListTile(
                        minTileHeight: 70,
                        leading: panelWidth == null
                            ? SizedBox.square(
                                dimension: 54,
                                child: cover(entry.value.first),
                              )
                            : libraryGroupIcon(
                                byArtist ? DeckIcons.artist : DeckIcons.folder,
                              ),
                        title: heading(name, size: 20),
                        subtitle: Text(
                          '${entry.value.length} 首歌曲',
                          style: const TextStyle(color: muted),
                        ),
                        trailing: const Icon(DeckIcons.chevron),
                        onTap: () => setState(() => selectedGroup = entry.key),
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
    if (width <= 760) {
      return player.lyrics.isEmpty
          ? const Center(child: Text('暂无歌词'))
          : LyricsView(player, key: ValueKey(current.id));
    }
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

  Widget upcoming({bool shrinkWrap = false}) {
    final queue = player.queue;
    final upcoming = queue
        .skip(queue.indexWhere((track) => track.id == player.id) + 1)
        .toList();
    if (upcoming.isEmpty) {
      if (!shrinkWrap) return const Center(child: Text('暂无待播曲目'));
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Center(heightFactor: 1, child: Text('暂无待播曲目')),
      );
    }
    return ListView.builder(
      shrinkWrap: shrinkWrap,
      itemCount: upcoming.length,
      itemBuilder: (_, i) =>
          trackRow(upcoming[i], () => player.select(upcoming[i])),
    );
  }

  Widget dock(Track track, double width, {bool wide = false}) {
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
        wide ? 0 : edge(width),
        0,
        wide ? 0 : edge(width),
        wide ? 0 : (compact ? 6 : 12),
      ),
      child: DecoratedBox(
        decoration: wide
            ? const BoxDecoration(
                color: paper,
                border: Border(top: BorderSide(color: surfaceOutline)),
              )
            : relief(18),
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
                if (wide) playbackModeButton(),
                queueButton(compact || wide),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget queuePanel(double width, {bool openLyrics = true}) {
    final queue = player.queue;
    final current = queue.indexWhere((track) => track.id == player.id);
    final upcomingCount = math.max(0, queue.length - current - 1);
    return SizedBox(
      width: width,
      child: ReliefPanel(
        radius: openLyrics ? 22 : 0,
        raised: openLyrics,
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
                      '待播 $upcomingCount 首',
                      style: const TextStyle(color: muted, fontSize: 14),
                    ),
                  ],
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    playbackModeButton(),
                    if (upcomingCount > 0)
                      IconButton(
                        tooltip: '清空待播',
                        onPressed: clearUpcoming,
                        icon: const Icon(Icons.playlist_remove_rounded),
                      ),
                    IconButton(
                      tooltip: '关闭播放队列',
                      onPressed: () => setQueue(false),
                      icon: const Icon(DeckIcons.close),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: queue.isEmpty
                  ? const Center(child: Text('播放队列为空'))
                  : ListView.builder(
                      itemCount: queue.length,
                      itemBuilder: (_, i) {
                        final track = queue[i];
                        final section = i == current
                            ? '当前曲目'
                            : i == current + 1
                            ? '接下来播放'
                            : i == 0
                            ? '之前曲目'
                            : null;
                        final row = trackRow(
                          track,
                          () {
                            player.select(track);
                            if (!player.available) return;
                            if (openLyrics) {
                              navigate(Page.playing);
                            } else {
                              setQueue(false);
                            }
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
                              trackMenu(track, queue: true),
                            ],
                          ),
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (section != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  12,
                                  16,
                                  4,
                                ),
                                child: Text(
                                  section,
                                  style: const TextStyle(
                                    color: muted,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            row,
                            if (i + 1 == queue.length && upcomingCount == 0)
                              const Padding(
                                padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
                                child: Text(
                                  '暂无待播曲目',
                                  style: TextStyle(color: muted),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
            if (!openLyrics && upcomingCount > 0) ...[
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 8, 8),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: clearUpcoming,
                    icon: const Icon(Icons.playlist_remove_rounded),
                    label: const Text('清空待播'),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget queueButton(bool compact, {bool enabled = true}) => compact
      ? IconButton(
          tooltip: '播放队列',
          onPressed: enabled ? () => setQueue(!queueOpen) : null,
          icon: const Icon(DeckIcons.queue),
        )
      : OutlinedButton.icon(
          onPressed: enabled ? () => setQueue(!queueOpen) : null,
          icon: const Icon(DeckIcons.queue),
          label: const Text('播放队列', style: TextStyle(fontSize: 17)),
        );

  Widget transport({double gap = 20, double size = 52, bool enabled = true}) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          transportButton(
            DeckIcons.prev,
            '上一首',
            enabled && player.available ? () => player.step(-1) : null,
          ),
          SizedBox(width: gap),
          transportButton(
            player.playing ? DeckIcons.pause : DeckIcons.play,
            player.playing ? '暂停' : '播放',
            enabled && player.available ? player.toggle : null,
            size: size,
            primary: true,
          ),
          SizedBox(width: gap),
          transportButton(
            DeckIcons.next,
            '下一首',
            enabled && player.available ? () => player.step(1) : null,
          ),
        ],
      );

  Widget transportButton(
    IconData icon,
    String label,
    VoidCallback? activate, {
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
              color: primary && activate != null ? accent : surface,
              pressed: states.contains(WidgetState.pressed),
            ),
            child: child,
          ),
        ),
    icon: Icon(icon, size: size * .44),
  );

  Widget trackRow(
    Track track,
    VoidCallback onTap, {
    Widget? trailing,
    bool columns = false,
    bool showFolder = false,
  }) => ListTile(
    key: ValueKey(track.id),
    selected: track.id == player.id,
    selectedTileColor: selected,
    minTileHeight: 64,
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
    title: Row(
      children: [
        Expanded(
          flex: 5,
          child: Row(
            children: [
              Flexible(child: heading(track.title, size: 19)),
              if (!player.available) ...[
                const SizedBox(width: 8),
                const Text(
                  '不可播放',
                  style: TextStyle(color: muted, fontSize: 14),
                ),
              ],
            ],
          ),
        ),
        if (columns)
          Expanded(
            flex: 3,
            child: Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 16),
            ),
          ),
        if (showFolder)
          Expanded(
            flex: 3,
            child: Text(
              track.folder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 16),
            ),
          ),
      ],
    ),
    subtitle: columns
        ? null
        : Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: muted),
          ),
    trailing:
        trailing ??
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (player.isFavorite(track))
              const Padding(
                padding: EdgeInsets.only(right: 6),
                child: Icon(Icons.favorite_rounded, size: 16, color: accentInk),
              ),
            Text(
              formatTime(track.duration),
              style: const TextStyle(color: muted),
            ),
            trackMenu(track),
          ],
        ),
    onTap: player.available ? onTap : null,
  );

  Widget cover(Track track, {double radius = 8, Key? key}) => ClipRRect(
    key: key,
    borderRadius: BorderRadius.circular(radius),
    child: Artwork(player.cover(track.id)),
  );
}

Widget title(String text) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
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
      const placeholder = ColoredBox(
        color: highlight,
        child: Center(
          child: FractionallySizedBox(
            widthFactor: .45,
            heightFactor: .45,
            child: FittedBox(child: Icon(DeckIcons.record, color: accentInk)),
          ),
        ),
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
  const Progress(
    this.player, {
    this.compact = false,
    this.straight = false,
    this.capsule = false,
    super.key,
  });
  final Player player;
  final bool compact;
  final bool straight;
  final bool capsule;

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
    final canSeek = end > 0 && widget.player.available;
    if (!canSeek) drag = null;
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
      onChanged: canSeek ? (value) => setState(() => drag = value) : null,
      onChangeEnd: canSeek
          ? (value) {
              setState(() => drag = null);
              if (widget.player.available) widget.player.seek(value.round());
            }
          : null,
    );
    if (widget.capsule) {
      return SizedBox(
        height: 54,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: selected),
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: value / maximum,
                child: const ColoredBox(color: accent),
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: Colors.transparent,
                  inactiveTrackColor: Colors.transparent,
                  thumbColor: Colors.transparent,
                  overlayColor: Colors.transparent,
                  disabledActiveTrackColor: Colors.transparent,
                  disabledInactiveTrackColor: Colors.transparent,
                ),
                child: slider,
              ),
              IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(formatTime(value.round()), style: TextStyle(color: value / maximum > .15 ? Colors.white : ink)),
                      Text(formatTime(end), style: TextStyle(color: value / maximum > .95 ? Colors.white : ink)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (widget.compact) return SizedBox(height: 24, child: slider);
    return Row(
      children: [
        Text(formatTime(value.round())),
        Expanded(
          child: widget.straight
              ? slider
              : Stack(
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
  const LyricsView(this.player, {this.car = false, super.key});
  final Player player;
  final bool car;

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
      final centerInset = math.max(0.0, viewport * .40 - rowHeight / 2);
      return ListView.builder(
        controller: scroll,
        itemExtent: rowHeight,
        padding: EdgeInsets.only(
          top: centerInset,
          bottom: math.max(0, viewport - rowHeight - centerInset),
        ),
        itemCount: widget.player.lyrics.length,
        itemBuilder: (_, i) => Semantics(
          selected: i == active,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: null,
              ),
              child: Container(
                alignment: Alignment.centerLeft,
                padding: EdgeInsets.only(left: widget.car ? 14 : 0),
                child: AnimatedDefaultTextStyle(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  style: TextStyle(
                    color: i == active ? (widget.car ? ink : accentInk) : widget.car ? muted.withValues(alpha: (1.0 - (i - active).abs() * .17).clamp(.20, .85).toDouble()) : muted,
                    fontFamily: Theme.of(
                      context,
                    ).textTheme.bodyLarge?.fontFamily,
                    fontSize: widget.car && i != active
                        ? lyricSize * .76
                        : lyricSize,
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
    brush.color = accent;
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
  static const fallback = Color(0xffc8c4f2);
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

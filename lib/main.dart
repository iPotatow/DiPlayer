import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'deck_icons.dart';
import 'kugou_page.dart';
import 'kugou_playlist.dart';
import 'mac_car_frame.dart';
import 'player.dart';
import 'relief_theme.dart';
import 'settings_page.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Color(0xffeef0f7),
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xfffafaff),
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
  runApp(const DiPlayer());
}

WidgetStateProperty<Color?> _controlOverlay(
  Color color, {
  bool showPressOverlay = true,
}) {
  return WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.disabled)) return Colors.transparent;
    if (showPressOverlay && states.contains(WidgetState.pressed))
      return color.withValues(alpha: .12);
    if (states.contains(WidgetState.focused))
      return color.withValues(alpha: .10);
    return Colors.transparent;
  });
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
      colorScheme: ColorScheme.fromSeed(seedColor: accent, surface: surface)
          .copyWith(
            primary: accentInk,
            secondary: accentInk,
            onSurface: ink,
            onSurfaceVariant: muted,
            outline: surfaceOutline,
            outlineVariant: line,
            surfaceContainerHighest: selected,
          ),
      scaffoldBackgroundColor: Colors.transparent,
      hoverColor: Colors.transparent,
      platform: TargetPlatform.android,
      dividerColor: line,
      iconTheme: const IconThemeData(color: ink, size: 24),
      actionIconTheme: ActionIconThemeData(
        backButtonIconBuilder: (_) => const Icon(DeckIcons.back),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: reliefSurface,
        shadowColor: reliefShadow,
        elevation: 8,
        surfaceTintColor: Colors.transparent,
        constraints: BoxConstraints(minWidth: 280, maxWidth: 466),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(20)),
        ),
        titleTextStyle: TextStyle(
          color: ink,
          fontSize: 24,
          fontWeight: FontWeight.w700,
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
        inactiveTrackColor: line,
        thumbColor: accentInk,
        trackHeight: 5,
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          overlayColor: _controlOverlay(accentInk),
          minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
          textStyle: const WidgetStatePropertyAll(deckActionStyle),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          textStyle: deckActionStyle,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          backgroundColor: accentSurface,
          foregroundColor: Colors.white,
        ).copyWith(overlayColor: _controlOverlay(Colors.white)),
      ),
      listTileTheme: const ListTileThemeData(minTileHeight: 56, textColor: ink),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: ink,
          textStyle: deckActionStyle,
          backgroundColor: surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          side: const BorderSide(color: line),
        ).copyWith(overlayColor: _controlOverlay(ink)),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
        ).copyWith(overlayColor: _controlOverlay(ink)),
      ),
    ),
    builder: (context, child) {
      child = TooltipVisibility(visible: false, child: child!);
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        return MacCarFrame(child: child);
      }
      final media = MediaQuery.of(context);
      // A cropped DiLink surface has the 1920:900 app-area ratio, not
      // the full 1920:1080 display ratio. Some firmware still forwards
      // the original system-bar padding to Flutter.
      final scale = media.size.width / 1920;
      final cropped =
          media.size.width >= 900 &&
          (media.size.height - 900 * scale).abs() <= 4 * scale;
      bool stale(double inset, double expected) =>
          inset > 0 && (inset - expected * scale).abs() <= 4 * scale;
      final top = cropped && stale(media.viewPadding.top, 84);
      final bottom = cropped && stale(media.viewPadding.bottom, 96);
      if (!top && !bottom) return child;
      return MediaQuery(
        data: media.copyWith(
          padding: media.padding.copyWith(
            top: top ? 0 : null,
            bottom: bottom ? 0 : null,
          ),
          viewPadding: media.viewPadding.copyWith(
            top: top ? 0 : null,
            bottom: bottom ? 0 : null,
          ),
        ),
        child: child,
      );
    },
    home: const Deck(),
  );
}

enum Page { home, library, playing, settings }

enum TrackAction { next, append, favorite, playlist, remove }

enum LibraryTab {
  playlists('歌单'),
  artists('歌手'),
  songs('全部歌曲');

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
  static const carMinWidth = 900.0;
  final player = Player();
  late final downloadSettings = DownloadSettings(KugouPlaylistApi());
  late final AnimationController drawer;
  Page page = Page.home;
  Page playbackOrigin = Page.home;
  Page settingsOrigin = Page.home;
  LibraryTab libraryTab = LibraryTab.playlists;
  String? selectedGroup;
  final librarySearch = TextEditingController();
  final librarySearchFocus = FocusNode();
  (Page, LibraryTab, String?, String, bool)? searchOrigin;
  bool reorderingPlaylist = false;
  final kugouNavigator = GlobalKey<NavigatorState>();
  bool kugouOpen = false;
  bool kugouVisible = false;
  bool get showingKugou => kugouVisible && page == Page.library;

  bool queueOpen = false;
  bool reorderingQueue = false;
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
      if (failed &&
          !scanFailed &&
          player.tracks.isEmpty &&
          page != Page.settings) {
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
    librarySearch.dispose();
    librarySearchFocus.dispose();
    downloadSettings.dispose();
    super.dispose();
  }

  void navigate(Page next, {LibraryTab? tab}) {
    if (queueOpen) setQueue(false);
    librarySearchFocus.unfocus();
    setState(() {
      reorderingPlaylist = false;
      if (next == Page.playing &&
          page != Page.playing &&
          (page != Page.settings || settingsOrigin != Page.playing)) {
        playbackOrigin = page;
      }
      if (next == Page.settings && page != Page.settings) settingsOrigin = page;
      if (next == Page.library &&
          (page == Page.library || tab == LibraryTab.songs))
        kugouVisible = false;
      page = next;
      if (next == Page.home) searchOrigin = null;
      if (tab != null) {
        searchOrigin = null;
        if (tab != libraryTab) {
          librarySearch.clear();
        }
        libraryTab = tab;
        selectedGroup = null;
      }
    });
  }

  void setQueue(bool open, {double? velocity}) {
    final speed = velocity ?? drawer.velocity;
    setState(() {
      queueOpen = open;
      if (!open) reorderingQueue = false;
    });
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
    } else if (page == Page.settings) {
      navigate(settingsOrigin);
    } else if (page == Page.playing) {
      navigate(playbackOrigin);
    } else if (page == Page.library && selectedGroup != null) {
      setState(() => selectedGroup = null);
    } else if (page == Page.library && searchOrigin != null) {
      final (origin, tab, group, query, wasKugou) = searchOrigin!;
      librarySearchFocus.unfocus();
      setState(() {
        searchOrigin = null;
        page = origin;
        libraryTab = tab;
        selectedGroup = group;
        librarySearch.text = query;
        kugouVisible = wasKugou;
      });
    } else if (page != Page.home) {
      navigate(Page.home);
    } else if (player.playing) {
      unawaited(player.send('background'));
    }
  }

  void playGroup(List<Track> group, Track track, {bool openLyrics = true}) {
    librarySearchFocus.unfocus();
    player.playGroup(group, track);
    if (!player.available) return;
    if (openLyrics) navigate(Page.playing);
  }

  void openLibrarySearch() {
    final origin =
        searchOrigin ??
        (page, libraryTab, selectedGroup, librarySearch.text, showingKugou);
    navigate(Page.library, tab: LibraryTab.songs);
    setState(() => searchOrigin = origin);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && page == Page.library && libraryTab == LibraryTab.songs) {
        librarySearchFocus.requestFocus();
      }
    });
  }

  void openPlaylistGroup(String group) {
    navigate(Page.library, tab: LibraryTab.playlists);
    setState(() {
      kugouVisible = false;
      selectedGroup = group;
    });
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
        body: LayoutBuilder(
          builder: (context, window) {
            final insets = MediaQuery.paddingOf(context);
            final wide = window.maxWidth - insets.horizontal >= carMinWidth;
            // Paint through the inset; only the interactive layout is padded.
            return Stack(
              fit: StackFit.expand,
              children: [
                const DeckBackdrop(key: ValueKey('deck-backdrop')),
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      if (wide) return wideDeck(current, bounds);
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
                                  child: withKugouPane(
                                    AnimatedSwitcher(
                                      duration: reduced
                                          ? Duration.zero
                                          : const Duration(milliseconds: 180),
                                      switchInCurve: Curves.easeOut,
                                      switchOutCurve: Curves.easeIn,
                                      layoutBuilder: (current, previous) =>
                                          Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              for (final child in previous)
                                                IgnorePointer(
                                                  child: ExcludeSemantics(
                                                    child: child,
                                                  ),
                                                ),
                                              if (current != null) current,
                                            ],
                                          ),
                                      child: KeyedSubtree(
                                        key: ValueKey(page),
                                        child: switch (page) {
                                          Page.home => home(),
                                          Page.settings => settingsPage(),
                                          Page.library => library(),
                                          Page.playing =>
                                            current == null
                                                ? libraryState('还没有可播放的歌曲')
                                                : nowPlaying(
                                                    current,
                                                    bounds.maxWidth,
                                                  ),
                                        },
                                      ),
                                    ),
                                    padding: EdgeInsets.symmetric(
                                      horizontal: edge(bounds.maxWidth),
                                      vertical: 8,
                                    ),
                                  ),
                                ),
                                if (current != null &&
                                    (page != Page.playing ||
                                        bounds.maxWidth <= 760))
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
              ],
            );
          },
        ),
      ),
    );
  }

  Widget withKugouPane(Widget child, {EdgeInsets? padding}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: showingKugou,
          child: ExcludeFocus(
            excluding: showingKugou,
            child: TickerMode(enabled: !showingKugou, child: child),
          ),
        ),
        if (kugouOpen)
          Offstage(
            offstage: !showingKugou,
            child: ExcludeFocus(
              excluding: !showingKugou,
              child: TickerMode(
                enabled: showingKugou,
                child: DeckPage(
                  padding:
                      padding ??
                      const EdgeInsets.fromLTRB(
                        carPageGutter,
                        carSectionTop,
                        carPageGutter,
                        20,
                      ),
                  child: Navigator(
                    key: kugouNavigator,
                    requestFocus: false,
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => KugouPage(
                        onClose: closeKugou,
                        downloadSettings: downloadSettings,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget wideDeck(Track? current, BoxConstraints bounds) {
    final width = bounds.maxWidth;
    final railWidth = (width * .15).clamp(160.0, 240.0).toDouble();
    final queueWidth = (width * .42).clamp(400.0, 620.0).toDouble();
    // Some head units resize the window without reporting an IME inset.
    final compactLibrary =
        page == Page.library &&
        !showingKugou &&
        (MediaQuery.viewInsetsOf(context).bottom > 0 || bounds.maxHeight < 440);
    final contentWidth = compactLibrary ? width : width - railWidth;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeSemantics(
            excluding: queueOpen,
            child: ExcludeFocus(
              excluding: queueOpen,
              child: IgnorePointer(
                ignoring: queueOpen,
                child: Column(
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!compactLibrary)
                            SizedBox(width: railWidth, child: wideNavigation()),
                          Expanded(
                            child: withKugouPane(
                              KeyedSubtree(
                                key: ValueKey(page),
                                child: switch (page) {
                                  Page.home => wideHome(),
                                  Page.settings => settingsPage(),
                                  Page.library => DeckPage(
                                    maxWidth: contentWidth,
                                    padding: EdgeInsets.fromLTRB(
                                      carPageGutter,
                                      compactLibrary ? 4 : carSectionTop,
                                      carPageGutter,
                                      compactLibrary ? 4 : 20,
                                    ),
                                    child: library(
                                      panelWidth: contentWidth,
                                      compactHeader: compactLibrary,
                                    ),
                                  ),
                                  Page.playing => widePlaying(current),
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!compactLibrary &&
                        current != null &&
                        bounds.maxHeight >= 400)
                      studioDock(current),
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
                        color: ink.withValues(alpha: amount * .24),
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
    );
  }

  ButtonStyle mintButton({bool active = false}) => IconButton.styleFrom(
    minimumSize: const Size.square(48),
    foregroundColor: active ? Colors.white : accentInk,
    backgroundColor: active ? accentSurface : highlight,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
  ).copyWith(overlayColor: _controlOverlay(active ? Colors.white : accentInk));

  Widget wideNavigation() {
    Widget item(String label, IconData icon, bool active, VoidCallback tap) =>
        Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: Semantics(
            selected: active,
            child: Material(
              color: active ? selected : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: tap,
                child: SizedBox(
                  height: 50,
                  child: Row(
                    children: [
                      const SizedBox(width: 15),
                      Icon(icon, size: 22, color: active ? accentInk : ink),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: active
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: active ? accentInk : ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
    final library = page == Page.library;
    final searching = library && searchOrigin != null && !showingKugou;
    final group = library && !searching && !showingKugou ? selectedGroup : null;
    return ColoredBox(
      key: const ValueKey('car-navigation'),
      color: const Color(0xffeef0f7),
      child: LayoutBuilder(
        builder: (context, b) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: b.maxHeight),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    children: [
                      if (b.maxHeight >= 450)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 0, 24),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: heading('DiPlayer', size: 23),
                          ),
                        ),
                      item(
                        '首页',
                        DeckIcons.home,
                        page == Page.home,
                        () => navigate(Page.home),
                      ),
                      item(
                        '搜索',
                        DeckIcons.search,
                        searching,
                        openLibrarySearch,
                      ),
                      item(
                        '曲库',
                        DeckIcons.library,
                        library &&
                            !searching &&
                            group != 'recent' &&
                            group != 'favorites',
                        () => navigate(Page.library, tab: LibraryTab.playlists),
                      ),
                      item(
                        '最近播放',
                        DeckIcons.history,
                        group == 'recent',
                        () => openPlaylistGroup('recent'),
                      ),
                      item(
                        '我喜欢',
                        DeckIcons.favorite,
                        group == 'favorites',
                        () => openPlaylistGroup('favorites'),
                      ),
                      item(
                        '正在播放',
                        DeckIcons.nowPlaying,
                        page == Page.playing,
                        () => navigate(Page.playing),
                      ),
                    ],
                  ),
                  item(
                    '设置',
                    Icons.settings_outlined,
                    page == Page.settings,
                    () => navigate(Page.settings),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget studioDock(Track track) => Material(
    color: surface,
    child: Container(
      key: const ValueKey('car-playback-controls'),
      height: 100,
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Tooltip(
              message: '查看歌词',
              child: KeyedSubtree(
                key: const ValueKey('car-playing-cover'),
                child: playbackDetails(track, coverSize: 58, titleSize: 18),
              ),
            ),
          ),
          Expanded(
            flex: 5,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  key: const ValueKey('car-playback-transport'),
                  height: 60,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      playbackModeButton(),
                      const SizedBox(width: 16),
                      transport(size: 60, gap: 20),
                      const SizedBox(width: 16),
                      IconButton(
                        tooltip: player.isFavorite(track) ? '取消收藏' : '收藏歌曲',
                        onPressed: () => player.toggleFavorite(track),
                        icon: Icon(
                          player.isFavorite(track)
                              ? DeckIcons.favorited
                              : DeckIcons.favorite,
                          color: player.isFavorite(track) ? accentInk : ink,
                        ),
                      ),
                    ],
                  ),
                ),
                Progress(
                  player,
                  key: ValueKey(("car-progress", track.id)),
                  compact: true,
                  showDuration: true,
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                  tooltip: '同步歌词',
                  onPressed: () => navigate(Page.playing),
                  icon: const Icon(Icons.lyrics_outlined),
                ),
                const SizedBox(width: 12),
                queueButton(),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget settingsPage() => SettingsPage(
    download: downloadSettings,
    musicDirectory: player.source,
    onChooseMusic: () => player.send('pick'),
  );

  void startMix(bool daily) {
    if (player.tracks.isEmpty) {
      navigate(Page.settings);
      return;
    }
    final now = DateTime.now();
    final tracks = player.tracks.toList()
      ..shuffle(
        daily
            ? math.Random(now.year * 10000 + now.month * 100 + now.day)
            : null,
      );
    final mix = daily ? tracks.take(30).toList() : tracks;
    playGroup(mix, mix.first, openLyrics: false);
  }

  Widget discoveryCards({double maxHeight = 210}) => LayoutBuilder(
    builder: (context, b) {
      final small = b.maxWidth < 680;
      return Row(
        children: [
          for (final (i, label) in ['每日推荐', '私人漫游', '我的收藏'].indexed) ...[
            if (i > 0) SizedBox(width: small ? 8 : 16),
            Expanded(
              child: Material(
                clipBehavior: Clip.antiAlias,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: () => i == 2
                      ? openPlaylistGroup('favorites')
                      : startMix(i == 0),
                  child: SizedBox(
                    height: (b.maxWidth / 8).clamp(84.0, maxHeight).toDouble(),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRect(
                          child: FractionallySizedBox(
                            heightFactor: 3,
                            alignment: Alignment(0, i - 1.0),
                            child: Image.asset(
                              'assets/discovery.webp',
                              fit: BoxFit.fill,
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: EdgeInsets.only(left: small ? 10 : 18),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                heading(label, size: small ? 15 : 20),
                                const SizedBox(height: 10),
                                CircleAvatar(
                                  radius: small ? 12 : 16,
                                  backgroundColor: surface,
                                  child: Icon(
                                    i == 2 ? DeckIcons.chevron : DeckIcons.play,
                                    size: 14,
                                    color: ink,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget wideHome() => LayoutBuilder(
    builder: (context, b) {
      final recent = player.recent.take(5).toList();
      final lists = player.libraryPlaylists.take(5).toList();
      final hour = DateTime.now().hour;
      return ListView(
        key: const PageStorageKey('car-home'),
        padding: const EdgeInsets.fromLTRB(
          carPageGutter,
          16,
          carPageGutter,
          24,
        ),
        children: [
          Row(
            children: [
              Expanded(
                child: heading(
                  hour < 6
                      ? '夜深了'
                      : hour < 12
                      ? '上午好'
                      : hour < 18
                      ? '下午好'
                      : '晚上好',
                  size: 28,
                ),
              ),
              SizedBox(
                width: 264,
                height: 48,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    backgroundColor: const Color(0xffedeff5),
                    foregroundColor: muted,
                    alignment: Alignment.centerLeft,
                  ),
                  onPressed: openLibrarySearch,
                  icon: const Icon(DeckIcons.search, size: 20),
                  label: const Text('搜索音乐'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          discoveryCards(
            maxHeight: (b.maxHeight * .24).clamp(84.0, 210.0).toDouble(),
          ),
          if (player.tracks.isEmpty) ...[
            const SizedBox(height: 18),
            player.loading ? scanningLibrary() : emptyLibrary(),
          ] else if (player.loading || player.error != null)
            scanStatus(),
          if (recent.isNotEmpty ||
              (lists.isEmpty && player.tracks.isNotEmpty)) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: heading(recent.isEmpty ? '本地音乐' : '最近播放', size: 22),
                ),
                IconButton(
                  onPressed: () => recent.isEmpty
                      ? navigate(Page.library, tab: LibraryTab.songs)
                      : openPlaylistGroup('recent'),
                  icon: const Icon(DeckIcons.chevron),
                ),
              ],
            ),
            Row(
              key: const ValueKey('car-home-recent'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final track
                    in (recent.isEmpty ? player.tracks : recent).take(5))
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: InkWell(
                        onTap: () => playGroup(
                          recent.isEmpty ? player.tracks : player.recent,
                          track,
                          openLyrics: false,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: math.max(
                                    110.0,
                                    b.maxHeight * .76 - 220,
                                  ),
                                ),
                                child: AspectRatio(
                                  aspectRatio: 1,
                                  child: cover(track, radius: 12),
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            deckRowTitle(track.title),
                            deckRowMeta(track.artist),
                          ],
                        ),
                      ),
                    ),
                  ),
                for (
                  int i = math.min(
                    5,
                    recent.isEmpty ? player.tracks.length : recent.length,
                  );
                  i < 5;
                  i++
                )
                  const Spacer(),
              ],
            ),
          ],
          if (lists.isNotEmpty) ...[
            if (recent.isNotEmpty) const SizedBox(height: 22),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: heading('我的歌单', size: 22)),
                TextButton(
                  onPressed: () =>
                      navigate(Page.library, tab: LibraryTab.playlists),
                  child: const Text('查看全部'),
                ),
              ],
            ),
            Row(
              key: const ValueKey('car-home-playlists'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final list in lists)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 14),
                      child: playlistTile(list, showCount: true),
                    ),
                  ),
                for (int i = lists.length; i < 5; i++) const Spacer(),
              ],
            ),
          ],
        ],
      );
    },
  );

  Widget playlistTile(LocalPlaylist playlist, {required bool showCount}) {
    final track = player.tracksFor(playlist.ids).firstOrNull;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openPlaylistGroup(playlist.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: track == null
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: _CoverFallback(playlist.id.hashCode),
                    )
                  : cover(track, radius: 12),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                children: [
                  deckRowTitle(playlist.name),
                  if (showCount)
                    deckRowMeta(deckTrackCount(playlist.ids.length)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget widePlaying(Track? current) => Row(
    children: [
      if (current != null)
        Expanded(
          flex: 4,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: playbackCover(current, radius: 18),
                  ),
                ),
                const SizedBox(height: 16),
                heading(current.title),
                deckRowMeta(current.artist),
              ],
            ),
          ),
        ),
      Expanded(flex: 6, child: lyricsPane(current)),
    ],
  );
  Widget lyricsPane(Track? current) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        carPageGutter,
        carSectionTop,
        carPageGutter,
        16,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          heading('歌词', size: deckTitleSize),
          const SizedBox(height: 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (current != null)
                    ExcludeSemantics(
                      child: Artwork(
                        player.cover(current.id),
                        seed: current.id.hashCode,
                      ),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [surface, Color(0xfaffffff), Color(0xe0ffffff)],
                        stops: [0, .58, 1],
                      ),
                    ),
                  ),
                  current != null && player.lyrics.isNotEmpty
                      ? LyricsView(player, key: ValueKey(current.id), car: true)
                      : Center(
                          child: Text(
                            current == null ? '还没有可播放的歌曲' : '暂无歌词',
                            style: const TextStyle(color: muted, fontSize: 18),
                          ),
                        ),
                ],
              ),
            ),
          ),
        ],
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
    bool car = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in items.entries)
          Semantics(
            selected: item.key == value,
            child: Padding(
              padding: EdgeInsetsDirectional.only(end: car ? 10 : 0),
              child: TextButton(
                onPressed: () => onSelected(item.key),
                style:
                    TextButton.styleFrom(
                      foregroundColor: item.key == value ? accentInk : ink,
                      minimumSize: const Size(0, 48),
                      padding: EdgeInsets.symmetric(
                        horizontal: (width * .021).clamp(13, 34).toDouble(),
                      ),
                      textStyle: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(
                            fontSize: (width * .018).clamp(15, 21).toDouble(),
                            fontWeight: FontWeight.w700,
                          ),
                    ).copyWith(
                      overlayColor: _controlOverlay(
                        item.key == value ? accentInk : ink,
                      ),
                      shape: car
                          ? WidgetStatePropertyAll(
                              RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            )
                          : null,
                      backgroundColor: car
                          ? WidgetStatePropertyAll(
                              item.key == value ? selected : surface,
                            )
                          : null,
                    ),
                child: car
                    ? Text(item.value)
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              width: 3,
                              color: item.key == value
                                  ? accent
                                  : Colors.transparent,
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
          ),
      ],
    ),
  );

  Widget topBar(double width) {
    final backLabel = switch (playbackOrigin) {
      Page.library => selectedGroup ?? '曲库',
      Page.settings => '设置',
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
      value: page,
      onSelected: navigate,
      width: width,
    );
    final settings = IconButton.outlined(
      tooltip: '设置',
      isSelected: page == Page.settings,
      onPressed: () => navigate(Page.settings),
      icon: const Icon(Icons.settings_outlined),
      style: page == Page.settings
          ? IconButton.styleFrom(
              backgroundColor: selected,
              foregroundColor: accentInk,
            )
          : null,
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
                settings,
              ],
            )
          : SizedBox(
              height: 52,
              child: Row(
                children: [
                  if (page == Page.playing) returnButton,
                  navigation,
                  const Spacer(),
                  settings,
                ],
              ),
            ),
    );
  }

  Widget home() {
    final width = MediaQuery.sizeOf(context).width;
    final samples = player.libraryPlaylists.take(3).toList();
    return ListView(
      key: const PageStorageKey('home-playlists'),
      padding: EdgeInsets.symmetric(horizontal: edge(width), vertical: 12),
      children: [
        if (player.loading && player.tracks.isNotEmpty || player.error != null)
          scanStatus(),
        if (player.tracks.isNotEmpty) discoveryCards(),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(child: heading('我的歌单')),
            TextButton.icon(
              onPressed: () =>
                  navigate(Page.library, tab: LibraryTab.playlists),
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
                for (final (index, playlist) in samples.indexed) ...[
                  if (index > 0) deckListDivider(context, index),
                  ListTile(
                    minTileHeight: 64,
                    leading: const Icon(DeckIcons.playlist, color: accentInk),
                    title: heading(playlist.name, size: 21),
                    subtitle: deckRowMeta(deckTrackCount(playlist.ids.length)),
                    trailing: const Icon(DeckIcons.chevron),
                    onTap: () => openPlaylistGroup(playlist.id),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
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
          raised: false,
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
                    onPressed: retry || error != null
                        ? () => player.send('scan')
                        : () => navigate(Page.settings),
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
                      onPressed: () => navigate(Page.settings),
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
      child: ReliefPanel(
        raised: false,
        padding: const EdgeInsets.all(24),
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
        ? libraryState('选择音乐目录', description: '插入 U 盘，授权音乐目录后即可浏览曲库。')
        : libraryState(
            '此目录没有可播放歌曲',
            description: '确认「${player.source}」中已有音乐文件，再重新扫描或选择其他目录。',
            retry: true,
          );
  }

  Widget refreshLibraryButton() => player.source.isEmpty
      ? const SizedBox.shrink()
      : IconButton(
          tooltip: '刷新曲库',
          onPressed: player.loading || player.error != null
              ? null
              : () => player.send('scan'),
          icon: const Icon(DeckIcons.refresh, size: 22),
        );

  Widget librarySourceStatus() {
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final sourceType = isMac ? '音乐目录' : 'U 盘';
    final status = player.available ? '已连接' : '已断开';
    final color = player.available ? accentInk : muted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(isMac ? DeckIcons.folder : DeckIcons.usb, color: color, size: 20),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            '$sourceType$status',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: deckMetaStyle.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Tooltip(
            message: player.source,
            child: deckRowMeta(player.source),
          ),
        ),
      ],
    );
  }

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
              player.loading ? DeckIcons.sync : DeckIcons.warning,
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
                player.loading ? DeckIcons.close : DeckIcons.refresh,
                size: 18,
              ),
              label: Text(player.loading ? '取消扫描' : '刷新曲库'),
            ),
          ],
        ),
      ),
    ),
  );

  Widget wideLibraryHeader(double width, {required bool compact}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!compact) ...[
          Row(
            children: [
              Expanded(child: heading('本地曲库', size: deckTitleSize)),
              if (player.source.isNotEmpty) ...[
                Flexible(child: librarySourceStatus()),
                refreshLibraryButton(),
              ],
            ],
          ),
          const SizedBox(height: 10),
        ],
        Row(
          key: const ValueKey('wide-library-search'),
          children: [
            if (searchOrigin != null)
              IconButton(
                tooltip: '退出搜索',
                onPressed: back,
                icon: const Icon(DeckIcons.back),
              ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: tabs(
                  items: {for (final tab in LibraryTab.values) tab: tab.label},
                  value: libraryTab,
                  width: math.min(width, 1160),
                  car: true,
                  onSelected: (tab) => navigate(Page.library, tab: tab),
                ),
              ),
            ),
            if (libraryTab == LibraryTab.playlists)
              OutlinedButton.icon(
                onPressed: openLibrarySearch,
                icon: const Icon(DeckIcons.search),
                label: const Text('搜索本地音乐'),
              )
            else ...[
              const SizedBox(width: 12),
              SizedBox(
                width: searchOrigin != null && !compact
                    ? (width * .46).clamp(268.0, 480.0).toDouble()
                    : 268,
                child: TextField(
                  controller: librarySearch,
                  focusNode: librarySearchFocus,
                  onSubmitted: (_) => librarySearchFocus.unfocus(),
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: switch (libraryTab) {
                      LibraryTab.artists => '搜索歌手',
                      _ => '搜曲名、歌手、歌单或文件名',
                    },
                    prefixIcon: const Icon(DeckIcons.search, size: 21),
                    suffixIcon: librarySearch.text.isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                            tooltip: '清除搜索',
                            icon: const Icon(DeckIcons.close),
                            onPressed: () => setState(librarySearch.clear),
                          ),
                    filled: true,
                    fillColor: surface,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: const BorderSide(color: surfaceOutline),
                    ),
                  ).withoutAndroidHover(context),
                ),
              ),
            ],
          ],
        ),
        SizedBox(height: compact ? 4 : 10),
      ],
    );
  }

  Widget libraryPlaylistCard(LocalPlaylist item) {
    final track = player.tracksFor(item.ids).firstOrNull;
    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openPlaylistGroup(item.id),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 76,
                child: track == null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: _CoverFallback(item.id.hashCode),
                      )
                    : cover(track, radius: 12),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    deckRowTitle(item.name),
                    deckRowMeta(deckTrackCount(item.ids.length)),
                  ],
                ),
              ),
              const Icon(DeckIcons.chevron, color: muted, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget playlistsPage(double? panelWidth, {required bool compactHeader}) {
    final selection = selectedGroup;
    final playlists = player.libraryPlaylists.toList();
    final playlist = playlists
        .where((item) => item.id == selection)
        .firstOrNull;
    final editable = playlist != null && !playlist.scanned;
    final songs = switch (selection) {
      'favorites' => player.favorites,
      'recent' => player.recent,
      _ => playlist == null ? <Track>[] : player.tracksFor(playlist.ids),
    };
    final title = switch (selection) {
      'favorites' => '我的收藏',
      'recent' => '最近播放',
      _ => playlist?.name ?? '我的歌单',
    };
    final useGrid = panelWidth != null && panelWidth >= 700 && !compactHeader;
    final missing = playlist == null ? 0 : playlist.ids.length - songs.length;
    final width = panelWidth ?? MediaQuery.sizeOf(context).width;
    final openLyrics = panelWidth == null || playlist?.scanned != true;
    return Padding(
      padding: panelWidth != null
          ? EdgeInsets.zero
          : EdgeInsets.fromLTRB(edge(width), 8, edge(width), 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (panelWidth != null && selection == null)
            wideLibraryHeader(width, compact: compactHeader)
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
          if (selection != null)
            DeckCollectionHeader(
              title: title,
              artwork: panelWidth != null && !compactHeader && songs.isNotEmpty
                  ? cover(songs.first, radius: 14)
                  : null,
              icon: DeckIcons.playlist,
              source: '本地 · ${deckTrackCount(songs.length)}',
              onBack: back,
              backLabel: '返回歌单',
              primary: FilledButton.icon(
                onPressed: songs.isNotEmpty && player.available
                    ? () =>
                          playGroup(songs, songs.first, openLyrics: openLyrics)
                    : null,
                icon: const Icon(DeckIcons.play),
                label: const Text('全部播放'),
              ),
              secondary: editable
                  ? PopupMenuButton<String>(
                      tooltip: '歌单操作',
                      icon: const Icon(DeckIcons.more),
                      onSelected: (action) {
                        if (action == 'sort') {
                          setState(
                            () => reorderingPlaylist = !reorderingPlaylist,
                          );
                        } else {
                          unawaited(managePlaylist(playlist, action));
                        }
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'sort',
                          enabled: songs.length > 1,
                          child: Text(reorderingPlaylist ? '完成排序' : '调整顺序'),
                        ),
                        const PopupMenuItem(
                          value: 'rename',
                          child: Text('重命名'),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('删除歌单'),
                        ),
                      ],
                    )
                  : selection == 'recent' && songs.isNotEmpty
                  ? IconButton(
                      tooltip: '清空最近播放',
                      onPressed: clearHistory,
                      icon: const Icon(DeckIcons.delete),
                    )
                  : null,
            )
          else
            Row(
              children: [
                Expanded(child: heading(title, size: deckSectionSize)),
                OutlinedButton.icon(
                  onPressed: openKugou,
                  icon: const Icon(DeckIcons.cloudPlaylist),
                  label: const Text('我的酷狗歌单'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: newPlaylist,
                  icon: const Icon(DeckIcons.add),
                  label: const Text('新建歌单'),
                ),
              ],
            ),
          if (missing > 0)
            Padding(
              padding: const EdgeInsets.only(left: 12, bottom: 6),
              child: Text('$missing 首歌曲当前不可用，歌单会保留这些条目。'),
            ),
          const SizedBox(height: 8),
          if (player.loading || player.error != null) scanStatus(),
          Expanded(
            child: DeckListPanel(
              transparent: selection == null && useGrid,
              child: selection == null
                  ? CustomScrollView(
                      key: const PageStorageKey('library-playlists'),
                      slivers: [
                        if (playlists.isEmpty)
                          const SliverToBoxAdapter(
                            child: ListTile(
                              title: Text('还没有本地歌单'),
                              subtitle: Text('点「新建歌单」，或从曲目菜单添加歌曲。'),
                            ),
                          )
                        else if (useGrid)
                          SliverGrid.builder(
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  mainAxisExtent: 96,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 8,
                                ),
                            itemCount: playlists.length,
                            itemBuilder: (_, index) =>
                                libraryPlaylistCard(playlists[index]),
                          )
                        else
                          SliverList.separated(
                            itemCount: playlists.length,
                            separatorBuilder: deckListDivider,
                            itemBuilder: (_, index) {
                              final item = playlists[index];
                              return ListTile(
                                minTileHeight: 64,
                                leading: libraryGroupIcon(DeckIcons.playlist),
                                title: deckRowTitle(item.name),
                                trailing: collectionTrailing(item.ids.length),
                                onTap: () => openPlaylistGroup(item.id),
                              );
                            },
                          ),
                        if (!useGrid)
                          SliverList.list(
                            children: [
                              if (playlists.isNotEmpty)
                                deckListDivider(context, playlists.length),
                              ListTile(
                                minTileHeight: 64,
                                tileColor: surface,
                                leading: libraryGroupIcon(DeckIcons.favorite),
                                title: deckRowTitle('我的收藏'),
                                trailing: collectionTrailing(
                                  player.favorites.length,
                                ),
                                onTap: () => openPlaylistGroup('favorites'),
                              ),
                              deckListDivider(context, playlists.length + 1),
                              ListTile(
                                minTileHeight: 64,
                                tileColor: surface,
                                leading: libraryGroupIcon(DeckIcons.history),
                                title: deckRowTitle('最近播放'),
                                trailing: collectionTrailing(
                                  player.recent.length,
                                ),
                                onTap: () => openPlaylistGroup('recent'),
                              ),
                            ],
                          ),
                      ],
                    )
                  : songs.isEmpty
                  ? const Center(child: Text('这里暂时没有可播放的歌曲'))
                  : ListView.separated(
                      key: PageStorageKey(('playlist', selection)),
                      separatorBuilder: deckListDivider,
                      itemCount: songs.length,
                      itemBuilder: (_, i) {
                        final song = songs[i];
                        return trackRow(
                          song,
                          () => playGroup(songs, song, openLyrics: openLyrics),
                          columns: panelWidth != null,
                          trailing: !editable
                              ? null
                              : Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (reorderingPlaylist)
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
                                    if (reorderingPlaylist)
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

  Widget collectionTrailing(int count) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      deckRowMeta(deckTrackCount(count)),
      const SizedBox(width: 12),
      const Icon(DeckIcons.chevron),
    ],
  );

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
            ).withoutAndroidHover(context),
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
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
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

  void removeQueueTrack(Track track) {
    final undo = player.removeFromQueue(track);
    if (undo == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('已移出播放队列'),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              if (!undo()) player.notice.value = '队列已更新，无法撤销';
            },
          ),
        ),
      );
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
    icon: const Icon(DeckIcons.more),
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
            removeQueueTrack(track);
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
    style: labeled
        ? ButtonStyle(overlayColor: _controlOverlay(accentInk))
        : mintButton(),
    tooltip: player.shuffle
        ? '播放模式 · 随机 · ${player.repeat.label}'
        : '播放模式 · ${player.repeat.label}',
    icon: labeled
        ? null
        : Icon(
            player.shuffle
                ? DeckIcons.shuffle
                : player.repeat == RepeatMode.one
                ? DeckIcons.repeatOne
                : player.repeat == RepeatMode.all
                ? DeckIcons.repeat
                : DeckIcons.ordered,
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
                  player.shuffle ? DeckIcons.shuffle : DeckIcons.repeat,
                  size: 21,
                  color: accentInk,
                ),
                const SizedBox(width: 6),
                Text(player.shuffle ? '随机播放' : player.repeat.label),
                const Icon(DeckIcons.down, size: 20),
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

  Widget library({double? panelWidth, bool compactHeader = false}) {
    if (libraryTab == LibraryTab.playlists) {
      return playlistsPage(panelWidth, compactHeader: compactHeader);
    }
    if (panelWidth != null && page == Page.home) {
      if (player.loading && player.tracks.isEmpty) return scanningLibrary();
      if (player.tracks.isEmpty) return emptyLibrary();
    }
    final groupName = selectedGroup;
    final groups = <String, List<Track>>{};
    const groupIcon = DeckIcons.artist;
    if (libraryTab == LibraryTab.artists) {
      for (final track in player.tracks) {
        final artist = track.artist.trim();
        final name = artist.isEmpty ? '未知歌手' : artist;
        (groups[name] ??= []).add(track);
      }
    }
    final query = panelWidth == null || groupName != null
        ? ''
        : librarySearch.text.trim();
    final group = groupName != null
        ? groups[groupName] ?? []
        : libraryTab == LibraryTab.songs && query.isNotEmpty
        ? player.search(query)
        : player.tracks;
    final entries =
        groups.entries
            .where((entry) => matchesMusicName(entry.key, query))
            .toList()
          ..sort((a, b) => naturalCompare(a.key, b.key));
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
            wideLibraryHeader(width, compact: compactHeader)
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
                Flexible(child: heading('曲库', size: deckTitleSize)),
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
          ] else if (groupName != null)
            DeckCollectionHeader(
              title: groupName,
              icon: groupIcon,
              source: deckTrackCount(group.length),
              onBack: back,
              backLabel: '返回${libraryTab.label}',
              primary: FilledButton.icon(
                onPressed: group.isEmpty || !player.available
                    ? null
                    : () => playGroup(
                        group,
                        group.first,
                        openLyrics: panelWidth == null,
                      ),
                icon: const Icon(DeckIcons.play),
                label: const Text('全部播放'),
              ),
            ),
          if (panelWidth != null &&
              !compactHeader &&
              groupName == null &&
              libraryTab == LibraryTab.songs &&
              query.isNotEmpty &&
              group.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: heading(
                    '歌曲 · ${deckTrackCount(group.length)}',
                    size: deckSectionSize,
                  ),
                ),
                FilledButton.icon(
                  onPressed: player.available
                      ? () => playGroup(group, group.first, openLyrics: false)
                      : null,
                  icon: const Icon(DeckIcons.play),
                  label: const Text('全部播放'),
                ),
              ],
            ),
          SizedBox(height: compactHeader || compact ? 5 : 10),
          if (player.tracks.isNotEmpty &&
              (player.loading || player.error != null))
            scanStatus(),
          Expanded(
            child: DeckListPanel(
              child: switch ((player.loading, player.error, group.isEmpty)) {
                (true, _, true) when player.tracks.isEmpty => scanningLibrary(),
                (_, _, _)
                    when query.isNotEmpty &&
                        (libraryTab == LibraryTab.songs
                            ? group.isEmpty
                            : entries.isEmpty) =>
                  Center(
                    child: DeckStatus(
                      message: '没有匹配的结果',
                      action: TextButton(
                        onPressed: () => setState(librarySearch.clear),
                        child: const Text('清空搜索'),
                      ),
                    ),
                  ),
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
                      showPlaylist:
                          panelWidth != null &&
                          groupName == null &&
                          query.isEmpty,
                    ),
                  ),
                _ => ListView.separated(
                  shrinkWrap: panelWidth != null,
                  key: PageStorageKey(libraryTab),
                  separatorBuilder: deckListDivider,
                  itemCount: entries.length,
                  itemBuilder: (_, i) {
                    final entry = entries[i];
                    final firstTrack = entry.value.first;
                    final name = entry.key;
                    final count = deckTrackCount(entry.value.length);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: ListTile(
                        minTileHeight: 70,
                        leading: panelWidth == null
                            ? SizedBox.square(
                                dimension: 54,
                                child: cover(firstTrack),
                              )
                            : libraryGroupIcon(groupIcon),
                        title: deckRowTitle(name),
                        subtitle: deckRowMeta(count),
                        trailing: const Icon(DeckIcons.chevron),
                        onTap: () {
                          librarySearchFocus.unfocus();
                          setState(() => selectedGroup = entry.key);
                        },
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
                        child: playbackCover(current, radius: 14),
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
                          child: playbackCover(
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
                style: const TextStyle(color: muted, fontSize: 15),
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
            Expanded(child: heading('同步歌词', size: 20)),
            queueButton(),
          ],
        ),
        Expanded(
          child: player.lyrics.isEmpty
              ? const Center(child: Text('暂无歌词'))
              : LyricsView(player, key: ValueKey(current.id)),
        ),
      ],
    );
    return Padding(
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
    );
  }

  Widget playbackDetails(
    Track track, {
    required double coverSize,
    required double titleSize,
    double horizontalPadding = 6,
  }) => InkWell(
    borderRadius: BorderRadius.circular(20),
    onTap: () => navigate(Page.playing),
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
      child: Row(
        children: [
          SizedBox.square(dimension: coverSize, child: cover(track)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading(track.title, size: titleSize),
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
    ),
  );

  Widget dock(Track track, double width) {
    final compact = width <= 760;
    final details = playbackDetails(
      track,
      coverSize: compact ? 42 : 56,
      titleSize: compact ? 17 : 22,
    );
    final progress = Progress(
      player,
      key: ValueKey(track.id),
      compact: true,
      showDuration: !compact,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        edge(width),
        0,
        edge(width),
        compact ? 6 : 12,
      ),
      child: Material(
        color: surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: surfaceOutline),
        ),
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
              queueButton(),
            ],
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
        radius: 24,
        padding: const EdgeInsets.symmetric(horizontal: 12),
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
                    Flexible(child: heading('播放队列', size: deckTitleSize)),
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
                    if (openLyrics) playbackModeButton(),
                    if (openLyrics && upcomingCount > 0)
                      IconButton(
                        tooltip: '清空待播',
                        onPressed: clearUpcoming,
                        icon: const Icon(DeckIcons.removeQueue),
                      ),
                    if (!openLyrics && queue.length > 1)
                      TextButton.icon(
                        onPressed: () =>
                            setState(() => reorderingQueue = !reorderingQueue),
                        icon: const Icon(DeckIcons.sort, size: 19),
                        label: Text(reorderingQueue ? '完成排序' : '调整顺序'),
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
                  : ListView.separated(
                      separatorBuilder: deckListDivider,
                      itemCount: queue.length,
                      itemBuilder: (_, i) {
                        final track = queue[i];
                        final section = i == current
                            ? '正在播放'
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
                              if (!openLyrics && !reorderingQueue)
                                deckRowMeta(formatTime(track.duration)),
                              if (openLyrics || reorderingQueue)
                                IconButton(
                                  tooltip: '上移',
                                  onPressed: i == 0
                                      ? null
                                      : () => player.reorder(i, i - 1),
                                  icon: const Icon(DeckIcons.up),
                                ),
                              if (openLyrics || reorderingQueue)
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
                                    color: ink,
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            Material(
                              color: i == current ? selected : surface,
                              borderRadius: BorderRadius.circular(14),
                              child: row,
                            ),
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
                    icon: const Icon(DeckIcons.removeQueue),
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

  Widget queueButton() => IconButton(
    tooltip: '播放队列',
    isSelected: queueOpen,
    onPressed: () => setQueue(!queueOpen),
    style: mintButton(active: queueOpen),
    icon: const Icon(DeckIcons.queue, size: 22),
  );

  Widget transport({
    double gap = 12,
    double size = 52,
    double sideSize = 48,
    bool car = false,
  }) => Row(
    mainAxisSize: car ? MainAxisSize.max : MainAxisSize.min,
    mainAxisAlignment: car
        ? MainAxisAlignment.spaceEvenly
        : MainAxisAlignment.start,
    children: [
      transportButton(
        DeckIcons.prev,
        '上一首',
        player.available ? () => player.step(-1) : null,
        size: sideSize,
      ),
      if (!car) SizedBox(width: gap),
      transportButton(
        player.playing ? DeckIcons.pause : DeckIcons.play,
        player.playing ? '暂停' : '播放',
        player.available ? player.toggle : null,
        size: size,
        primary: true,
      ),
      if (!car) SizedBox(width: gap),
      transportButton(
        DeckIcons.next,
        '下一首',
        player.available ? () => player.step(1) : null,
        size: sideSize,
      ),
    ],
  );

  Widget transportButton(
    IconData icon,
    String label,
    VoidCallback? activate, {
    required double size,
    bool primary = false,
  }) => DecoratedBox(
    decoration: const BoxDecoration(shape: BoxShape.circle),
    child: IconButton(
      tooltip: label,
      onPressed: activate,
      style:
          IconButton.styleFrom(
            fixedSize: Size.square(size),
            shape: const CircleBorder(),
            backgroundColor: primary ? accentSurface : Colors.transparent,
            disabledBackgroundColor: paper,
            padding: EdgeInsets.zero,
            splashFactory: NoSplash.splashFactory,
          ).copyWith(
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) return muted;
              if (states.contains(WidgetState.pressed)) {
                return primary ? selected : accentInk;
              }
              return primary ? Colors.white : ink;
            }),
            overlayColor: _controlOverlay(accentInk, showPressOverlay: false),
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return const BorderSide(color: accentInk, width: 2);
              }
              return BorderSide.none;
            }),
          ),
      icon: Icon(icon, size: primary ? 24 : 20),
    ),
  );

  Widget trackRow(
    Track track,
    VoidCallback onTap, {
    Widget? trailing,
    bool columns = false,
    bool showPlaylist = false,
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
                color: const Color(0xb32d2a4a),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                player.playing ? DeckIcons.waveform : DeckIcons.play,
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
              Flexible(child: deckRowTitle(track.title)),
              if (!player.available) ...[
                const SizedBox(width: 8),
                const Text('不可播放', style: deckMetaStyle),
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
              style: const TextStyle(color: muted, fontSize: 15),
            ),
          ),
        if (showPlaylist)
          Expanded(
            flex: 3,
            child: Text(
              track.playlistName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 15),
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
            SizedBox(
              width: 22,
              child: player.isFavorite(track)
                  ? const Padding(
                      padding: EdgeInsets.only(right: 6),
                      child: Icon(
                        DeckIcons.favorited,
                        size: 16,
                        color: accentInk,
                      ),
                    )
                  : null,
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
    child: Artwork(player.cover(track.id), seed: track.id.hashCode),
  );

  Widget playbackCover(Track track, {required double radius, Key? key}) =>
      DecoratedBox(
        key: key,
        decoration: playbackRelief(depth: radius / 3, radius: radius),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: cover(track, radius: radius - 4),
        ),
      );
}

Widget title(String text) =>
    Text(text, maxLines: 1, overflow: TextOverflow.ellipsis);
String formatTime(int ms) {
  final seconds = ms ~/ 1000;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _CoverFallback extends StatelessWidget {
  const _CoverFallback(this.seed);
  final int seed;

  static const gradients = [
    [Color(0xffc2efdf), Color(0xff418e88)],
    [Color(0xffffdbb9), Color(0xffb76c79)],
    [Color(0xffb8d8ff), Color(0xff46538a)],
    [Color(0xffe6d4ff), Color(0xff876fb2)],
    [Color(0xffffe2ab), Color(0xffaa7552)],
  ];

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: gradients[seed % gradients.length],
      ),
    ),
    child: ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (final factor in [.48, .66, .84, 1.02, 1.20, 1.38])
            Center(
              child: FractionallySizedBox(
                widthFactor: factor,
                heightFactor: factor,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0x40ffffff)),
                  ),
                ),
              ),
            ),
          const Center(
            child: FractionallySizedBox(
              widthFactor: .28,
              heightFactor: .28,
              child: FittedBox(
                child: Icon(DeckIcons.song, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class Artwork extends StatelessWidget {
  const Artwork(this.bytes, {this.seed = 0, super.key});
  final int seed;
  final Future<Uint8List?> bytes;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    key: ValueKey(seed),
    future: bytes,
    builder: (context, snapshot) {
      final placeholder = _CoverFallback(seed);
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
    this.car = false,
    this.showDuration = true,
    super.key,
  });
  final Player player;
  final bool compact;
  final bool car;
  final bool showDuration;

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
      overlayColor: _controlOverlay(accentInk),
      padding: EdgeInsets.symmetric(
        horizontal: widget.car || widget.compact ? 1 : 10,
      ),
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
    final timeStyle = TextStyle(
      color: muted,
      fontSize: widget.compact ? 12 : 13,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final durationLabel = Text(formatTime(end), style: timeStyle);
    final elapsedLabel = Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [
        ExcludeSemantics(child: Opacity(opacity: 0, child: durationLabel)),
        Text(formatTime(value.round()), style: timeStyle.copyWith(color: ink)),
      ],
    );
    final seekBar = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: widget.compact ? 4 : 5,
        trackShape: const RoundedRectSliderTrackShape(),
        activeTrackColor: accent,
        inactiveTrackColor: line,
        disabledActiveTrackColor: muted,
        disabledInactiveTrackColor: line,
        thumbColor: accentInk,
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: widget.compact ? 4 : 5,
          disabledThumbRadius: 3,
        ),
      ),
      child: slider,
    );
    if (widget.car) {
      return SizedBox(
        height: 52,
        child: Stack(
          children: [
            Positioned.fill(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    elapsedLabel,
                    if (widget.showDuration) durationLabel,
                  ],
                ),
              ),
            ),
            Positioned(left: 0, right: 0, top: 0, height: 36, child: seekBar),
          ],
        ),
      );
    }
    return SizedBox(
      height: widget.compact ? 28 : 44,
      child: Row(
        children: [
          elapsedLabel,
          const SizedBox(width: 8),
          Expanded(child: SizedBox.expand(child: seekBar)),
          if (widget.showDuration) ...[const SizedBox(width: 8), durationLabel],
        ],
      ),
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
      final oldViewport = viewport;
      viewport = constraints.maxHeight;
      rowHeight = widget.car
          ? viewport / 5
          : (viewport * .135).clamp(48, 78).toDouble();
      if (oldViewport != viewport && active >= 0) {
        final currentViewport = viewport;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !scroll.hasClients || viewport != currentViewport)
            return;
          scroll.jumpTo(
            (active * rowHeight).clamp(0.0, scroll.position.maxScrollExtent),
          );
        });
      }
      final lyricSize = (MediaQuery.sizeOf(context).width * .025)
          .clamp(20, 36)
          .toDouble();
      final reduced = MediaQuery.disableAnimationsOf(context);
      final centerInset = math.max(
        0.0,
        viewport * (widget.car ? .50 : .40) - rowHeight / 2,
      );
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
              decoration: const BoxDecoration(),
              child: Container(
                alignment: widget.car ? Alignment.center : Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: AnimatedDefaultTextStyle(
                  duration: reduced
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  style: TextStyle(
                    color: i == active ? accentInk : muted,
                    fontFamily: Theme.of(
                      context,
                    ).textTheme.bodyLarge?.fontFamily,
                    fontSize: widget.car && i != active
                        ? lyricSize * .76
                        : lyricSize,
                    fontWeight: i == active ? FontWeight.w700 : FontWeight.w500,
                  ),
                  child: Text(
                    widget.player.lyrics[i].text,
                    textAlign: widget.car ? TextAlign.center : TextAlign.start,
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

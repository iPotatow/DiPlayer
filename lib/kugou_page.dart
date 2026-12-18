import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'deck_icons.dart';
import 'kugou_playlist.dart';
import 'relief_theme.dart';
import 'settings_page.dart';

String _errorMessage(Object error) => switch (error) {
  KugouException(:final message) => message,
  TimeoutException() || IOException() => '连接酷狗失败，请检查网络后重试。',
  PlatformException(:final message?) => message,
  FormatException() => '酷狗返回的数据无法读取，请重试。',
  _ => '操作失败，请重试。',
};

class _KugouFrame extends StatelessWidget {
  const _KugouFrame({
    required this.title,
    required this.child,
    this.actions = const [],
    this.source,
    this.primary,
    this.embedded = false,
    this.onClose,
    this.canGoBack = true,
  });

  final String title;
  final Widget child;
  final List<Widget> actions;
  final String? source;
  final Widget? primary;
  final bool embedded, canGoBack;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DeckCollectionHeader(
          title: title,
          icon: DeckIcons.cloudPlaylist,
          source: source,
          onBack: canGoBack
              ? onClose ?? () => Navigator.maybePop(context)
              : null,
          primary: primary,
          secondary: actions.isEmpty
              ? null
              : Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: actions,
                ),
        ),
        const SizedBox(height: 8),
        Expanded(child: child),
      ],
    );
    if (embedded) return content;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const DeckBackdrop(),
          SafeArea(child: DeckPage(child: content)),
        ],
      ),
    );
  }
}

class KugouPage extends StatefulWidget {
  const KugouPage({
    super.key,
    this.createApi = KugouPlaylistApi.new,
    this.onClose,
    this.downloadSettings,
  });

  final VoidCallback? onClose;
  final DownloadSettings? downloadSettings;

  final KugouPlaylistApi Function() createApi;

  @override
  State<KugouPage> createState() => _KugouPageState();
}

class _KugouPageState extends State<KugouPage> {
  static const _store = MethodChannel('diplayer/kugou-session');
  static const _pollInterval = Duration(seconds: 2);
  static const _qrLifetime = Duration(minutes: 5);

  late final _api = widget.createApi();
  Timer? _pollTimer;
  int _attempt = 0;
  KugouSession? _session;
  Uint8List? _qr;
  bool _busy = true, _restoreFailed = false, _awaitingConfirmation = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final record = await _store.invokeMethod<String>('read');
      if (record == null || !mounted) return;
      final data = jsonDecode(record);
      if (data is! Map<String, dynamic>) throw const FormatException();
      final session = KugouSession.fromJson(data);
      setState(() => _session = session);
    } on Exception {
      if (mounted) {
        setState(() {
          _restoreFailed = true;
          _message = '无法读取本机登录凭证，请清除后重新扫码。';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _login() async {
    _pollTimer?.cancel();
    final attempt = ++_attempt;
    setState(() {
      _busy = true;
      _qr = null;
      _message = '正在获取登录二维码…';
      _awaitingConfirmation = false;
    });
    try {
      final qr = await _api.createQr();
      if (!mounted || attempt != _attempt) return;
      setState(() {
        _qr = qr.image;
        _busy = false;
      });
      _schedulePoll(qr.key, attempt, Stopwatch()..start());
    } on Exception catch (error) {
      if (mounted && attempt == _attempt) _finishQr(_errorMessage(error));
    }
  }

  void _schedulePoll(String key, int attempt, Stopwatch elapsed) {
    _pollTimer = Timer(_pollInterval, () {
      if (elapsed.elapsed >= _qrLifetime) {
        _finishQr('二维码已过期，请重新获取。');
      } else {
        unawaited(_poll(key, attempt, elapsed));
      }
    });
  }

  Future<void> _poll(String key, int attempt, Stopwatch elapsed) async {
    try {
      final result = await _api.checkQr(key);
      if (!mounted || attempt != _attempt) return;
      switch (result.status) {
        case KugouQrStatus.expired:
          _finishQr('二维码已过期，请重新获取。');
        case KugouQrStatus.waiting:
          _schedulePoll(key, attempt, elapsed);
        case KugouQrStatus.confirm:
          if (!_awaitingConfirmation) {
            setState(() => _awaitingConfirmation = true);
          }
          _schedulePoll(key, attempt, elapsed);
        case KugouQrStatus.signedIn:
          final session = result.session;
          if (session == null) throw const FormatException();
          _finishQr('正在保存登录…', busy: true);
          String? message;
          try {
            await _store.invokeMethod<void>(
              'write',
              jsonEncode(session.toJson()),
            );
          } on Exception {
            message = '本机无法保存登录，下次打开时需要重新扫码。';
          }
          if (!mounted || attempt != _attempt) return;
          setState(() {
            _session = session;
            _message = message;
            _busy = false;
          });
      }
    } on Exception catch (error) {
      if (mounted && attempt == _attempt) _finishQr(_errorMessage(error));
    }
  }

  void _finishQr(String message, {bool busy = false}) {
    setState(() {
      _qr = null;
      _awaitingConfirmation = false;
      _message = message;
      _busy = busy;
    });
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await _store.invokeMethod<void>('clear');
      if (mounted) {
        setState(() {
          _session = null;
          _message = null;
          _restoreFailed = false;
        });
      }
    } on Exception {
      if (mounted) setState(() => _message = '未能清除本机登录，请重试。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openPlaylist(KugouSession session, KugouPlaylist playlist) {
    final embedded = widget.onClose != null;
    Widget detail() => _KugouPlaylistDetail(
      api: _api,
      session: session,
      playlist: playlist,
      embedded: embedded,
      downloadSettings: widget.downloadSettings,
    );
    Navigator.of(context).push<void>(
      embedded
          ? PageRouteBuilder<void>(
              // The gradient belongs to the shell; don't blend two
              // transparent route bodies during a content-only change.
              transitionDuration: Duration.zero,
              reverseTransitionDuration: Duration.zero,
              pageBuilder: (_, _, _) => detail(),
            )
          : MaterialPageRoute<void>(builder: (_) => detail()),
    );
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _api.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final title = session == null || session.nickname.isEmpty
        ? '我的酷狗歌单'
        : '${session.nickname}的酷狗歌单';
    return _KugouFrame(
      title: title,
      source: session == null ? null : '酷狗音乐概念版 · 账号歌单',
      embedded: widget.onClose != null,
      onClose: widget.onClose,
      actions: [
        if (session != null)
          OutlinedButton(
            onPressed: _busy ? null : _signOut,
            child: const Text('退出登录'),
          ),
      ],
      child: session == null
          ? _loginContent()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_message case final message?)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(message, style: const TextStyle(color: muted)),
                  ),
                Expanded(
                  child: DeckListPanel(
                    child: _PagedList<KugouPlaylist>(
                      firstItem: KugouPlaylist.cloud,
                      fetch: (page) => _api.playlists(session, page),
                      empty: '暂无自建或收藏的歌单。',
                      tile: (playlist) => ListTile(
                        minTileHeight: 64,
                        leading: libraryGroupIcon(
                          playlist.isCloud
                              ? DeckIcons.cloudPlaylist
                              : DeckIcons.playlist,
                        ),
                        title: deckRowTitle(playlist.name),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (playlist.count case final count?)
                              deckRowMeta(deckTrackCount(count)),
                            const SizedBox(width: 12),
                            const Icon(DeckIcons.chevron),
                          ],
                        ),
                        onTap: _busy
                            ? null
                            : () => _openPlaylist(session, playlist),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _loginContent() {
    final qr = _qr;
    final message = qr == null
        ? _message ?? (_busy ? '正在读取登录状态…' : '使用酷狗音乐概念版扫码，同步查看账号歌单。')
        : _awaitingConfirmation
        ? '已扫码，请在手机上确认登录。'
        : '请用手机酷狗音乐概念版扫码。';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 510),
          child: ReliefPanel(
            raised: false,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  qr == null ? DeckIcons.qr : DeckIcons.phone,
                  size: 32,
                  color: accentInk,
                ),
                const SizedBox(height: 10),
                const Text(
                  '连接酷狗账号',
                  style: TextStyle(
                    color: ink,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (qr != null)
                  Container(
                    margin: const EdgeInsets.only(top: 14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: surfaceOutline),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: Image.memory(
                      qr,
                      width: 180,
                      height: 180,
                      filterQuality: FilterQuality.none,
                      semanticLabel: '酷狗概念版登录二维码',
                      errorBuilder: (context, error, stackTrace) =>
                          const Text('二维码无法显示，请重新获取。'),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: muted, fontSize: 17),
                    ),
                  ),
                ),
                if (_busy)
                  const CircularProgressIndicator()
                else if (_restoreFailed)
                  OutlinedButton(
                    onPressed: _signOut,
                    child: const Text('清除本机登录'),
                  )
                else
                  FilledButton(
                    onPressed: _login,
                    child: Text(qr == null ? '扫码登录' : '重新获取二维码'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KugouPlaylistDetail extends StatefulWidget {
  const _KugouPlaylistDetail({
    required this.api,
    required this.session,
    required this.playlist,
    required this.embedded,
    required this.downloadSettings,
  });

  final DownloadSettings? downloadSettings;
  final KugouPlaylistApi api;
  final KugouSession session;
  final KugouPlaylist playlist;
  final bool embedded;

  @override
  State<_KugouPlaylistDetail> createState() => _KugouPlaylistDetailState();
}

class _KugouPlaylistDetailState extends State<_KugouPlaylistDetail> {
  final _status = <(String, KugouDownloadQuality), String>{};
  final _failures =
      <KugouDownloadQuality, Map<String, ({KugouSong song, String reason})>>{};
  String? _destination;
  KugouDownloadQuality? _preferredQuality;
  LxDownloadSource? _source;
  bool _loadingSource = true;
  String? _knownDestination;
  LxDownloadSource? _knownSource;

  late DownloadPlatform _platform =
      widget.downloadSettings?.platform ?? DownloadPlatform.kugou;
  String _lxPlatform = 'kg';
  List<KugouDownloadQuality> get _offered =>
      _platform == DownloadPlatform.kugou
          ? KugouDownloadQuality.values
          : _downloadSource?.platforms[_lxPlatform] ?? const [];

  LxDownloadSource? get _downloadSource =>
      widget.downloadSettings?.source ?? _source;
  bool get _sourceBusy => widget.downloadSettings?.loading ?? _loadingSource;
  bool _busy = false, _batch = false, _stop = false;
  String? _active, _message;

  KugouDownloadQuality? _highestQuality(
    Iterable<KugouDownloadQuality> offered, {
    KugouSong? song,
  }) => KugouDownloadQuality.values.reversed
      .where(
        (quality) =>
            offered.contains(quality) &&
            (song == null || song.qualities.containsKey(quality.lxType)),
      )
      .firstOrNull;

  KugouDownloadQuality? get _supportedPreference {
    final preferred = widget.downloadSettings?.quality ?? _preferredQuality;
    return _offered.contains(preferred)
        ? preferred
        : null;
  }

  KugouDownloadQuality get _quality =>
      _supportedPreference ??
      _highestQuality(_offered) ??
      KugouDownloadQuality.lossless;

  @override
  void initState() {
    super.initState();
    final settings = widget.downloadSettings;
    if (settings == null) {
      unawaited(_loadSource());
    } else {
      _knownDestination = settings.destination;
      _knownSource = settings.source;
      _platform = settings.platform;
      _lxPlatform = settings.lxPlatform;
      settings.addListener(_settingsChanged);
      unawaited(settings.initialize());
    }
  }

  void _settingsChanged() {
    final settings = widget.downloadSettings!;
    setState(() {
      if (_knownSource != null && _knownSource != settings.source ||
          _knownDestination != null &&
              _knownDestination != settings.destination ||
          _platform != settings.platform || _lxPlatform != settings.lxPlatform) {
        _status.clear();
        _failures.clear();
      }
      _knownSource = settings.source;
      _knownDestination = settings.destination;
      _platform = settings.platform;
      _lxPlatform = settings.lxPlatform;
    });
  }

  @override
  void dispose() {
    widget.downloadSettings?.removeListener(_settingsChanged);
    super.dispose();
  }

  Future<void> _editSourceUrl() async {
    final url = await showDownloadSourceEditor(context, _source?.url);
    if (mounted && url != null) await _loadSource(url: url);
  }

  Future<void> _loadSource({String? url}) async {
    if (url != null) {
      setState(() {
        _loadingSource = true;
        _message = null;
      });
    }
    try {
      final source = await widget.api.downloadSource(url: url);
      if (!mounted || source == null || source.qualities.isEmpty) return;
      setState(() {
        _source = source;
        _lxPlatform = activeLxPlatform(source, widget.api.preferredLxPlatform);
        if (url != null) {
          _status.clear();
          _failures.clear();
        }
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _message = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _loadingSource = false);
    }
  }

  Future<KugouPageResult<KugouSong>> _fetch(int page) =>
      widget.api.songs(widget.session, widget.playlist, page);

  String get _target {
    final destination = widget.downloadSettings?.destination ?? _destination;
    if (destination == null) return 'U 盘 / ${widget.playlist.name}';
    return '${downloadDirectoryLabel(destination)} / ${widget.playlist.name}';
  }

  Future<void> _showFailures() async {
    final failures = _failures[_quality]?.values.toList() ?? [];
    final song = await showDialog<KugouSong>(
      context: context,
      builder: (context) => AlertDialog(
        constraints: const BoxConstraints(minWidth: 440, maxWidth: 720),
        title: Text('下载失败 · ${failures.length} 首'),
        content: SizedBox(
          width: 580,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: failures.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final failure = failures[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(failure.song.title),
                subtitle: Text(failure.reason),
                trailing: failure.song.canDownload
                    ? OutlinedButton(
                        onPressed: () => Navigator.pop(context, failure.song),
                        child: const Text('重试'),
                      )
                    : null,
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (mounted && song != null) await _download(single: song);
  }

  Future<void> _confirmBatch() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('下载整张歌单？'),
        constraints: const BoxConstraints(minWidth: 380, maxWidth: 560),
        content: Text(
          '音质　${_supportedPreference == null ? '每首最高可用' : _quality.label}\n目标　$_target'
          '${(widget.downloadSettings?.destination ?? _destination) == null ? '\n首次下载时会打开系统目录选择器。' : ''}',
          style: const TextStyle(fontSize: 17, height: 1.55),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开始下载'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await _download();
  }

  Future<void> _download({KugouSong? single}) async {
    if (_busy || _sourceBusy) return;
    final settings = widget.downloadSettings;
    if (settings != null && !settings.beginDownload()) return;
    final quality = _quality;
    final automatic = _supportedPreference == null;
    setState(() {
      _busy = true;
      _batch = single == null;
      _stop = false;
      _message = '正在准备下载…';
    });
    String? destination;
    final failures = _failures.putIfAbsent(quality, () => {});
    var page = 1;
    var saved = 0, existing = 0, failed = 0, viaBackup = 0, viaCloud = 0;
    final seen = <String>{};
    String? error;
    try {
      LxDownloadSource? source;
      if (_platform == DownloadPlatform.lx) {
        source = await widget.api.downloadSource();
        if (source == null || source.qualities.isEmpty) {
          throw const KugouException('请先配置可用的洛雪音源。');
        }
      }
      final offered = _platform == DownloadPlatform.kugou
          ? KugouDownloadQuality.values
          : source!.platforms[_lxPlatform] ?? const <KugouDownloadQuality>[];
      if (offered.isEmpty || !automatic && !offered.contains(quality)) {
        throw const KugouException('当前音源不支持所选平台或音质。');
      }
      if (_stop || !mounted) return;
      var tracks = single == null
          ? await _fetch(page)
          : (items: [single], hasMore: false);
      if (_stop || !mounted) return;
      if (tracks.items.isEmpty) {
        error = '这份歌单暂无曲目。';
        return;
      }
      destination = await widget.api.downloadDestination();
      if (destination != null) settings?.rememberDestination(destination);
      if (destination == null || !mounted || _stop) return;
      setState(() => _destination = destination);
      if (single == null) failures.clear();
      while (mounted && !_stop) {
        for (final song in tracks.items) {
          if (!mounted || _stop) break;
          final key = song.hash.toLowerCase();
          if (song.canDownload && !seen.add(key)) continue;
          final actualQuality = automatic
              ? _highestQuality(offered, song: _platform == DownloadPlatform.lx &&
                  _lxPlatform != 'kg' ? null : song) ?? quality
              : quality;
          final statusKey = (key, quality);
          final failureKey = song.canDownload
              ? key
              : '${song.title}\n${song.artist}\n${song.albumId}';
          setState(() {
            _active = key;
            _message =
                '${actualQuality.label} · 已处理 ${saved + existing + failed} 首 · 正在下载 ${song.title}';
          });
          try {
            final result = await widget.api.download(
              song,
              destination,
              playlistName: widget.playlist.name,
              quality: actualQuality,
              lxPlatform: _lxPlatform,
              cloudSession: _platform == DownloadPlatform.kugou
                  ? widget.session
                  : null,
              cloudOnly: _platform == DownloadPlatform.kugou,
            );
            failures.remove(failureKey);
            switch (result) {
              case KugouDownloadResult.savedViaCloud:
                saved++;
                viaCloud++;
                _status[statusKey] = '${actualQuality.label} 已下载 · 私人云盘';
              case KugouDownloadResult.saved:
              case KugouDownloadResult.savedViaBackup:
                final usedBackup = result == KugouDownloadResult.savedViaBackup;
                saved++;
                if (usedBackup) viaBackup++;
                final suffix = usedBackup ? ' · 备用源' : '';
                _status[statusKey] = '${actualQuality.label} 已下载$suffix';
              case KugouDownloadResult.alreadySaved:
                existing++;
                _status[statusKey] = '此歌单已有 ${actualQuality.label} 版本';
            }
          } on Exception catch (failure) {
            failed++;
            final reason = _errorMessage(failure);
            failures[failureKey] = (song: song, reason: reason);
            if (song.canDownload) _status[statusKey] = reason;
            if (single != null ||
                failure is IOException ||
                failure is TimeoutException ||
                failure is FormatException ||
                failure is PlatformException &&
                    failure.code != 'invalid_audio' &&
                    failure.code != 'lx_source') {
              rethrow;
            }
          }
          if (mounted) setState(() => _active = null);
        }
        if (!tracks.hasMore || _stop || !mounted) break;
        tracks = await _fetch(++page);
      }
    } on Exception catch (failure) {
      error = _errorMessage(failure);
    } finally {
      if (saved + existing > 0 && destination != null) {
        try {
          await widget.api.refreshDownloads(destination);
        } on Exception {
          error ??= '歌曲已保存，请手动刷新曲库。';
        }
      }
      settings?.finishDownload();
      if (mounted) {
        setState(() {
          _active = null;
          _busy = false;
          final cloudNote = viaCloud > 0 ? ' · 云盘 $viaCloud 首' : '';
          final backupNote = viaBackup > 0 ? ' · 备用源 $viaBackup 首' : '';
          final summary = '已保存 $saved 首 · 已存在 $existing 首 · 失败 $failed 首$cloudNote$backupNote';
          if (error != null) {
            _message = _batch && saved + existing + failed > 0
                ? '$summary · $error'
                : error;
          } else if (_stop) {
            _message = '已停止下载 · $summary';
          } else if (destination == null) {
            _message = null;
          } else if (_batch) {
            _message = summary;
          } else {
            _message = saved > 0
                ? '已保存到 U 盘的「${widget.playlist.name}」歌单。'
                : '此歌单已有这首歌曲的 ${quality.label} 版本。';
          }
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasFailures = _failures[_quality]?.isNotEmpty ?? false;
    final canDownload =
        !_busy &&
        !_sourceBusy &&
        widget.downloadSettings?.locked != true;
    final settings = [
      PopupMenuButton<DownloadPlatform>(
        tooltip: '下载平台',
        enabled: !_busy && !_sourceBusy,
        initialValue: _platform,
        onSelected: (platform) {
          if (widget.downloadSettings == null) {
            setState(() {
              _platform = platform;
              _message = null;
              _status.clear();
              _failures.clear();
            });
          } else {
            widget.downloadSettings!.changePlatform(platform);
            setState(() {
              _message = null;
              _status.clear();
              _failures.clear();
            });
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(value: DownloadPlatform.kugou, child: Text('酷狗私人云盘')),
          PopupMenuItem(value: DownloadPlatform.lx, child: Text('洛雪音源')),
        ],
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text('${_platform.label} ▾'),
        ),
      ),
      if (_platform == DownloadPlatform.lx && _downloadSource != null)
        PopupMenuButton<String>(
          tooltip: '洛雪平台',
          enabled: canDownload,
          initialValue: _lxPlatform,
          onSelected: (code) async {
            final settings = widget.downloadSettings;
            if (settings != null) {
              await settings.changeLxPlatform(code);
              return;
            }
            try {
              await widget.api.selectLxPlatform(code);
              if (mounted) setState(() {
                _lxPlatform = code;
                _message = null;
                _status.clear();
                _failures.clear();
              });
            } on Exception catch (error) {
              if (mounted) setState(() => _message = _errorMessage(error));
            }
          },
          itemBuilder: (_) => [
            for (final code in _downloadSource!.platforms.keys)
              PopupMenuItem(value: code, child: Text(lxLabels[code]!)),
          ],
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text('${lxLabels[_lxPlatform]} ▾'),
          ),
        ),
      if (widget.downloadSettings == null) ...[
        OutlinedButton(
          onPressed: _busy || _sourceBusy ? null : _editSourceUrl,
          child: Text(_source == null ? '设置音源链接' : '更换音源'),
        ),
        PopupMenuButton<KugouDownloadQuality>(
          tooltip: '下载音质',
          enabled: canDownload,
          initialValue: _quality,
          onSelected: (quality) => setState(() => _preferredQuality = quality),
          itemBuilder: (_) => [
            for (final quality
                in _offered)
              PopupMenuItem(value: quality, child: Text(quality.label)),
          ],
          child: Container(
            constraints: const BoxConstraints(minHeight: deckActionSize),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              border: Border.all(color: line),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _quality.label,
                  style: deckActionStyle.copyWith(
                    color: canDownload ? ink : muted,
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(DeckIcons.down, size: 20),
              ],
            ),
          ),
        ),
      ],
    ];
    final inlineSettings =
        widget.embedded && MediaQuery.sizeOf(context).width >= 1000;
    return PopScope(
      canPop: !_busy,
      child: _KugouFrame(
        title: widget.playlist.name,
        embedded: widget.embedded,
        canGoBack: !_busy,
        source: _sourceBusy
            ? '酷狗 · 正在准备音源…'
            : '下载平台 · ${_platform == DownloadPlatform.kugou ? '酷狗私人云盘' : '洛雪 · ${_downloadSource?.name ?? '未配置'}'} · 保存到 $_target',
        actions: inlineSettings ? settings : const [],
        primary: FilledButton.icon(
          onPressed: canDownload ? _confirmBatch : null,
          icon: const Icon(DeckIcons.downloadBatch),
          label: const Text('下载歌单'),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (settings.isNotEmpty && !inlineSettings)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: settings,
                ),
              ),
            if (_busy || _message != null || hasFailures)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_busy) ...[
                      const SizedBox(height: 10),
                      const LinearProgressIndicator(),
                    ],
                    if (_message != null || hasFailures || _busy)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: Semantics(
                                liveRegion: true,
                                child: Text(
                                  _message ?? '',
                                  style: const TextStyle(
                                    color: ink,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                            ),
                            if (_busy)
                              OutlinedButton(
                                onPressed: _batch && !_stop
                                    ? () => setState(() => _stop = true)
                                    : null,
                                child: Text(
                                  _stop
                                      ? '正在停止…'
                                      : _batch
                                      ? '当前曲目完成后停止'
                                      : '正在下载…',
                                ),
                              ),
                            if (hasFailures && !_busy)
                              TextButton(
                                onPressed: _showFailures,
                                child: const Text('查看失败曲目'),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(
              child: DeckListPanel(
                child: _PagedList<KugouSong>(
                  fetch: _fetch,
                  empty: widget.playlist.isCloud ? '云盘暂无歌曲。' : '这份歌单暂无曲目。',
                  tile: (song) {
                    final key = song.hash.toLowerCase();
                    final status = song.canDownload
                        ? _status[(key, _quality)]
                        : '曲目缺少音频 ID';
                    return ListTile(
                      minTileHeight: deckRowHeight,
                      leading: libraryGroupIcon(DeckIcons.song),
                      title: deckRowTitle(song.title),
                      subtitle: deckRowMeta(
                        [
                          if (song.artist.isNotEmpty) song.artist,
                          ?status,
                        ].join(' · '),
                        maxLines: 2,
                      ),
                      trailing: SizedBox.square(
                        dimension: 48,
                        child: _active == key && song.canDownload
                            ? const Center(
                                child: SizedBox.square(
                                  dimension: 24,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : IconButton(
                                onPressed: canDownload && song.canDownload
                                    ? () => _download(single: song)
                                    : null,
                                tooltip: '下载到 U 盘',
                                icon: const Icon(DeckIcons.download),
                              ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PagedList<T> extends StatefulWidget {
  const _PagedList({
    required this.fetch,
    required this.tile,
    required this.empty,
    this.firstItem,
  });

  final Future<KugouPageResult<T>> Function(int page) fetch;
  final Widget Function(T item) tile;
  final String empty;
  final T? firstItem;

  @override
  State<_PagedList<T>> createState() => _PagedListState<T>();
}

class _PagedListState<T> extends State<_PagedList<T>> {
  final _items = <T>[];
  int _page = 0;
  bool _busy = false, _hasMore = false, _retryRefresh = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load(refresh: true));
  }

  Future<void> _load({bool refresh = false}) async {
    if (_busy) return;
    final page = refresh ? 1 : _page + 1;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.fetch(page);
      if (!mounted) return;
      setState(() {
        if (refresh) _items.clear();
        _items.addAll(result.items);
        _page = page;
        _hasMore = result.hasMore;
      });
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _retryRefresh = refresh;
          _error = _errorMessage(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final showFooter = _busy || error != null || _hasMore || _items.isEmpty;
    return RefreshIndicator(
      onRefresh: () => _load(refresh: true),
      child: ListView.separated(
        separatorBuilder: deckListDivider,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        itemCount: _items.length +
            (widget.firstItem == null ? 0 : 1) +
            (showFooter ? 1 : 0),
        itemBuilder: (context, index) {
          final first = widget.firstItem;
          if (first != null) {
            if (index == 0) return widget.tile(first);
            index--;
          }
          if (index < _items.length) return widget.tile(_items[index]);
          if (_busy) {
            return const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (error != null || _items.isEmpty && !_hasMore) {
            return DeckStatus(
              message: error ?? widget.empty,
              action: TextButton(
                onPressed: () => _load(refresh: error == null || _retryRefresh),
                child: Text(error == null ? '刷新' : '重试'),
              ),
            );
          }
          return Center(
            child: TextButton(onPressed: _load, child: const Text('加载更多')),
          );
        },
      ),
    );
  }
}

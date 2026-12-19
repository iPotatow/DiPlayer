import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_updates.dart';
import 'deck_icons.dart';
import 'kugou_playlist.dart';
import 'relief_theme.dart';
import 'player.dart';

Future<String?> showDownloadSourceEditor(
  BuildContext context,
  String? initialUrl, {
  bool backup = false,
  DownloadSettings? settings,
}) {
  final form = GlobalKey<FormState>();
  var value = initialUrl ?? '';
  return showDialog<String>(
    context: context,
    builder: (context) {
      void submit() {
        if (form.currentState!.validate()) {
          Navigator.of(context).pop(value.trim());
        }
      }

      return AlertDialog(
        title: Text(backup ? '备用音源链接' : '音源链接'),
        scrollable: true,
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: value,
            decoration: InputDecoration(
              labelText: 'HTTPS 链接',
              helperText: backup ? '仅在同音质间切换，请使用可信脚本' : null,
              helperMaxLines: 2,
            ).withoutAndroidHover(context),
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            autocorrect: false,
            onChanged: (text) => value = text,
            onFieldSubmitted: (_) => submit(),
            validator: (text) {
              final address = text?.trim() ?? '';
              final uri = Uri.tryParse(address);
              if (!address.startsWith('https://') ||
                  address.length > 2048 ||
                  uri == null ||
                  uri.host.isEmpty ||
                  uri.userInfo.isNotEmpty) {
                return '请输入有效的 HTTPS 音源链接';
              }
              return null;
            },
          ),
        ),
        actions: [
          if (settings != null)
            TextButton(
              onPressed: () => settings.showCheck(context),
              child: const Text('检测已保存音源'),
            ),
          if (settings != null && initialUrl != null)
            TextButton(
              onPressed: () {
                Navigator.of(context).pop();
                unawaited(settings.flipPriority());
              },
              child: Text(settings.prefersBackup ? '改为主源优先' : '改为备用源优先'),
            ),
          if (backup && initialUrl != null)
            TextButton(
              onPressed: () => Navigator.of(context).pop(''),
              child: const Text('移除备用源'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(onPressed: submit, child: const Text('保存')),
        ],
      );
    },
  );
}

enum DownloadPlatform {
  kugou('酷狗', '酷狗私人云盘'),
  lx('洛雪', '洛雪音源');

  const DownloadPlatform(this.label, this.description);
  final String label, description;
}

class DownloadSettings extends ChangeNotifier {
  DownloadSettings(this._api);

  final KugouPlaylistApi _api;
  Future<void>? _initialization;
  bool _disposed = false;
  bool _loading = true;
  bool _saving = false;
  bool _downloading = false;
  LxDownloadSource? _source;
  LxDownloadSource? _backup;
  LxDownloadSource? get backup => _backup;
  KugouDownloadQuality? _quality;
  DownloadPlatform _platform = DownloadPlatform.kugou;
  String? _destination;
  String? _error;

  bool get loading => _loading;
  bool get locked => _loading || _saving || _downloading;
  LxDownloadSource? get source => _source;
  String get lxPlatform => activeLxPlatform(_source, _api.preferredLxPlatform);
  List<KugouDownloadQuality> get offered => _platform == DownloadPlatform.kugou
      ? KugouDownloadQuality.values
      : _source?.platforms[lxPlatform] ?? const [];
  KugouDownloadQuality? get quality =>
      offered.contains(_quality) ? _quality : null;

  Future<void> changeLxPlatform(String code) =>
      _save(() => _api.selectLxPlatform(code));
  DownloadPlatform get platform => _platform;
  String? get destination => _destination;
  String? get error => _error;

  Future<void> initialize() async {
    if (_saving || _downloading) return;
    await (_initialization ??= _load());
  }

  Future<void> _load() async {
    _loading = true;
    _error = null;
    await Future.wait([_readSource(), _readStoredSettings()]);
    _loading = false;
    if (_source == null) _initialization = null;
    _changed();
  }

  List<LxEntry>? entries;

  Future<void> updateEntries(List<LxEntry> next, {String? removed}) =>
      _save(() async {
        await saveLxEntries(next, removed: removed);
        await _readSource();
      });

  Future<void> _readSource() async {
    _source = null;
    try {
      entries = await readLxEntries();
      final source = await _api.downloadSource();
      _source = source?.qualities.isNotEmpty == true ? source : null;
    } on Exception catch (error) {
      _error = _message(error);
    }
  }

  Future<void> _readStoredSettings() async {
    try {
      final (quality, destination) = await (
        _api.downloadQualityPreference(),
        _api.selectedDownloadDestination(),
      ).wait;
      _quality = quality;
      _destination = destination;
    } on Exception {
      // The first run can proceed with automatic quality and no directory.
    }
  }

  Future<void> changeSource(String url) => _save(() async {
    if (url == _backup?.url) throw const KugouException('主源与备用源不能相同。');
    final source = await _api.downloadSource(url: url);
    if (source == null || source.qualities.isEmpty) {
      throw const KugouException('该音源没有提供可用下载音质。');
    }
    _source = source;
    entries = await readLxEntries();
  });

  bool get prefersBackup => _api.prefersBackup;

  Future<void> flipPriority() => _save(() => _api.preferBackup(!prefersBackup));

  Future<void> showCheck(BuildContext context) async {
    String describe(LxDownloadSource? slot) =>
        slot == null ? '未设置' : slot.qualities.map((q) => q.label).join(' / ');
    final checks = Future.wait([
      _api.checkScript(backup: false),
      if (_backup != null) _api.checkScript(backup: true),
    ]);
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('已保存音源检测'),
        scrollable: true,
        content: FutureBuilder<List<String>>(
          future: checks,
          builder: (_, snapshot) {
            final data = snapshot.data;
            final primary = _source?.url == null ? null : _source;
            return Text(
              [
                '主源 · ${primary == null ? "未加载" : describe(primary)}',
                data?.first ?? '检测中…',
                '',
                '备用源 · ${describe(_backup)}',
                if (_backup != null) data?.last ?? '检测中…',
                '',
                '仅检查脚本链接及声明音质，不验证单曲可用性。',
              ].join('\n'),
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> readBackup() => _save(() async {
    _backup = await _api.backupSource();
  });

  Future<void> changeBackup(String url) => _save(() async {
    if (url.isEmpty) {
      await _api.clearBackup();
      _backup = null;
    } else {
      if (url == _source?.url) throw const KugouException('主源与备用源不能相同。');
      _backup = await _api.backupSource(url: url);
    }
    await _readSource();
  });

  Future<void> changeQuality(KugouDownloadQuality? value) => _save(() async {
    await _api.setDownloadQualityPreference(value);
    _quality = value;
  });

  void changePlatform(DownloadPlatform value) {
    if (locked || _platform == value) return;
    _platform = value;
    _changed();
  }

  Future<void> chooseDestination() => _save(() async {
    final value = await _api.chooseDownloadDestination();
    if (value != null) _destination = value;
  });

  bool beginDownload() {
    if (locked) return false;
    _downloading = true;
    _changed();
    return true;
  }

  void rememberDestination(String destination) {
    if (_destination == destination) return;
    _destination = destination;
    _changed();
  }

  void finishDownload() {
    _downloading = false;
    _changed();
  }

  Future<void> _save(Future<void> Function() change) async {
    if (locked) return;
    _saving = true;
    _error = null;
    _changed();
    try {
      await change();
    } on Exception catch (error) {
      _error = _message(error);
    } finally {
      _saving = false;
      _changed();
    }
  }

  String _message(Object error) => switch (error) {
    KugouException(:final message) => message,
    PlatformException(:final message?) => message,
    _ => '无法读取或保存下载设置，请重试。',
  };

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _api.close();
    super.dispose();
  }
}

String downloadDirectoryLabel(String destination) {
  final uri = Uri.tryParse(destination);
  if (uri?.scheme == 'content') {
    final segments = uri!.pathSegments;
    if (segments.isNotEmpty) {
      final parts = segments.last.split(':');
      if (parts.length == 2) {
        return [parts.first, if (parts.last.isNotEmpty) parts.last].join(' / ');
      }
    }
    return 'U 盘';
  }
  return destination;
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    required this.player,
    required this.download,
    required this.musicDirectory,
    required this.onChooseMusic,
    super.key,
  });

  final Player player;
  final DownloadSettings download;
  final String musicDirectory;
  final VoidCallback onChooseMusic;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _cleaning = false;
  String _cleanupStatus = '选择目录并预览';

  Future<void> _cleanSidecars() async {
    if (_cleaning) return;
    setState(() {
      _cleaning = true;
      _cleanupStatus = '正在查找…';
    });
    String summary = '选择目录并预览';
    try {
      final plan = await Player.channel.invokeMapMethod<String, dynamic>(
        'previewSidecars',
      );
      if (plan == null) return;
      final count = plan['count'] as int;
      final token = plan['token'] as String;
      final unreadable = plan['unreadable'] as int;
      final examples = (plan['examples'] as List).cast<String>();
      final confirmed = mounted && await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(count == 0 ? '未找到可清理的文件' : '删除 $count 个 ._ 文件？'),
          scrollable: true,
          content: Text([
            '目录  ${plan["folder"]}',
            if (count > 0) ...[
              '包含子目录。仅删除已识别的 AppleDouble 辅助文件，原歌曲和歌词保留。附加的 Mac 文件标签等信息会丢失，删除后无法撤销。',
              ...examples,
              if (count > examples.length) '…',
            ],
            if (unreadable > 0) '有 $unreadable 项无法读取，已跳过。',
          ].join('\n')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(count == 0 ? '知道了' : '取消'),
            ),
            if (count > 0)
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('确认删除'),
              ),
          ],
        ),
      ) == true;
      if (!confirmed || count == 0) {
        await Player.channel.invokeMethod<void>('discardSidecars', token);
        return;
      }
      if (mounted) setState(() => _cleanupStatus = '正在删除…');
      final deleted = await Player.channel.invokeMethod<int>('deleteSidecars', token) ?? 0;
      summary = '已删除 $deleted 个，未删除 ${count - deleted} 个';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(summary)));
      }
    } on PlatformException catch (error) {
      summary = error.message ?? '清理失败，请检查目录权限';
    } on MissingPluginException {
      summary = '当前系统不支持清理';
    } finally {
      if (mounted) {
        setState(() {
          _cleaning = false;
          _cleanupStatus = summary;
        });
      }
    }
  }


  late final Future<String?> _version = _readVersion();

  Future<String?> _readVersion() async {
    try {
      return (await installedAppVersion())?['versionName'] as String?;
    } on Exception {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(widget.download.initialize());
  }

  Future<void> _editBackup() async {
    await widget.download.readBackup();
    if (!mounted) return;
    final url = await showDownloadSourceEditor(
      context,
      widget.download.backup?.url,
      backup: true,
      settings: widget.download,
    );
    if (mounted && url != null) await widget.download.changeBackup(url);
  }

  Future<void> _manageSources() => showDialog<void>(
    context: context,
    builder: (dialog) => ListenableBuilder(
      listenable: widget.download,
      builder: (context, _) {
        final d = widget.download;
        final list = d.entries!;
        final first = list.indexWhere((e) => e.enabled);
        void move(int index, int target, {bool enable = false}) {
          final next = [...list];
          final item = next.removeAt(index);
          next.insert(target, enable ? item.toggle(true) : item);
          d.updateEntries(next);
        }

        return AlertDialog(
          title: const Text('音源管理'),
          scrollable: true,
          content: SizedBox(
            width: 600,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('按顺序尝试已启用的音源，保持平台和音质不变。'),
                if (d.locked) const LinearProgressIndicator(),
                if (d.error case final message?) Text(message),
                for (final (i, e) in list.indexed)
                  Row(
                    children: [
                      Switch(
                        value: e.enabled,
                        onChanged: d.locked
                            ? null
                            : (value) => d.updateEntries(
                                [...list]..[i] = e.toggle(value),
                              ),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${first == i ? "默认 · " : ""}${e.name}',
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              e.url == null ? '内置' : Uri.parse(e.url!).host,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      PopupMenuButton<String>(
                        enabled: !d.locked,
                        tooltip: '管理 ${e.name}',
                        onSelected: (action) async {
                          switch (action) {
                            case 'first':
                              move(i, 0, enable: true);
                            case 'up':
                              move(i, i - 1);
                            case 'down':
                              move(i, i + 1);
                            case 'delete':
                              final yes = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: Text('删除 ${e.name}？'),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx),
                                      child: const Text('取消'),
                                    ),
                                    TextButton(
                                      onPressed: () => Navigator.pop(ctx, true),
                                      child: const Text('删除'),
                                    ),
                                  ],
                                ),
                              );
                              if (yes == true && context.mounted)
                                await d.updateEntries(
                                  [...list]..removeAt(i),
                                  removed: e.url,
                                );
                          }
                        },
                        itemBuilder: (_) => [
                          if (i != first)
                            const PopupMenuItem(
                              value: 'first',
                              child: Text('设为默认'),
                            ),
                          if (i > 0)
                            const PopupMenuItem(value: 'up', child: Text('上移')),
                          if (i + 1 < list.length)
                            const PopupMenuItem(
                              value: 'down',
                              child: Text('下移'),
                            ),
                          if (e.url != null)
                            const PopupMenuItem(
                              value: 'delete',
                              child: Text('删除'),
                            ),
                        ],
                      ),
                    ],
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
            FilledButton(
              onPressed: d.locked
                  ? null
                  : () async {
                      final url = await showDownloadSourceEditor(context, null);
                      if (url != null && context.mounted)
                        await d.changeSource(url);
                    },
              child: const Text('添加并设为默认'),
            ),
          ],
        );
      },
    ),
  );

  Future<void> _editSource() async {
    if (widget.download.entries != null) return _manageSources();
    final url = await showDownloadSourceEditor(
      context,
      widget.download.source?.url,
    );
    if (mounted && url != null) await widget.download.changeSource(url);
  }

  Future<void> _choosePlatform() => showDialog<void>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('下载平台'),
      children: [
        for (final platform in DownloadPlatform.values)
          SimpleDialogOption(
            onPressed: () {
              Navigator.of(context).pop();
              widget.download.changePlatform(platform);
            },
            child: Row(
              children: [
                if (widget.download.platform == platform)
                  const Icon(Icons.check, size: 18)
                else
                  const SizedBox(width: 18),
                const SizedBox(width: 10),
                Text('${platform.label} · ${platform.description}'),
              ],
            ),
          ),
      ],
    ),
  );

  Future<void> _chooseLxPlatform() => showDialog<void>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('洛雪平台'),
      children: [
        for (final code in widget.download.source!.platforms.keys)
          SimpleDialogOption(
            onPressed: () {
              Navigator.pop(context);
              unawaited(widget.download.changeLxPlatform(code));
            },
            child: Text(lxLabels[code]!),
          ),
      ],
    ),
  );

  Future<void> _chooseQuality() => showDialog<void>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('下载音质'),
      children: [
        for (final quality in [null, ...widget.download.offered])
          SimpleDialogOption(
            onPressed: () {
              Navigator.of(context).pop();
              unawaited(widget.download.changeQuality(quality));
            },
            child: Text(quality?.label ?? '自动'),
          ),
      ],
    ),
  );

  Widget _row(
    IconData glyph,
    String label,
    String value,
    VoidCallback? tap, {
    Widget? action,
  }) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
    minTileHeight: MediaQuery.sizeOf(context).height < 560 ? 50 : 68,
    minVerticalPadding: 2,
    leading: Icon(glyph, size: 25, color: accentInk),
    title: deckRowTitle(label),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (action != null) action,
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: (MediaQuery.sizeOf(context).width * .28)
                .clamp(72, 380)
                .toDouble(),
          ),
          child: deckRowMeta(value),
        ),
        if (tap != null) ...[
          const SizedBox(width: 8),
          const Icon(DeckIcons.chevron, size: 19),
        ],
      ],
    ),
    onTap: tap,
  );

  Widget _settingsList(List<Widget> rows) => Material(
    color: surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: surfaceOutline),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        children: [
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) const Divider(height: 1, indent: 52, color: line),
            row,
          ],
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.download,
    builder: (context, _) {
      final download = widget.download;
      final music = widget.musicDirectory;
      final destination = download.destination;
      return ListView(
        key: const PageStorageKey('app-settings'),
        padding: const EdgeInsets.fromLTRB(
          carPageGutter,
          carSectionTop,
          carPageGutter,
          12,
        ),
        children: [
          heading('设置', size: deckTitleSize),
          const SizedBox(height: 16),
          _settingsList([
            _row(
              DeckIcons.usb,
              '选择音乐目录',
              music.isEmpty ? '未选择' : music,
              widget.onChooseMusic,
            ),
            _row(
              DeckIcons.cloudPlaylist,
              '音源',
              download.loading ? '正在读取…' : download.source?.name ?? '未设置',
              download.locked ? null : _editSource,
              action: download.entries != null
                  ? TextButton(
                      onPressed: download.locked ? null : _manageSources,
                      child: const Text("管理"),
                    )
                  : defaultTargetPlatform == TargetPlatform.android
                  ? TextButton(
                      onPressed: download.locked ? null : _editBackup,
                      child: Text(download.prefersBackup ? '备用源优先' : '备用音源'),
                    )
                  : null,
            ),
            _row(
              DeckIcons.nowPlaying,
              '音质',
              download.quality?.label ?? '自动',
              download.locked ? null : _chooseQuality,
            ),
            FutureBuilder<String?>(
              future: _version,
              builder: (context, snapshot) => _row(
                DeckIcons.update,
                '检查更新',
                snapshot.data ?? '—',
                () => showAppUpdates(context),
              ),
            ),
            _row(
              DeckIcons.folder,
              '下载保存目录',
              destination == null ? '未选择' : downloadDirectoryLabel(destination),
              download.locked ? null : download.chooseDestination,
            ),
            _row(
              DeckIcons.library,
              '下载平台',
              download.platform.label,
              download.locked ? null : _choosePlatform,
            ),
            if (download.platform == DownloadPlatform.lx &&
                download.source != null)
              _row(
                DeckIcons.library,
                '洛雪平台',
                lxLabels[download.lxPlatform]!,
                download.locked ? null : _chooseLxPlatform,
              ),
            ListenableBuilder(
              listenable: widget.player,
              builder: (context, _) => _row(
                Icons.lyrics_outlined,
                '歌词净化',
                widget.player.cleanLyrics ? '已开启' : '已关闭',
                () => widget.player.setCleanLyrics(!widget.player.cleanLyrics),
                action: Switch(
                  value: widget.player.cleanLyrics,
                  onChanged: widget.player.setCleanLyrics,
                ),
              ),
            ),
            _row(
              Icons.cleaning_services_outlined,
              '清理 Mac ._ 文件',
              _cleanupStatus,
              _cleaning ? null : _cleanSidecars,
            ),
            if (download.error case final error?)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Semantics(
                  liveRegion: true,
                  child: deckRowMeta(error, maxLines: 2),
                ),
              ),
          ]),
        ],
      );
    },
  );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_updates.dart';
import 'deck_icons.dart';
import 'kugou_playlist.dart';
import 'relief_theme.dart';

Future<String?> showDownloadSourceEditor(
  BuildContext context,
  String? initialUrl,
) {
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
        title: const Text('音源链接'),
        content: Form(
          key: form,
          child: TextFormField(
            initialValue: value,
            decoration: const InputDecoration(
              labelText: 'HTTPS 链接',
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

class DownloadSettings extends ChangeNotifier {
  DownloadSettings(this._api);

  final KugouPlaylistApi _api;
  Future<void>? _initialization;
  bool _disposed = false;
  bool _loading = true;
  bool _saving = false;
  bool _downloading = false;
  LxDownloadSource? _source;
  KugouDownloadQuality? _quality;
  String? _destination;
  String? _error;

  bool get loading => _loading;
  bool get locked => _loading || _saving || _downloading;
  LxDownloadSource? get source => _source;
  KugouDownloadQuality? get quality =>
      _source?.qualities.contains(_quality) == true ? _quality : null;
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

  Future<void> _readSource() async {
    try {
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
    final source = await _api.downloadSource(url: url);
    if (source == null || source.qualities.isEmpty) {
      throw const KugouException('该音源没有提供酷狗下载音质。');
    }
    _source = source;
  });

  Future<void> changeQuality(KugouDownloadQuality? value) => _save(() async {
    await _api.setDownloadQualityPreference(value);
    _quality = value;
  });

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
    required this.download,
    required this.musicDirectory,
    required this.onChooseMusic,
    super.key,
  });

  final DownloadSettings download;
  final String musicDirectory;
  final VoidCallback onChooseMusic;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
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

  Future<void> _editSource() async {
    final url = await showDownloadSourceEditor(
      context,
      widget.download.source?.url,
    );
    if (mounted && url != null) await widget.download.changeSource(url);
  }

  Future<void> _chooseQuality() => showDialog<void>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('下载音质'),
      children: [
        for (final quality in [null, ...?widget.download.source?.qualities])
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

  Widget _row(IconData glyph, String label, String value, VoidCallback? tap) =>
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        minTileHeight: 48,
        minVerticalPadding: 2,
        leading: libraryGroupIcon(glyph),
        title: deckRowTitle(label),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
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

  Widget _section(String title, IconData icon, List<Widget> rows) {
    return DeckListPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
            child: Row(
              children: [
                Icon(icon, color: accentInk, size: 21),
                const SizedBox(width: 8),
                Expanded(child: heading(title, size: deckSectionSize)),
              ],
            ),
          ),
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) deckListDivider(context, index),
            row,
          ],
        ],
      ),
    );
  }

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
          const SizedBox(height: 10),
          _section('曲库', DeckIcons.library, [
            _row(
              DeckIcons.usb,
              '选择音乐目录',
              music.isEmpty ? '未选择' : music,
              widget.onChooseMusic,
            ),
          ]),
          const SizedBox(height: 12),
          _section('下载', DeckIcons.download, [
            _row(
              DeckIcons.cloudPlaylist,
              '音源',
              download.loading ? '正在读取…' : download.source?.name ?? '未设置',
              download.locked ? null : _editSource,
            ),
            _row(DeckIcons.library, '下载平台', '酷狗', null),
            _row(
              DeckIcons.nowPlaying,
              '音质',
              download.quality?.label ?? '自动',
              download.locked ? null : _chooseQuality,
            ),
            _row(
              DeckIcons.folder,
              '下载保存目录',
              destination == null ? '未选择' : downloadDirectoryLabel(destination),
              download.locked ? null : download.chooseDestination,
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
          const SizedBox(height: 12),
          _section('应用', Icons.info_outline, [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              minTileHeight: 48,
              title: deckRowTitle('当前版本'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  FutureBuilder<String?>(
                    future: _version,
                    builder: (context, snapshot) =>
                        deckRowMeta(snapshot.data ?? '—'),
                  ),
                  TextButton.icon(
                    onPressed: () => showAppUpdates(context),
                    icon: const Icon(DeckIcons.update),
                    label: const Text('检查更新'),
                  ),
                ],
              ),
            ),
          ]),
        ],
      );
    },
  );
}

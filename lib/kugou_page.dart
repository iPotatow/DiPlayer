import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'kugou.dart';

String _errorMessage(Object error) => switch (error) {
  KugouException(:final message) => message,
  TimeoutException() || IOException() => '连接酷狗失败，请检查网络后重试。',
  FormatException() => '酷狗返回的数据无法读取，请重试。',
  PlatformException() => '无法访问本机登录凭证，请重试或清除本机登录。',
  _ => '操作失败，请重试。',
};

class KugouPage extends StatefulWidget {
  const KugouPage({super.key});

  @override
  State<KugouPage> createState() => _KugouPageState();
}

class _KugouPageState extends State<KugouPage> {
  final _api = KugouApi();
  final _activeDownload = ValueNotifier<String?>(null);
  KugouSession? _session;
  Uint8List? _image;
  String? _message, _error;
  bool _busy = true, _restoreFailed = false;
  int _loginAttempt = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  Future<void> _restore() async {
    try {
      final session = await KugouApi.restore();
      if (mounted) setState(() => _session = session);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _restoreFailed = true;
          _error = _errorMessage(error);
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _login() async {
    final attempt = ++_loginAttempt;
    setState(() {
      _busy = true;
      _image = null;
      _message = null;
      _error = null;
    });

    try {
      final qr = await _api.createQr();
      if (!mounted || attempt != _loginAttempt) return;
      setState(() {
        _busy = false;
        _image = qr.image;
        _message = '请用手机酷狗音乐概念版扫码';
      });
      while (mounted && attempt == _loginAttempt) {
        await Future<void>.delayed(const Duration(seconds: 2));
        if (!mounted || attempt != _loginAttempt) return;
        final result = await _api.checkQr(qr.key);
        if (!mounted || attempt != _loginAttempt) return;
        switch (result.status) {
          case 0:
            setState(() {
              _image = null;
              _message = '二维码已过期，请重新获取。';
            });
            return;
          case 1:
            break;
          case 2:
            if (_message != '已扫码，请在手机上确认登录。') {
              setState(() => _message = '已扫码，请在手机上确认登录。');
            }
          case 4:
            final session = result.session!;
            setState(() {
              _busy = true;
              _image = null;
              _message = '正在保存登录…';
            });
            await KugouApi.save(session);
            if (!mounted || attempt != _loginAttempt) return;
            setState(() {
              _session = session;
              _busy = false;
              _message = null;
            });
            return;
          default:
            throw const KugouException('扫码登录已结束，请重新获取二维码。');
        }
      }
    } on Exception catch (error) {
      if (!mounted || attempt != _loginAttempt) return;
      setState(() {
        _busy = false;
        _image = null;
        _message = null;
        _error = _errorMessage(error);
      });
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await _api.signOut();
      if (!mounted) return;
      setState(() {
        _session = null;
        _error = null;
        _restoreFailed = false;
      });
    } on Exception catch (error) {
      if (mounted) setState(() => _error = _errorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openPlaylist(KugouSession session, KugouPlaylist playlist) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(playlist.name.isEmpty ? '酷狗歌单' : playlist.name),
          ),
          body: SafeArea(
            top: false,
            child: _KugouList<KugouSong>(
              fetch: (page) => _api.songs(session, playlist, page),
              empty: '这份歌单暂无歌曲。',
              tile: (song) => ListTile(
                leading: const Icon(Icons.music_note_outlined),
                title: Text(song.title),
                subtitle: song.artist.isEmpty ? null : Text(song.artist),
                trailing: ValueListenableBuilder(
                  valueListenable: _activeDownload,
                  builder: (context, active, _) => active == song.hash
                      ? const SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : IconButton(
                          tooltip: '下载到 U 盘',
                          onPressed: active == null && song.canResolve
                              ? () => _download(context, session, song)
                              : null,
                          icon: const Icon(Icons.download_outlined),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _download(
    BuildContext context,
    KugouSession session,
    KugouSong song,
  ) async {
    if (_activeDownload.value != null) return;
    _activeDownload.value = song.hash;
    String message;
    try {
      if (!await _api.download(session, song)) return;
      message = '已保存到 U 盘的「酷狗下载」文件夹。';
    } on PlatformException catch (error) {
      message = error.message ?? '无法保存或验证音频，请重试。';
    } on Exception catch (error) {
      message = _errorMessage(error);
    } finally {
      if (mounted) _activeDownload.value = null;
    }
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  void dispose() {
    _activeDownload.dispose();
    _api.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null) {
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    session.nickname.isEmpty
                        ? '我的酷狗歌单'
                        : '${session.nickname}的歌单',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _signOut,
                  child: const Text('退出登录'),
                ),
              ],
            ),
          ),
          if (_error case final error?) Text(error),
          Expanded(
            child: _KugouList<KugouPlaylist>(
              fetch: (page) => _api.playlists(session, page),
              empty: '这个账号暂无歌单。',
              tile: (playlist) => ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(playlist.name.isEmpty ? '未命名歌单' : playlist.name),
                subtitle: Text('${playlist.count} 首'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openPlaylist(session, playlist),
              ),
            ),
          ),
        ],
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!_busy &&
                _image == null &&
                _error == null &&
                _message == null) ...[
              Text('我的酷狗歌单', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              const Text('登录后可浏览歌单，并将歌曲下载到 U 盘。', textAlign: TextAlign.center),
              const SizedBox(height: 18),
            ],
            if (_image case final image?)
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: Image.memory(
                  image,
                  width: 144,
                  height: 144,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.none,
                  semanticLabel: '酷狗概念版登录二维码',
                  errorBuilder: (context, error, stackTrace) =>
                      const Text('二维码无法显示，请重新获取。'),
                ),
              ),
            if (_message case final message?)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(message, textAlign: TextAlign.center),
              ),
            if (_error case final error?)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(error, textAlign: TextAlign.center),
              ),
            if (_busy)
              const CircularProgressIndicator()
            else if (_restoreFailed)
              OutlinedButton(onPressed: _signOut, child: const Text('清除本机登录'))
            else
              FilledButton(
                onPressed: _login,
                child: Text(_image == null ? '酷狗扫码登录' : '重新获取二维码'),
              ),
          ],
        ),
      ),
    );
  }
}

class _KugouList<T> extends StatefulWidget {
  const _KugouList({
    required this.fetch,
    required this.tile,
    required this.empty,
  });
  final Future<KugouResult<T>> Function(int page) fetch;
  final Widget Function(T item) tile;
  final String empty;

  @override
  State<_KugouList<T>> createState() => _KugouListState<T>();
}

class _KugouListState<T> extends State<_KugouList<T>> {
  final _items = <T>[];
  int _page = 0;
  bool _retryRefresh = false;
  bool _busy = false, _hasMore = false;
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
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () => _load(refresh: true),
    child: ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      itemCount: _items.length + 1,
      itemBuilder: (context, index) {
        if (index < _items.length) return widget.tile(_items[index]);
        if (_busy) {
          return const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final error = _error;
        return Center(
          child: Column(
            children: [
              if (error != null) Text(error, textAlign: TextAlign.center),
              if (error != null || _hasMore || _items.isEmpty)
                TextButton(
                  onPressed: () =>
                      _load(refresh: error == null ? !_hasMore : _retryRefresh),
                  child: Text(
                    error != null
                        ? '重试'
                        : _hasMore
                        ? '加载更多'
                        : '刷新',
                  ),
                ),
              if (error == null && _items.isEmpty) Text(widget.empty),
            ],
          ),
        );
      },
    ),
  );
}

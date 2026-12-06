import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('diplayer/updates');
const _server = String.fromEnvironment(
  'DIPLAYER_UPDATE_BASE_URL',
  defaultValue: 'https://diplayer.ipohk.dpdns.org',
);
const _idleTimeout = Duration(seconds: 15);
const _maxApkBytes = 64 * 1024 * 1024;
final _tokenPattern = RegExp(r'^[a-f0-9]{48}$');
final _hashPattern = RegExp(r'^[0-9a-f]{64}$');

class _Release {
  _Release(Map<String, dynamic> json)
    : code = json['versionCode'] as int,
      name = json['versionName'] as String,
      notes = json['notes'] as String,
      size = json['size'] as int,
      sha256 = json['sha256'] as String {
    if (code <= 0 ||
        name.isEmpty ||
        size <= 0 ||
        size > _maxApkBytes ||
        !_hashPattern.hasMatch(sha256)) {
      throw const FormatException('Invalid update metadata');
    }
  }

  final int code;
  final String name;
  final String notes;
  final int size;
  final String sha256;
}

Future<void> showAppUpdates(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const _UpdateDialog(),
);

enum _Operation { check, download, install }

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog();

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final _tokenInput = TextEditingController();
  HttpClient? _request;
  String? _token;
  bool _needsToken = false;
  Directory? _download;
  String? _current;
  _Release? _release;
  _Operation? _operation;
  File? _apk;
  String? _message;
  double _progress = 0;
  bool _installerOpened = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
  }

  @override
  void dispose() {
    _request?.close(force: true);
    _tokenInput.dispose();
    if (!_installerOpened && _apk != null) unawaited(_delete(_download));
    super.dispose();
  }

  Future<void> _delete(Directory? directory) async {
    try {
      if (directory != null) await directory.delete(recursive: true);
    } on FileSystemException {
      // The update cache is pruned on a later download.
    }
  }

  Future<HttpClientResponse> _get(HttpClient client, String path) async {
    final host = Uri.tryParse(_server);
    if (host == null ||
        host.scheme != 'https' ||
        host.host.isEmpty ||
        host.userInfo.isNotEmpty) {
      throw const _UpdateFailure('更新服务尚未配置。');
    }
    final request = await client
        .getUrl(host.resolve(path))
        .timeout(_idleTimeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    return request.close().timeout(_idleTimeout);
  }

  HttpClient _startRequest() {
    return _request = HttpClient()..connectionTimeout = _idleTimeout;
  }

  void _finishRequest(HttpClient client) {
    client.close(force: true);
    if (identical(client, _request)) _request = null;
  }

  Future<void> _check() async {
    setState(() {
      _operation = _Operation.check;
      _release = null;
      _message = null;
      _needsToken = false;
    });
    final client = _startRequest();
    try {
      final installed = await _channel.invokeMapMethod<String, dynamic>(
        'current',
      );
      if (!mounted) return;
      final currentName = installed!['versionName'] as String;
      final currentCode = installed['versionCode'] as int;
      setState(() => _current = currentName);
      _token = installed['readToken'] as String?;
      if (_token == null) {
        setState(() => _needsToken = true);
        return;
      }
      final response = await _get(client, '/latest.json');
      if (response.statusCode == HttpStatus.unauthorized) {
        setState(() => _needsToken = true);
        throw const _UpdateFailure('更新口令无效，请重新输入。');
      }
      if (response.statusCode == HttpStatus.notFound) {
        throw const _UpdateFailure('暂时没有发布可下载的版本。');
      }
      if (response.statusCode != HttpStatus.ok) {
        throw const _UpdateFailure('暂时无法读取更新信息，请重试。');
      }
      final body = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_idleTimeout)) {
        body.add(chunk);
        if (body.length > 32 * 1024) throw const FormatException();
      }
      final release = _Release(jsonDecode(utf8.decode(body.takeBytes())));
      if (mounted) {
        setState(() {
          if (release.code > currentCode) {
            _release = release;
          } else {
            _message = '已是最新版本。';
          }
        });
      }
    } on _UpdateFailure catch (error) {
      if (mounted) setState(() => _message = error.message);
    } catch (_) {
      if (mounted) setState(() => _message = '检查更新失败，请检查网络后重试。');
    } finally {
      _finishRequest(client);
      if (mounted) setState(() => _operation = null);
    }
  }

  Future<void> _saveToken() async {
    final token = _tokenInput.text.trim().toLowerCase();
    if (!_tokenPattern.hasMatch(token)) {
      setState(() => _message = '请输入 48 位更新口令。');
      return;
    }
    setState(() => _operation = _Operation.check);
    try {
      await _channel.invokeMethod<void>('saveReadToken', token);
    } catch (_) {
      if (mounted) {
        setState(() {
          _operation = null;
          _message = '无法保存更新口令，请重试。';
        });
      }
      return;
    }
    if (!mounted) return;
    _tokenInput.clear();
    await _check();
  }

  Future<void> _fetchApk() async {
    final release = _release!;
    setState(() {
      _operation = _Operation.download;
      _message = null;
      _progress = 0;
    });
    final client = _startRequest();
    Directory? directory;
    var received = 0;
    var releaseChanged = false;
    try {
      final response = await _get(
        client,
        '/apk/${release.code}-${release.sha256}.apk',
      );
      if (response.statusCode == HttpStatus.unauthorized ||
          response.statusCode == HttpStatus.preconditionFailed) {
        releaseChanged = true;
        return;
      }
      if (response.statusCode != HttpStatus.ok) {
        throw const _UpdateFailure('暂时无法下载更新，请重试。');
      }
      if (response.contentLength >= 0 &&
          response.contentLength != release.size) {
        throw const _UpdateFailure('下载文件大小有误，请重试。');
      }
      final cache = await _channel.invokeMethod<String>('cacheDirectory');
      directory = await Directory(cache!).createTemp('download-');
      final apk = File('${directory.path}/update.apk');
      final file = await apk.open(mode: FileMode.writeOnly);
      try {
        await for (final chunk in response.timeout(_idleTimeout)) {
          if (!identical(_request, client)) break;
          received += chunk.length;
          if (received > release.size) {
            throw const _UpdateFailure('下载文件大小有误，请重试。');
          }
          await file.writeFrom(chunk);
          if (mounted && received / release.size - _progress >= .01) {
            setState(() => _progress = received / release.size);
          }
        }
      } finally {
        await file.close();
      }
      if (!mounted || !identical(_request, client)) return;
      if (received != release.size ||
          (await sha256.bind(apk.openRead()).single).toString() !=
              release.sha256) {
        throw const _UpdateFailure('安装包校验失败，请重新下载。');
      }
      if (mounted && identical(_request, client)) {
        setState(() {
          _download = directory;
          _apk = apk;
          _message = '已下载，可以安装更新。';
        });
      }
    } on _UpdateFailure catch (error) {
      if (mounted && identical(_request, client)) {
        setState(() => _message = error.message);
      }
    } catch (_) {
      if (mounted && identical(_request, client)) {
        setState(() => _message = '下载失败，请检查网络和车机存储后重试。');
      }
    } finally {
      final cancelled = !identical(_request, client);
      _finishRequest(client);
      if (_download != directory) await _delete(directory);
      if (mounted) {
        if (releaseChanged && !cancelled) {
          await _check();
        } else {
          setState(() {
            if (cancelled) _message = '已取消下载。';
            _operation = null;
          });
        }
      }
    }
  }

  void _cancelDownload() {
    _request?.close(force: true);
    _request = null;
  }

  Future<void> _install() async {
    setState(() {
      _operation = _Operation.install;
      _message = null;
    });
    try {
      final opened = await _channel.invokeMethod<bool>('install', {
        'path': _apk!.path,
        'versionCode': _release!.code,
      });
      if (!mounted) return;
      if (opened == true) {
        _installerOpened = true;
        Navigator.of(context).pop();
      } else {
        setState(() => _message = '允许 DiPlayer 安装应用后，返回这里再次点击安装更新。');
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _message = error.code == 'invalidApk'
              ? '安装包的应用、版本或签名不匹配。'
              : '无法打开系统安装器，请重试。';
        });
      }
    } finally {
      if (mounted) setState(() => _operation = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = _release;
    final downloading = _operation == _Operation.download;
    return PopScope(
      canPop: _operation != _Operation.install,
      child: AlertDialog(
        title: const Text('应用更新'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_current != null) Text('当前版本 $_current'),
                if (_needsToken)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: TextField(
                      controller: _tokenInput,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: const InputDecoration(
                        labelText: '更新口令',
                        helperText: '首次使用时输入 DiPlayer 的更新口令。',
                      ),
                    ),
                  ),
                if (_operation == _Operation.check) const Text('正在检查更新…'),
                if (release != null) ...[
                  Text(
                    '可用版本 ${release.name} · ${(release.size / 1048576).toStringAsFixed(1)} MB',
                  ),
                  if (release.notes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(release.notes),
                    ),
                ],
                if (downloading) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(value: _progress),
                  Text('正在下载 ${(_progress * 100).floor()}%'),
                ],
                if (_message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(_message!),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          if (downloading)
            TextButton(onPressed: _cancelDownload, child: const Text('取消下载'))
          else
            TextButton(
              onPressed: _operation == _Operation.install
                  ? null
                  : () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          if (_operation == null)
            FilledButton(
              onPressed: _needsToken
                  ? _saveToken
                  : _apk != null
                  ? _install
                  : release != null
                  ? _fetchApk
                  : _check,
              child: Text(
                _needsToken
                    ? '保存并检查'
                    : _apk != null
                    ? '安装更新'
                    : release != null
                    ? '下载更新'
                    : '重新检查',
              ),
            ),
        ],
      ),
    );
  }
}

class _UpdateFailure implements Exception {
  const _UpdateFailure(this.message);
  final String message;
}

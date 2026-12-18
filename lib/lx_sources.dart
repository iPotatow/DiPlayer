part of 'kugou_playlist.dart';

class LxEntry {
  const LxEntry(this.name, this.url, {this.enabled = true});
  final String name;
  final String? url;
  final bool enabled;

  LxEntry toggle(bool value) => LxEntry(name, url, enabled: value);
  Map<String, dynamic> toJson() => {
    'name': name,
    'url': url,
    'enabled': enabled,
  };
}

const playerPreferences = MethodChannel('diplayer/preferences');

Future<List<LxEntry>?> readLxEntries() async {
  try {
    final data = await playerPreferences.invokeMapMethod<String, dynamic>(
      'readSources',
    );
    if (data == null) return null;
    final list = _field(data['list']);
    if (list != null) {
      return [
        for (final item in jsonDecode(list) as List)
          LxEntry(
            item['name'] as String,
            item['url'] as String?,
            enabled: item['enabled'] == true,
          ),
      ];
    }
    final urls = <String?>[_field(data['primary']), _field(data['backup'])];
    final order = data['preferred'] == true ? urls.reversed : urls;
    return [
      for (final url in order.whereType<String>().toSet())
        LxEntry(Uri.parse(url).host, url),
      const LxEntry('Hello World', null),
    ];
  } on MissingPluginException {
    return null;
  }
}

Future<void> saveLxEntries(List<LxEntry> entries, {String? removed}) =>
    playerPreferences.invokeMethod<void>('saveSources', {
      'list': jsonEncode(entries),
      'removed': removed,
    });

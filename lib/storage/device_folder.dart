import 'package:flutter/services.dart';

import '../nas/nas_client.dart';

const _channel = MethodChannel('denns/saf');

/// Öffnet die Ordnerauswahl von Android. Android erlaubt der App damit genau
/// den angetippten Ordner. `null` bei Abbruch.
Future<String?> pickDeviceFolder() => _channel.invokeMethod<String>('pick');

/// Der Pfad zur Antwort der Ordnerauswahl, `null`, wenn es keiner ist. Android
/// nennt eine Adresse wie
/// "content://…externalstorage.documents/tree/primary%3AMovies".
String? folderFromPicker(Uri uri) {
  if (uri.host != 'com.android.externalstorage.documents') return null;
  final segments = uri.pathSegments;
  final tree = segments.indexOf('tree');
  if (tree < 0 || tree + 1 >= segments.length) return null;
  final id = segments[tree + 1];
  final colon = id.indexOf(':');
  if (colon < 0) return null;
  final root = switch (id.substring(0, colon)) {
    'primary' => '/storage/emulated/0',
    'home' => '/storage/emulated/0/Documents',
    // Speicherkarte oder USB-Stick.
    final volume => '/storage/$volume',
  };
  final folder = id.substring(colon + 1);
  return folder.isEmpty ? root : '$root/$folder';
}

/// Zugriff auf einen gewählten Ordner. Pfade gelten darin.
class DeviceFolderClient implements NasClient {
  DeviceFolderClient(this.tree);

  final String tree;

  Map<String, Object> _at(String path) => {'tree': tree, 'path': path};

  @override
  Future<List<NasEntry>> list(String path) async {
    final entries = await _channel.invokeListMethod<Map<Object?, Object?>>(
      'list',
      _at(path),
    );
    final base = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
    return [
      for (final e in entries ?? const <Map<Object?, Object?>>[])
        NasEntry(
          name: e['name']! as String,
          path: '$base/${e['name']}',
          isDirectory: e['dir']! as bool,
          size: (e['size']! as num).toInt(),
        ),
    ];
  }

  @override
  Future<int> sizeOf(String path) async => (await sizeOrNull(path)) ?? 0;

  @override
  Future<int?> sizeOrNull(String path) async =>
      (await _channel.invokeMethod<num>('size', _at(path)))?.toInt();

  @override
  Stream<Uint8List> read(String path, int start, int end) async* {
    const chunk = 1 << 20;
    var offset = start;
    while (offset < end) {
      final data = await _channel.invokeMethod<Uint8List>('read', {
        ..._at(path),
        'offset': offset,
        'length': end - offset < chunk ? end - offset : chunk,
      });
      if (data == null || data.isEmpty) return;
      offset += data.length;
      yield data;
    }
  }

  @override
  Future<void> makeDirectories(String path) =>
      _channel.invokeMethod<void>('mkdirs', _at(path));

  @override
  Future<NasWriter> openWrite(String path, {required bool truncate}) async {
    final handle = await _channel.invokeMethod<int>('open', {
      ..._at(path),
      'truncate': truncate,
    });
    return _Writer(handle!);
  }

  @override
  Future<void> rename(String from, String to) =>
      _channel.invokeMethod<void>('rename', {..._at(from), 'to': to});

  @override
  Future<void> delete(String path) =>
      _channel.invokeMethod<void>('delete', _at(path));

  @override
  Future<void> deleteEmptyFolder(String path) =>
      _channel.invokeMethod<void>('deleteEmpty', _at(path));

  @override
  Future<void> close() async {}
}

class _Writer implements NasWriter {
  _Writer(this._handle);

  final int _handle;

  @override
  Future<void> write(Uint8List data, int offset) => _channel.invokeMethod<void>(
    'write',
    {'handle': _handle, 'data': data, 'offset': offset},
  );

  @override
  Future<void> close() =>
      _channel.invokeMethod<void>('close', {'handle': _handle});
}

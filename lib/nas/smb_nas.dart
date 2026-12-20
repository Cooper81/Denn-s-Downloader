import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../storage/device_folder.dart';
import '../storage/storage.dart';
import 'nas.dart';
import 'nas_client.dart';
import 'smb_nas_client.dart';

/// Speicher unter Android: Netzwerkpfade gehen über SMB, selbst gewählte
/// Ordner über die Erlaubnis von Android, der Rest an [FileStorage].
class SmbNas implements NasAccess, Storage {
  SmbNas({
    this.open = SmbNasClient.open,
    this.openTree = DeviceFolderClient.new,
  });

  final NasClient Function(String tree) openTree;

  /// Gewählte Ordner: ihr Pfad und die Erlaubnis von Android dazu.
  var trees = <String, String>{};

  /// Baut eine Verbindung auf, in Tests ohne echtes NAS.
  final Future<NasClient> Function({
    required String host,
    required String username,
    required String password,
  })
  open;

  static const _local = FileStorage();

  final _logins = <String, (String, String)>{};
  final _clients = <String, Future<NasClient>>{};

  @override
  Future<void> connect(NasServer server, String password) async {
    final host = server.host.toLowerCase();
    final login = (server.username, password);
    // Zugangsdaten auch dann merken, wenn das NAS gerade aus ist.
    if (_logins[host] != login) {
      _logins[host] = login;
      await _drop(host);
    }
    try {
      await (await _client(host)).list('/');
    } on Object catch (error) {
      await _drop(host);
      throw NasException(nasErrorText(error));
    }
  }

  @override
  Future<List<String>> shares(NasServer server) async {
    try {
      final client = await _client(server.host.toLowerCase());
      return [for (final e in await client.list('/')) e.name];
    } on Object catch (error) {
      throw NasException(nasErrorText(error));
    }
  }

  Future<NasClient> _client(String host) => _clients.putIfAbsent(host, () {
    final (user, password) = _logins[host] ?? ('', '');
    return open(host: host, username: user, password: password);
  });

  Future<void> _drop(String host) async {
    final client = _clients.remove(host);
    try {
      await (await client)?.close();
    } on Object {
      // War nie verbunden.
    }
  }

  /// "\\host\Freigabe\a" wird zu Server und "/Freigabe/a".
  static (String host, String path) split(String path) {
    final parts = path.split(r'\').where((s) => s.isNotEmpty).toList();
    return (parts.first.toLowerCase(), '/${parts.skip(1).join('/')}');
  }

  /// Der gewählte Ordner, in dem [path] liegt, und der Pfad darin.
  (String tree, String inner)? _inTree(String path) {
    if (isNetworkPath(path)) return null;
    final wanted = path.replaceAll(r'\', '/');
    String? best;
    for (final root in trees.keys) {
      if ((wanted == root || wanted.startsWith('$root/')) &&
          root.length > (best?.length ?? 0)) {
        best = root;
      }
    }
    if (best == null) return null;
    final rest = wanted.substring(best.length);
    return (trees[best]!, rest.isEmpty ? '/' : rest);
  }

  bool _isRemote(String path) => isNetworkPath(path) || _inTree(path) != null;

  /// Führt [run] dort aus, wo [path] liegt. Nach einem Fehler beim NAS wird neu
  /// verbunden.
  Future<T> _on<T>(
    String path,
    Future<T> Function(NasClient client, String path) run,
  ) async {
    final tree = _inTree(path);
    if (tree != null) {
      try {
        return await run(openTree(tree.$1), tree.$2);
      } on Object {
        throw FileSystemException(
          'Der Ordner ist nicht zugänglich. Wähle ihn neu.',
          path,
        );
      }
    }
    final (host, inner) = split(path);
    try {
      return await run(await _client(host), inner);
    } on Object catch (error) {
      await _drop(host);
      throw FileSystemException(nasErrorText(error), path);
    }
  }

  /// Der Pfad innerhalb dessen, was [_on] an die Verbindung gibt.
  String _inner(String path) => _inTree(path)?.$2 ?? split(path).$2;

  @override
  Future<void> createDirectory(String path) => _isRemote(path)
      ? _on(path, (c, s) => c.makeDirectories(s))
      : _local.createDirectory(path);

  @override
  Future<int?> length(String path) => _isRemote(path)
      ? _on(path, (c, s) => c.sizeOrNull(s))
      : _local.length(path);

  @override
  Future<FileWriter> openWrite(String path, {required bool append}) async {
    if (!_isRemote(path)) return _local.openWrite(path, append: append);
    return _on(path, (c, s) async {
      final offset = append ? await c.sizeOrNull(s) ?? 0 : 0;
      return _SmbFile(await c.openWrite(s, truncate: !append), offset, path);
    });
  }

  @override
  Future<void> rename(String from, String to) => _isRemote(from)
      ? _on(from, (c, s) => c.rename(s, _inner(to)))
      : _local.rename(from, to);

  @override
  Future<void> delete(String path) =>
      _isRemote(path) ? _on(path, (c, s) => c.delete(s)) : _local.delete(path);

  @override
  Future<List<({String name, bool isDirectory, int size})>?> list(
    String path,
  ) => _isRemote(path)
      ? _on(
          path,
          (c, s) async => [
            for (final e in await c.list(s))
              (name: e.name, isDirectory: e.isDirectory, size: e.size),
          ],
        )
      : _local.list(path);

  @override
  Future<Uint8List?> read(String path) => _isRemote(path)
      ? _on(path, (c, s) async {
          final size = await c.sizeOrNull(s);
          if (size == null) return null;
          final bytes = BytesBuilder(copy: false);
          await c.read(s, 0, size).forEach(bytes.add);
          return bytes.takeBytes();
        })
      : _local.read(path);

  @override
  Future<void> deleteDirectory(String path) => _isRemote(path)
      // Löscht auch dort nur, wenn wirklich leer.
      ? _on(path, (c, s) => c.deleteEmptyFolder(s))
      : _local.deleteDirectory(path);
}

class _SmbFile implements FileWriter {
  _SmbFile(this._writer, this._offset, this._path);

  final NasWriter _writer;
  final String _path;
  int _offset;

  @override
  Future<void> write(Uint8List data) async {
    await writeAt(data, _offset);
    _offset += data.length;
  }

  @override
  Future<void> writeAt(Uint8List data, int offset) async {
    try {
      await _writer.write(data, offset);
    } on Object catch (error) {
      throw FileSystemException(nasErrorText(error), _path);
    }
  }

  @override
  Future<void> close() async {
    try {
      await _writer.close();
    } on Object catch (error) {
      throw FileSystemException(nasErrorText(error), _path);
    }
  }
}

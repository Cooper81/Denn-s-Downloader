import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:dart_smb2/dart_smb2.dart';

import 'nas_client.dart';

/// Echter Zugriff auf ein NAS über SMB2/3 (libsmb2). Der erste Teil des
/// Pfads ist die Freigabe, je Freigabe gibt es eine eigene Verbindung.
class SmbNasClient implements NasClient {
  SmbNasClient._(this._host, this._user, this._password);

  final String _host;
  final String? _user;
  final String? _password;
  final _pools = <String, Future<Smb2Pool>>{};

  static const _timeout = Duration(seconds: 15);

  /// Prüft die Anmeldung gleich beim Öffnen, damit Fehler sofort sichtbar
  /// werden und nicht erst beim ersten Ordner.
  static Future<SmbNasClient> open({
    required String host,
    required String username,
    required String password,
  }) async {
    final client = SmbNasClient._(
      host,
      username.isEmpty ? null : username,
      password.isEmpty ? null : password,
    );
    await client._shares();
    return client;
  }

  Future<List<Smb2ShareInfo>> _shares() => Smb2Pool.listSharesOn(
    host: _host,
    user: _user,
    password: _password,
    timeout: _timeout,
  );

  Future<Smb2Pool> _pool(String share) {
    final pool = _pools.putIfAbsent(
      share,
      () => Smb2Pool.connect(
        host: _host,
        share: share,
        user: _user,
        password: _password,
        workers: 2,
        timeout: _timeout,
      ),
    );
    // Fehlgeschlagene Verbindungen nicht behalten, damit ein neuer Versuch
    // wirklich neu verbindet.
    unawaited(
      pool.then<void>((_) {}, onError: (Object _) => _pools.remove(share)),
    );
    return pool;
  }

  /// "/Freigabe/Ordner/Datei" -> Freigabe und Pfad darin.
  static (String share, String path) _split(String path) {
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return ('', '');
    return (parts.first, parts.skip(1).join('/'));
  }

  static bool _hidden(String name) =>
      name == '.' ||
      name == '..' ||
      name.startsWith('.') ||
      name.startsWith('@') ||
      name.startsWith('#') ||
      name == r'$RECYCLE.BIN' ||
      name == 'System Volume Information';

  @override
  Future<List<NasEntry>> list(String path) async {
    final (share, inner) = _split(path);
    final entries = <NasEntry>[];
    if (share.isEmpty) {
      for (final s in await _shares()) {
        if (s.isDisk && !s.isHidden && !_hidden(s.name)) {
          entries.add(
            NasEntry(name: s.name, path: '/${s.name}', isDirectory: true),
          );
        }
      }
    } else {
      final base = path.endsWith('/')
          ? path.substring(0, path.length - 1)
          : path;
      for (final e in await (await _pool(share)).listDirectory(inner)) {
        if (_hidden(e.name)) continue;
        entries.add(
          NasEntry(
            name: e.name,
            path: '$base/${e.name}',
            isDirectory: e.isDirectory,
            size: e.size,
          ),
        );
      }
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  @override
  Future<int> sizeOf(String path) async {
    final (share, inner) = _split(path);
    return (await (await _pool(share)).stat(inner)).size;
  }

  @override
  Stream<Uint8List> read(String path, int start, int end) async* {
    final (share, inner) = _split(path);
    final pool = await _pool(share);
    const chunk = 1 << 20;
    // Einzeln nacheinander wäre das Netz die meiste Zeit unbenutzt und das
    // Bild käme nicht hinterher. Deshalb sind mehrere Blöcke unterwegs.
    const ahead = 4;
    final pending = Queue<Future<Uint8List>>();
    var offset = start;
    while (true) {
      while (pending.length < ahead && offset < end) {
        final length = end - offset < chunk ? end - offset : chunk;
        pending.add(
          pool.readFileRange(inner, offset: offset, length: length)
            // Bricht der Player ab, will niemand mehr den Fehler hören.
            ..ignore(),
        );
        offset += length;
      }
      if (pending.isEmpty) return;
      final bytes = await pending.removeFirst();
      if (bytes.isEmpty) return;
      yield bytes;
    }
  }

  @override
  Future<void> makeDirectories(String path) async {
    final (share, inner) = _split(path);
    if (share.isEmpty || inner.isEmpty) return;
    await (await _pool(share)).mkdir(inner, recursive: true);
  }

  @override
  Future<int?> sizeOrNull(String path) async {
    final (share, inner) = _split(path);
    final pool = await _pool(share);
    return await pool.exists(inner) ? (await pool.stat(inner)).size : null;
  }

  @override
  Future<NasWriter> openWrite(String path, {required bool truncate}) async {
    final (share, inner) = _split(path);
    final pool = await _pool(share);
    return _SmbWriter(
      pool,
      await pool.openFileWrite(inner, truncate: truncate),
    );
  }

  @override
  Future<void> rename(String from, String to) async {
    final (share, innerFrom) = _split(from);
    final (_, innerTo) = _split(to);
    await (await _pool(share)).rename(innerFrom, innerTo, overwrite: true);
  }

  @override
  Future<void> delete(String path) async {
    final (share, inner) = _split(path);
    final pool = await _pool(share);
    if (await pool.exists(inner)) await pool.deleteFile(inner);
  }

  /// Was NAS und Rechner von selbst in Ordner legen.
  static const _leftovers = {'@eadir', '.ds_store', 'thumbs.db', 'desktop.ini'};

  @override
  Future<void> deleteEmptyFolder(String path) async {
    final (share, inner) = _split(path);
    // Die Freigabe selbst bleibt immer.
    if (share.isEmpty || inner.isEmpty) return;
    final pool = await _pool(share);
    if (!await pool.exists(inner)) return;
    final entries = [
      for (final e in await pool.listDirectory(inner))
        if (e.name != '.' && e.name != '..') e,
    ];
    if (entries.any((e) => !_leftovers.contains(e.name.toLowerCase()))) return;
    for (final e in entries) {
      final child = '$inner/${e.name}';
      if (e.isDirectory) {
        await pool.rmdir(child, recursive: true);
      } else {
        await pool.deleteFile(child);
      }
    }
    // Ohne "recursive" lehnt das NAS einen doch nicht leeren Ordner ab.
    await pool.rmdir(inner);
  }

  @override
  Future<void> close() async {
    final pools = _pools.values.toList();
    _pools.clear();
    for (final pool in pools) {
      try {
        await (await pool).disconnect();
      } on Object {
        // Schon getrennt.
      }
    }
  }
}

class _SmbWriter implements NasWriter {
  _SmbWriter(this._pool, this._handle);

  final Smb2Pool _pool;
  final Smb2PoolHandle _handle;

  @override
  Future<void> write(Uint8List data, int offset) =>
      _pool.writeToHandle(_handle, data, offset: offset);

  @override
  Future<void> close() => _pool.closeHandle(_handle);
}

/// Verständliche Meldung zu einem Verbindungsfehler.
String nasErrorText(Object? error) {
  if (error is Smb2Exception) {
    switch (error.type) {
      case Smb2ErrorType.auth:
        return 'Das NAS hat die Anmeldung abgelehnt. Prüfe Benutzername und '
            'Passwort.';
      case Smb2ErrorType.notFound:
        return 'Die Freigabe oder der Ordner wurde nicht gefunden.';
      default:
        break;
    }
  }
  return 'Verbindung zum NAS fehlgeschlagen. Prüfe Adresse, Freigabe und '
      'Passwort.';
}

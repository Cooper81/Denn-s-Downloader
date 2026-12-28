import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Netzwerkpfade ("\\NAS\Freigabe\...") werden auf jedem System wie unter
/// Windows geschrieben.
bool isNetworkPath(String path) => path.startsWith(r'\\');

p.Context contextOf(String path) => isNetworkPath(path) ? p.windows : p.context;

/// Schreibt in eine Datei, fortlaufend oder an einer bestimmten Stelle.
abstract class FileWriter {
  Future<void> write(Uint8List data);
  Future<void> writeAt(Uint8List data, int offset);
  Future<void> close();
}

/// Wo Downloads landen. Alle Fehler sind [FileSystemException].
abstract class Storage {
  /// Legt den Ordner samt Elternordnern an.
  Future<void> createDirectory(String path);

  /// Größe der Datei oder `null`, wenn es sie nicht gibt.
  Future<int?> length(String path);

  Future<FileWriter> openWrite(String path, {required bool append});

  /// Benennt um und ersetzt eine vorhandene Datei.
  Future<void> rename(String from, String to);

  /// Eine fehlende Datei ist kein Fehler.
  Future<void> delete(String path);

  /// Namen im Ordner oder `null`, wenn es ihn nicht gibt.
  Future<List<({String name, bool isDirectory, int size})>?> list(String path);

  /// Inhalt einer kleinen Datei wie eines Covers, `null`, wenn sie fehlt.
  Future<Uint8List?> read(String path);

  /// Entfernt den leeren Ordner.
  Future<void> deleteDirectory(String path);
}

/// Gewöhnliche Dateien, unter Windows auch Netzwerkpfade.
class FileStorage implements Storage {
  const FileStorage();

  @override
  Future<void> createDirectory(String path) =>
      Directory(path).create(recursive: true);

  @override
  Future<int?> length(String path) async {
    final file = File(path);
    return await file.exists() ? file.length() : null;
  }

  @override
  Future<FileWriter> openWrite(String path, {required bool append}) async =>
      _Writer(
        await File(path).open(mode: append ? FileMode.append : FileMode.write),
      );

  @override
  Future<void> rename(String from, String to) async {
    if (await File(to).exists()) await File(to).delete();
    await File(from).rename(to);
  }

  @override
  Future<void> delete(String path) async {
    if (await File(path).exists()) await File(path).delete();
  }

  @override
  Future<List<({String name, bool isDirectory, int size})>?> list(
    String path,
  ) async {
    final directory = Directory(path);
    if (!await directory.exists()) return null;
    return [
      await for (final entry in directory.list())
        (
          name: p.basename(entry.path),
          isDirectory: entry is Directory,
          size: entry is File ? await entry.length() : 0,
        ),
    ];
  }

  @override
  Future<Uint8List?> read(String path) async {
    final file = File(path);
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<void> deleteDirectory(String path) async {
    // Vorschaubilder, die ein NAS selbst anlegt.
    final thumbnails = Directory(contextOf(path).join(path, '@eaDir'));
    if (await thumbnails.exists()) await thumbnails.delete(recursive: true);
    await Directory(path).delete();
  }
}

class _Writer implements FileWriter {
  _Writer(this._file);

  final RandomAccessFile _file;

  @override
  Future<void> write(Uint8List data) => _file.writeFrom(data);

  @override
  Future<void> writeAt(Uint8List data, int offset) async {
    await _file.setPosition(offset);
    await _file.writeFrom(data);
  }

  @override
  Future<void> close() => _file.close();
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../nas/nas.dart';
import '../storage/storage.dart';
import 'download_item.dart';

/// Lädt nacheinander, damit Anbieter mit nur einer Verbindung nicht blockieren,
/// und setzt abgebrochene Downloads dort fort, wo sie endeten. Bis zum Ende
/// heißt die Datei ".part".
class DownloadManager extends ChangeNotifier {
  DownloadManager({
    required this.stateFile,
    required this.resolveUri,
    this.onBusy,
    this.prepare,
    this.fallbackFolder,
    this.connections,
    this.describe,
    this.chunkSize = 8 << 20,
    this.storage = const FileStorage(),
    this.retryDelay = const Duration(minutes: 1),
    Dio? dio,
  }) : _dio =
           dio ??
           // Kommt nichts mehr, soll der Download scheitern und neu beginnen
           // statt für immer zu hängen.
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(seconds: 60),
               headers: {'User-Agent': 'DennsDownloader'},
             ),
           );

  /// Hier merkt sich die App die Liste.
  final File stateFile;
  final Storage storage;

  /// Adresse zum Laden. Sie enthält die Zugangsdaten und wird nie gespeichert.
  final Uri Function(DownloadItem item) resolveUri;

  /// Meldet, ob gerade geladen wird, um den Ruhezustand zu verhindern.
  final void Function(bool busy)? onBusy;
  final Duration retryDelay;

  /// Läuft vor jedem Download, etwa um am NAS anzumelden.
  final Future<void> Function(String path)? prepare;

  /// Wohin ein Titel geht, dessen NAS nicht erreichbar ist.
  final Future<String> Function(bool episode)? fallbackFolder;

  /// Je Freigabe, ob sie eben erreichbar war. Sonst wartete jede Folge einer
  /// Staffel erneut auf ein ausgeschaltetes NAS.
  final _reached = <String, ({DateTime time, bool ok})>{};
  final Dio _dio;

  /// Alle zehn Minuten reicht das für gut einen Tag ohne Fortschritt.
  /// Beschreibungsdateien zu einem Titel: Pfad und Inhalt.
  final Future<Map<String, String>> Function(DownloadItem item)? describe;

  /// Verbindungen je Download, ohne Angabe eine.
  final int Function()? connections;

  /// Stückgröße beim Laden mit mehreren Verbindungen.
  int chunkSize;

  static const maxRetries = 150;
  static const _waits = [1, 1, 2, 5, 10];
  static const _block = 1 << 20;
  static const _imageTypes = ['jpg', 'jpeg', 'png', 'webp'];

  var _items = <DownloadItem>[];
  List<DownloadItem> get items => _items;

  String? _active;
  CancelToken? _cancel;
  Future<void> _run = Future.value();
  Future<void> _saving = Future.value();

  /// Die noch ausstehenden Bilder.
  Future<void> _pictures = Future.value();
  final _stopPictures = CancelToken();
  final _retries = <String, int>{};
  final _failedAt = <String, int>{};
  final _timers = <String, Timer>{};
  ({DateTime time, int bytes, double speed})? _speed;
  bool _disposed = false;

  DownloadItem? find(String key) =>
      _items.where((i) => i.key == key).firstOrNull;

  /// Byte je Sekunde des laufenden Downloads.
  double? speedOf(String key) {
    final speed = _speed?.speed ?? 0;
    return _active == key && speed > 0 ? speed : null;
  }

  bool willRetry(String key) => _timers.containsKey(key);

  Future<void> load() async {
    try {
      if (await stateFile.exists()) {
        final json = jsonDecode(await stateFile.readAsString());
        _items = [
          if (json is List)
            for (final entry in json) ?DownloadItem.fromJson(entry),
        ];
      }
    } on Object {
      // Eine beschädigte Liste darf den Start nicht verhindern.
      _items = [];
    }
    for (final item in _items) {
      if (item.state == DownloadState.failed) _retryLater(item.key);
    }
    _changed();
    _next();
  }

  /// Reiht die Titel ein. Vorhandene, nicht fertige Einträge werden fortgesetzt.
  Future<void> enqueue(List<DownloadItem> added) async {
    final list = [..._items];
    for (final item in added) {
      final index = list.indexWhere((i) => i.key == item.key);
      if (index < 0) {
        list.add(item);
      } else if (list[index].state == DownloadState.done &&
          await _missing(list[index].path)) {
        // Die Datei wurde inzwischen gelöscht oder verschoben: neu laden.
        list[index] = item;
      } else if (list[index].state != DownloadState.done &&
          list[index].state != DownloadState.running) {
        _forgetRetry(item.key);
        list[index] = list[index].copyWith(state: DownloadState.waiting);
      }
    }
    _items = list;
    // Erst die Bilder, auch die der wartenden Folgen, danach die Videos.
    for (final item in added) {
      _queuePictures(item.key);
    }
    _changed();
    await _save();
    _next();
  }

  Future<bool> _missing(String path) async {
    try {
      return await storage.length(path) == null;
    } on FileSystemException {
      // Nicht erreichbar: lieber nichts neu laden.
      return false;
    }
  }

  Future<bool> _reachable(String path) async {
    final share = contextOf(path).split(path).first.toLowerCase();
    final last = _reached[share];
    if (last != null &&
        DateTime.now().difference(last.time) < const Duration(seconds: 30)) {
      return last.ok;
    }
    var ok = true;
    try {
      await prepare?.call(path);
      await storage.createDirectory(contextOf(path).dirname(path));
    } on NasException {
      ok = false;
    } on FileSystemException {
      ok = false;
    }
    _reached[share] = (time: DateTime.now(), ok: ok);
    return ok;
  }

  /// Ist das NAS nicht erreichbar, zieht ein noch nicht begonnener Download
  /// auf das Gerät um. Angefangene bleiben und werden dort fortgesetzt.
  Future<void> _avoidLostNas(String key) async {
    final item = find(key);
    final folder = fallbackFolder;
    if (item == null ||
        folder == null ||
        item.received > 0 ||
        item.state == DownloadState.done ||
        !isNetworkPath(item.path) ||
        await _reachable(item.path)) {
      return;
    }
    final target = await folder(item.isEpisode);
    // Inzwischen kann er angehalten oder entfernt worden sein.
    _update(
      key,
      (i) => i.received > 0 || !isNetworkPath(i.path) ? i : i.movedTo(target),
    );
    await _save();
  }

  void _queuePictures(String key) {
    _pictures = _pictures.then((_) async {
      if (!_disposed) await _avoidLostNas(key);
      final item = find(key);
      // Inzwischen gelöscht oder fertig geladen?
      if (_disposed || item == null || item.state == DownloadState.done) return;
      await _saveImages(item);
    });
  }

  /// Währenddessen kommen oft noch Folgen dazu.
  Future<void> _waitPictures() async {
    Future<void> pictures;
    do {
      pictures = _pictures;
      await pictures;
    } while (!identical(pictures, _pictures));
  }

  Future<void> pause(String key) async {
    if (_active == key) _cancel?.cancel();
    _forgetRetry(key);
    _update(
      key,
      (i) => i.state == DownloadState.done
          ? i
          : i.copyWith(state: DownloadState.paused),
    );
    await _save();
  }

  Future<void> resume(String key) async {
    // Von Hand gestartet: Die Versuche zählen von vorn.
    _forgetRetry(key);
    _update(
      key,
      (i) => i.state == DownloadState.done || i.state == DownloadState.running
          ? i
          : i.copyWith(state: DownloadState.waiting),
    );
    await _save();
    _next();
  }

  /// Alles auf einmal, sonst begänne beim Anhalten schon der nächste.
  Future<void> pauseAll() async {
    for (final item in _items) {
      _forgetRetry(item.key);
    }
    _items = [
      for (final i in _items)
        i.state == DownloadState.done
            ? i
            : i.copyWith(state: DownloadState.paused),
    ];
    _cancel?.cancel();
    _changed();
    await _save();
  }

  Future<void> resumeAll() async {
    for (final item in _items) {
      if (item.state != DownloadState.done) await resume(item.key);
    }
  }

  /// Entfernt den Eintrag. Eine angefangene Datei wird immer gelöscht, eine
  /// fertige nur mit [deleteFile].
  Future<void> remove(String key, {bool deleteFile = false}) async {
    final item = find(key);
    if (item == null) return;
    final running = _active == key;
    if (running) _cancel?.cancel();
    _forgetRetry(key);
    _items = [
      for (final i in _items)
        if (i.key != key) i,
    ];
    _changed();
    await _save();
    // Windows löscht keine geöffnete Datei.
    if (running) await _run;
    // Kein Bild soll nach dem Aufräumen noch ankommen.
    await _pictures;
    // Ein anderes Profil kann dasselbe Ziel haben, dann bleiben die Dateien.
    if (_items.any((i) => i.path == item.path)) return;
    try {
      await storage.delete(item.partPath);
      // Folgenbild und Beschreibung gehören allein zu dieser Datei.
      if (item.state != DownloadState.done || deleteFile) {
        final path = contextOf(item.path);
        await storage.delete('${path.withoutExtension(item.path)}.nfo');
        // Auch das "-poster", mit dem Denn's IPTV Folgen bebildert hat.
        for (final picture in ['-thumb', '-poster']) {
          for (final type in _imageTypes) {
            await storage.delete(
              '${path.withoutExtension(item.path)}$picture.$type',
            );
          }
        }
      }
      if (deleteFile && item.state == DownloadState.done) {
        await storage.delete(item.path);
      }
      if (item.state != DownloadState.done || deleteFile) {
        await _tidy(item);
      }
    } on FileSystemException {
      // Nicht erreichbar: Der Eintrag ist trotzdem weg.
    }
  }

  /// Nimmt alles eines gelöschten Profils heraus, was nicht fertig ist.
  Future<void> dropProfile(int profile) async {
    final open = [
      for (final i in _items)
        if (i.profile == profile && i.state != DownloadState.done) i.key,
    ];
    // Erst anhalten, sonst begänne beim Entfernen schon der nächste davon.
    for (final key in open) {
      _forgetRetry(key);
      _update(key, (i) => i.copyWith(state: DownloadState.paused));
    }
    for (final key in open) {
      await remove(key);
    }
  }

  /// Gleicht die fertigen Einträge mit dem ab, was in [folders] liegt: Neues
  /// kommt dazu, Verschwundenes geht.
  Future<void> syncFolders(
    List<String> folders,
    List<DownloadItem> found, {
    required Set<String> known,
  }) async {
    String norm(String path) => path.toLowerCase();
    final there = {for (final item in found) norm(item.path)};
    final list = [
      for (final item in _items)
        if (item.state != DownloadState.done ||
            // Erst während des Lesens fertig geworden.
            !known.contains(item.key) ||
            there.contains(norm(item.path)) ||
            !folders.any((f) => norm(item.path).startsWith('${norm(f)}\\')))
          item,
    ];
    final keys = {for (final item in list) item.key};
    final paths = {for (final item in list) norm(item.path)};
    for (final item in found) {
      if (paths.contains(norm(item.path)) || !keys.add(item.key)) continue;
      list.add(item);
    }
    _items = list;
    _changed();
    await _save();
  }

  /// Entfernt mehrere auf einmal. Vorher werden alle angehalten, sonst begänne
  /// beim Entfernen des einen schon der nächste.
  Future<void> removeAll(List<String> keys, {bool deleteFile = false}) async {
    for (final key in keys) {
      _forgetRetry(key);
      _update(
        key,
        (i) => i.state == DownloadState.done
            ? i
            : i.copyWith(state: DownloadState.paused),
      );
    }
    for (final key in keys) {
      await remove(key, deleteFile: deleteFile);
    }
  }

  Future<void> clearDone() async {
    _items = [
      for (final i in _items)
        if (i.state != DownloadState.done) i,
    ];
    _changed();
    await _save();
  }

  /// Reste, mit denen ein Ordner nichts mehr enthält: Bilder, Beschreibungen
  /// und was Windows oder das NAS selbst anlegen.
  static bool _isLeftover(({String name, bool isDirectory, int size}) entry) {
    final name = entry.name.toLowerCase();
    if (entry.isDirectory) return name == '@eadir';
    return name == 'thumbs.db' ||
        name == 'desktop.ini' ||
        name == '.ds_store' ||
        name.endsWith('.nfo') ||
        _imageTypes.any((type) => name.endsWith('.$type'));
  }

  static final _seasonFolder = RegExp(r'^(Staffel \d+|Specials)$');

  /// Räumt die Ordner eines gelöschten Titels weg, sobald darin nur noch
  /// Bilder und Beschreibungen liegen. Videos, angefangene Downloads und
  /// andere Dateien halten den Ordner.
  Future<void> _tidy(DownloadItem item) async {
    final path = contextOf(item.path);
    final file = path.basename(item.path).toLowerCase();
    var folder = path.dirname(item.path);
    final levels = item.isEpisode ? 2 : 1;
    for (var level = 0; level < levels; level++) {
      final name = path.basename(folder);
      // Nur eigene Ordner des Titels, nie der gewählte Ordner für Filme oder
      // Serien, falls eine Datei direkt darin liegt.
      final own = item.isEpisode && level == 0
          ? _seasonFolder.hasMatch(name)
          : file.startsWith(name.toLowerCase());
      if (!own) return;
      final rest = await storage.list(folder);
      if (rest == null || !rest.every(_isLeftover)) return;
      for (final entry in rest) {
        if (!entry.isDirectory) {
          await storage.delete(path.join(folder, entry.name));
        }
      }
      await storage.deleteDirectory(folder);
      folder = path.dirname(folder);
    }
  }

  void _next() {
    if (_active != null || _disposed) return;
    final item = _items
        .where((i) => i.state == DownloadState.waiting)
        .firstOrNull;
    if (item == null) {
      // Aus dem Hintergrund ließe er sich später nicht neu starten.
      onBusy?.call(_timers.isNotEmpty);
      return;
    }
    _active = item.key;
    _speed = null;
    onBusy?.call(true);
    final cancel = _cancel = CancelToken();
    _run = _download(item, cancel).whenComplete(() {
      _active = null;
      _next();
    });
  }

  Future<void> _download(DownloadItem item, CancelToken cancel) async {
    final key = item.key;
    FileWriter? file;
    var received = 0;
    // Empfangen, aber noch nicht geschrieben.
    final buffer = BytesBuilder(copy: false);
    // Liste aus einer früheren Sitzung: die fehlenden Bilder zuerst.
    for (final waiting in _items) {
      if (waiting.state == DownloadState.waiting) _queuePictures(waiting.key);
    }
    await _waitPictures();
    if (cancel.isCancelled) return;
    item = find(key) ?? item;
    _update(key, (i) => i.copyWith(state: DownloadState.running));
    try {
      await prepare?.call(item.path);
      await storage.createDirectory(contextOf(item.path).dirname(item.path));
      final partial = await storage.length(item.partPath);

      // Schon vorhanden, etwa aus einer früheren Liste.
      if (partial == null) {
        final size = await storage.length(item.path);
        if (size != null && size > 0) {
          _finish(key, size);
          return;
        }
      }
      if (cancel.isCancelled) return;

      // Einmal in Stücken begonnen, geht es auch so weiter: Die Teildatei hat
      // dann Lücken. Ohne Teildatei zählen alte Stücke nicht.
      if (partial == null && item.parts.isNotEmpty) {
        item = item.copyWith(parts: '');
        _update(key, (i) => i.copyWith(parts: ''));
      }
      final parallel = (connections?.call() ?? 1).clamp(1, 4);
      if (parallel > 1 || item.parts.isNotEmpty) {
        final total = await _rangeTotal(item, cancel);
        if (cancel.isCancelled) return;
        if (total != null &&
            (total >= 2 * chunkSize || item.parts.isNotEmpty)) {
          await _downloadChunks(item, total, partial, parallel, cancel);
          if (cancel.isCancelled) return;
          await storage.rename(item.partPath, item.path);
          _finish(key, total);
          return;
        }
        // Ohne Teilabrufe lassen sich die Lücken nicht füllen: von vorn.
        if (item.parts.isNotEmpty) {
          await storage.delete(item.partPath);
          _update(key, (i) => i.copyWith(parts: ''));
          throw const _Failure('Der Anbieter setzt nicht mehr fort.');
        }
      }
      var offset = partial ?? 0;
      final response = await _dio.getUri<ResponseBody>(
        resolveUri(item),
        cancelToken: cancel,
        options: Options(
          responseType: ResponseType.stream,
          headers: {if (offset > 0) 'Range': 'bytes=$offset-'},
          validateStatus: (s) => s == 200 || s == 206 || s == 416,
        ),
      );
      final range = response.headers.value('content-range') ?? '';
      final rangeTotal = int.tryParse(
        range.substring(range.lastIndexOf('/') + 1),
      );
      if (response.statusCode == 416) {
        await response.data!.stream.listen(null).cancel();
        if (offset > 0 && rangeTotal == offset) {
          await storage.rename(item.partPath, item.path);
          _finish(key, offset);
          return;
        }
        // Die Teildatei passt nicht mehr zum Angebot: von vorn.
        await storage.delete(item.partPath);
        throw const _Failure('Die angefangene Datei passte nicht mehr.');
      }
      final type = response.headers.value(Headers.contentTypeHeader) ?? '';
      if (type.contains('text/html') || type.contains('json')) {
        await response.data!.stream.listen(null).cancel();
        throw const _Failure(
          'Der Anbieter schickt statt des Videos eine Meldung. Oft ist schon '
          'ein anderer Stream auf diesem Konto aktiv.',
        );
      }
      // Antwortet der Server mit allem, beginnt die Datei von vorn.
      final resumed = response.statusCode == 206;
      if (resumed && !range.startsWith('bytes $offset-')) {
        await response.data!.stream.listen(null).cancel();
        await storage.delete(item.partPath);
        throw const _Failure('Der Anbieter setzt an falscher Stelle fort.');
      }
      if (!resumed) offset = 0;
      final length = int.tryParse(
        response.headers.value(Headers.contentLengthHeader) ?? '',
      );
      final total =
          (resumed ? rangeTotal : null) ??
          (length == null ? 0 : length + offset);

      file = await storage.openWrite(item.partPath, append: resumed);
      received = offset;
      _update(key, (i) => i.copyWith(total: total, received: received));
      // Das Warten auf den Schreibvorgang bremst auch den Empfang, so sammelt
      // sich bei einem langsamen NAS nichts im Speicher an.
      await for (final chunk in response.data!.stream) {
        if (cancel.isCancelled) break;
        buffer.add(chunk);
        received += chunk.length;
        if (buffer.length >= _block) await file.write(buffer.takeBytes());
        _progress(key, received);
      }
      if (buffer.isNotEmpty) await file.write(buffer.takeBytes());
      await file.close();
      file = null;
      if (cancel.isCancelled) return;
      if (received == 0 || (total > 0 && received < total)) {
        throw const _Failure('Die Verbindung brach vorzeitig ab.');
      }
      await storage.rename(item.partPath, item.path);
      _finish(key, received);
    } on Object catch (error) {
      // Anhalten und Entfernen setzen den Zustand selbst.
      if (!cancel.isCancelled) _fail(key, _describe(error), received);
    } finally {
      try {
        // Auch nach einem Abbruch behalten, was schon da ist.
        if (buffer.isNotEmpty) await file?.write(buffer.takeBytes());
        await file?.close();
      } on FileSystemException {
        // Die Verbindung zum NAS ist weg.
      }
      if (find(key) != null && received > 0) {
        _update(
          key,
          (i) => i.state == DownloadState.done
              ? i
              : i.copyWith(received: received),
        );
      }
      await _save();
    }
  }

  void _finish(String key, int size) {
    _retries.remove(key);
    _failedAt.remove(key);
    _update(
      key,
      (i) => i.copyWith(state: DownloadState.done, received: size, total: size),
    );
  }

  /// Die Größe der Datei, wenn der Anbieter Teilabrufe kennt.
  Future<int?> _rangeTotal(DownloadItem item, CancelToken cancel) async {
    final response = await _dio.getUri<ResponseBody>(
      resolveUri(item),
      cancelToken: cancel,
      options: Options(
        responseType: ResponseType.stream,
        headers: {'Range': 'bytes=0-0'},
        validateStatus: (s) => s == 200 || s == 206,
      ),
    );
    await response.data!.stream.listen((_) {}).cancel();
    if (response.statusCode != 206) return null;
    final range = response.headers.value('content-range') ?? '';
    return int.tryParse(range.substring(range.lastIndexOf('/') + 1));
  }

  /// Lädt die Datei in Stücken über mehrere Verbindungen. Lehnt der Anbieter
  /// eine weitere ab, hört diese auf und die anderen machen weiter.
  Future<void> _downloadChunks(
    DownloadItem item,
    int total,
    int? partial,
    int parallel,
    CancelToken cancel,
  ) async {
    final key = item.key;
    final size = chunkSize;
    final count = (total + size - 1) ~/ size;
    int lengthOf(int index) => index == count - 1 ? total - index * size : size;
    final done = <int>{
      if (partial != null)
        for (final text in item.parts.split(','))
          if (int.tryParse(text) case final index? when index < count) index,
    };
    // Eine Teildatei aus einem Lauf mit einer Verbindung: ganze Stücke zählen.
    if (partial != null && item.parts.isEmpty) {
      done.addAll([for (var i = 0; i < partial ~/ size; i++) i]);
    }
    final open = [
      for (var i = 0; i < count; i++)
        if (!done.contains(i)) i,
    ];
    var received = done.fold<int>(0, (sum, i) => sum + lengthOf(i));
    String list() => (done.toList()..sort()).join(',');
    // Vor dem ersten Schreiben merken: Ab jetzt kann die Datei Lücken haben.
    _update(
      key,
      (i) => i.copyWith(total: total, received: received, parts: '${list()},'),
    );
    await _save();
    final file = await storage.openWrite(
      item.partPath,
      append: partial != null,
    );
    // Nie zwei Schreibvorgänge gleichzeitig auf dieselbe Datei.
    var writing = Future<void>.value();
    Future<void> write(Uint8List data, int offset) {
      final next = writing.then((_) => file.writeAt(data, offset));
      writing = next.then((_) {}, onError: (Object _) {});
      return next;
    }

    var workers = 0;
    var failures = 0;
    Future<void> work() async {
      while (open.isNotEmpty && !cancel.isCancelled) {
        final index = open.removeAt(0);
        final start = index * size;
        final end = start + lengthOf(index);
        var position = start;
        var got = 0;
        try {
          final response = await _dio.getUri<ResponseBody>(
            resolveUri(item),
            cancelToken: cancel,
            options: Options(
              responseType: ResponseType.stream,
              headers: {'Range': 'bytes=$start-${end - 1}'},
              validateStatus: (s) => s == 206,
            ),
          );
          final buffer = BytesBuilder(copy: false);
          Future<void> flush() async {
            if (buffer.isEmpty) return;
            final data = buffer.takeBytes();
            final offset = position;
            position += data.length;
            await write(data, offset);
          }

          await for (final chunk in response.data!.stream) {
            final room = end - start - got;
            if (cancel.isCancelled || room <= 0) break;
            final data = chunk.length > room
                ? Uint8List.sublistView(chunk, 0, room)
                : chunk;
            buffer.add(data);
            got += data.length;
            received += data.length;
            if (buffer.length >= _block) await flush();
            _progress(key, received);
          }
          await flush();
          if (cancel.isCancelled) return;
          if (position < end) {
            throw const _Failure('Die Verbindung brach vorzeitig ab.');
          }
          done.add(index);
          _update(key, (i) => i.copyWith(parts: '${list()},'));
          await _save();
        } on Object {
          received -= got;
          open.insert(0, index);
          if (cancel.isCancelled || workers > 1) return;
          if (++failures > 3) rethrow;
          await Future<void>.delayed(Duration(milliseconds: 500 * failures));
        }
      }
    }

    try {
      // Stücke, die eine aufgegebene Verbindung zurückgelegt hat, holt eine
      // weitere Runde.
      var first = true;
      while (open.isNotEmpty && !cancel.isCancelled) {
        final lanes = first ? parallel : 1;
        first = false;
        await Future.wait([
          for (var i = 0; i < lanes; i++)
            () async {
              workers++;
              try {
                await work();
              } finally {
                workers--;
              }
            }(),
        ]);
      }
    } finally {
      await writing;
      try {
        await file.close();
      } on FileSystemException {
        // Die Verbindung zum NAS ist weg.
      }
      // Gezählt wird nur, was in ganzen Stücken da ist.
      final kept = done.fold<int>(0, (sum, i) => sum + lengthOf(i));
      _update(
        key,
        (i) => i.state == DownloadState.done ? i : i.copyWith(received: kept),
      );
    }
  }

  /// Fehlertexte ohne Adresse, in ihr steht das Passwort.
  static String _describe(Object error) => switch (error) {
    _Failure(:final message) => message,
    NasException(:final message) => 'NAS: $message',
    FileSystemException(:final osError) =>
      'Speichern nicht möglich: ${osError?.message.trim() ?? 'Ordner nicht '
              'erreichbar'}',
    DioException(response: Response(:final statusCode?)) =>
      switch (statusCode) {
        401 || 403 || 456 || 458 || 509 =>
          'Der Anbieter lehnt ab ($statusCode). Vielleicht läuft schon ein '
              'anderer Stream auf diesem Konto.',
        404 => 'Beim Anbieter nicht gefunden (404).',
        _ => 'Der Anbieter meldet einen Fehler ($statusCode).',
      },
    DioException() => 'Keine Verbindung zum Anbieter.',
    _ => 'Unerwarteter Fehler.',
  };

  void _fail(String key, String message, int received) {
    final item = find(key);
    if (item == null) return;
    _update(
      key,
      (i) => i.copyWith(state: DownloadState.failed, error: message),
    );
    // Ging es seit dem letzten Fehler voran, zählen die Versuche von vorn.
    if (received > (_failedAt[key] ?? 0)) _retries.remove(key);
    _failedAt[key] = received;
    _retryLater(key);
  }

  void _retryLater(String key) {
    final tries = _retries[key] ?? 0;
    if (tries >= maxRetries || _disposed) return;
    _retries[key] = tries + 1;
    _timers[key]?.cancel();
    _timers[key] = Timer(
      retryDelay * _waits[tries.clamp(0, _waits.length - 1)],
      () {
        _timers.remove(key);
        if (_disposed || find(key)?.state != DownloadState.failed) return;
        _update(key, (i) => i.copyWith(state: DownloadState.waiting));
        _next();
      },
    );
  }

  void _forgetRetry(String key) {
    _retries.remove(key);
    _timers.remove(key)?.cancel();
  }

  DateTime _shown = DateTime(0);

  void _progress(String key, int received) {
    final now = DateTime.now();
    final last = _speed;
    if (last == null) {
      _speed = (time: now, bytes: received, speed: 0);
    } else {
      final ms = now.difference(last.time).inMilliseconds;
      if (ms >= 700) {
        final current = (received - last.bytes) * 1000 / ms;
        // Geglättet, sonst springt die Anzeige.
        final speed = last.speed == 0
            ? current
            : last.speed * 0.6 + current * 0.4;
        _speed = (time: now, bytes: received, speed: speed);
      }
    }
    if (now.difference(_shown).inMilliseconds >= 300) {
      _shown = now;
      _update(
        key,
        (i) => i.state == DownloadState.running
            ? i.copyWith(received: received)
            : i,
      );
    }
  }

  /// Die Bilder sind nur eine Zugabe, Fehler stören den Download nicht.
  Future<void> _saveImages(DownloadItem item) async {
    try {
      await prepare?.call(item.path);
    } on Object {
      // NAS nicht erreichbar: Das meldet gleich der Download selbst.
      return;
    }
    await _saveImage(item.poster, item.posterPath);
    await _saveImage(item.thumb, item.thumbPath);
    await _saveDescriptions(item);
  }

  /// Die Beschreibung ist wie die Bilder nur eine Zugabe.
  Future<void> _saveDescriptions(DownloadItem item) async {
    try {
      final files = await describe?.call(item) ?? const {};
      for (final MapEntry(:key, :value) in files.entries) {
        if (await storage.length(key) != null) continue;
        await storage.createDirectory(contextOf(key).dirname(key));
        final file = await storage.openWrite(key, append: false);
        try {
          await file.write(utf8.encode(value));
        } finally {
          await file.close();
        }
      }
    } on Object {
      // Dann fehlt die Beschreibung.
    }
  }

  Future<void> _saveImage(String? url, String? stem) async {
    if (url == null || stem == null || !url.startsWith('http')) return;
    try {
      for (final type in _imageTypes) {
        if (await storage.length('$stem.$type') != null) return;
      }
      final path = url.toLowerCase().split('?').first;
      final type =
          _imageTypes.where((t) => path.endsWith('.$t')).firstOrNull ?? 'jpg';
      final response = await _dio.get<List<int>>(
        url,
        cancelToken: _stopPictures,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 15),
        ),
      );
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) return;
      await storage.createDirectory(contextOf(stem).dirname(stem));
      final file = await storage.openWrite('$stem.$type', append: false);
      try {
        await file.write(Uint8List.fromList(bytes));
      } finally {
        await file.close();
      }
    } on Object {
      // Dann fehlt dieses Bild.
    }
  }

  void _update(String key, DownloadItem Function(DownloadItem) change) {
    _items = [for (final i in _items) i.key == key ? change(i) : i];
    _changed();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Nacheinander und über eine Zwischendatei, damit ein Absturz die Liste
  /// nicht halb zurücklässt.
  Future<void> _save() {
    return _saving = _saving.then((_) async {
      try {
        await stateFile.parent.create(recursive: true);
        final temp = File('${stateFile.path}.tmp');
        await temp.writeAsString(
          jsonEncode([for (final i in _items) i.toJson()]),
          flush: true,
        );
        await temp.rename(stateFile.path);
      } on FileSystemException {
        // Beim nächsten Mal.
      }
    });
  }

  /// Bricht ab und wartet, bis alles geschrieben ist.
  Future<void> close() async {
    _disposed = true;
    _cancel?.cancel();
    _stopPictures.cancel();
    for (final timer in _timers.values) {
      timer.cancel();
    }
    await _run;
    await _pictures;
    await _saving;
    super.dispose();
  }
}

class _Failure implements Exception {
  const _Failure(this.message);

  final String message;
}

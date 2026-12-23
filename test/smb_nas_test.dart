import 'dart:io';
import 'dart:typed_data';

import 'package:denns_downloader/app_model.dart';
import 'package:denns_downloader/download/download_item.dart';
import 'package:denns_downloader/nas/nas.dart';
import 'package:denns_downloader/nas/nas_client.dart';
import 'package:denns_downloader/nas/smb_nas.dart';
import 'package:denns_downloader/ui/nas_dialogs.dart';
import 'package:denns_downloader/xtream/xtream_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'fake_server.dart';

/// Ein NAS aus einem gewöhnlichen Ordner: "/Server/a" liegt in `root/Server/a`.
class DiskNas implements NasClient {
  DiskNas(this.root);

  final Directory root;

  String _real(String path) =>
      p.joinAll([root.path, ...path.split('/').where((s) => s.isNotEmpty)]);

  @override
  Future<List<NasEntry>> list(String path) async => [
    for (final e in Directory(_real(path)).listSync())
      NasEntry(
        name: p.basename(e.path),
        path: '$path/${p.basename(e.path)}',
        isDirectory: e is Directory,
        size: e is File ? e.lengthSync() : 0,
      ),
  ];

  @override
  Future<int> sizeOf(String path) => File(_real(path)).length();

  @override
  Future<int?> sizeOrNull(String path) async {
    final file = File(_real(path));
    return file.existsSync() ? file.lengthSync() : null;
  }

  @override
  Future<void> makeDirectories(String path) =>
      Directory(_real(path)).create(recursive: true);

  @override
  Future<NasWriter> openWrite(String path, {required bool truncate}) async =>
      _DiskWriter(
        File(_real(path))
            .openSync(mode: truncate ? FileMode.write : FileMode.append),
      );

  @override
  Future<void> rename(String from, String to) async =>
      File(_real(from)).renameSync(_real(to));

  @override
  Future<void> delete(String path) async {
    final file = File(_real(path));
    if (file.existsSync()) file.deleteSync();
  }

  @override
  Future<void> deleteEmptyFolder(String path) async {
    final folder = Directory(_real(path));
    if (folder.existsSync() && folder.listSync().isEmpty) folder.deleteSync();
  }

  @override
  Stream<Uint8List> read(String path, int start, int end) =>
      File(_real(path)).openRead(start, end).map(Uint8List.fromList);

  @override
  Future<void> close() async {}
}

class _DiskWriter implements NasWriter {
  _DiskWriter(this.file);

  final RandomAccessFile file;

  @override
  Future<void> write(Uint8List data, int offset) async {
    file
      ..setPositionSync(offset)
      ..writeFromSync(data);
  }

  @override
  Future<void> close() async => file.closeSync();
}

void main() {
  late Directory temp;
  late Directory share;
  late AppModel model;
  late SmbNas nas;
  final passwords = MemoryPasswords();

  Future<void> prepare() async {
    temp = await Directory.systemTemp.createTemp('dd');
    share = await Directory(p.join(temp.path, 'nas', 'Server', 'Filme'))
        .create(recursive: true);
    nas = SmbNas(
      open: ({required host, required username, required password}) async =>
          DiskNas(Directory(p.join(temp.path, 'nas'))),
    );
    model = AppModel(
      askLan: false,
      dataDirectory: Directory(p.join(temp.path, 'data')),
      defaultRoot: temp.path,
      passwords: MemoryPasswords(),
      nas: nas,
    );
  }

  test('Film aufs NAS laden und wieder löschen', () async {
    // Der Widget-Test unten sperrt sonst echte Abrufe.
    HttpOverrides.global = null;
    final server = await FakeServer.start();
    await prepare();
    await model.saveProfile(
      name: '',
      server: server.url,
      username: 'anna',
      password: 'geheim',
    );
    await model.saveNas(
      name: '',
      address: 'kiste',
      share: 'Server',
      username: 'anna',
      password: 'x',
    );
    expect(await model.setFolder(r'\\kiste\Server', series: false), isTrue);
    await model.download(
      const XtreamMovie(
        id: 11,
        name: 'Die Reise',
        categoryId: '1',
        extension: 'mkv',
      ),
    );
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (model.downloads.items.single.state != DownloadState.done) {
      if (DateTime.now().isAfter(end)) {
        fail('${model.downloads.items.single.toJson()}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final file = File(
      p.join(temp.path, 'nas', 'Server', 'Die Reise', 'Die Reise [11].mkv'),
    );
    expect(await file.readAsBytes(), server.video);

    await model.downloads.remove('1:m11', deleteFile: true);
    expect(await file.parent.exists(), isFalse);
    expect(await share.exists(), isTrue);
    await model.downloads.close();
    await server.close();
    await temp.delete(recursive: true);
  });

  test('zeigt, was andere Geräte aufs NAS geladen haben', () async {
    HttpOverrides.global = null;
    final server = await FakeServer.start();
    await prepare();
    await model.saveProfile(
      name: '',
      server: server.url,
      username: 'anna',
      password: 'geheim',
    );
    await model.saveNas(
      name: '',
      address: 'kiste',
      share: 'Server',
      username: 'anna',
      password: 'x',
    );
    await model.setFolder(r'\\kiste\Server\Filme', series: false);
    await model.setFolder(r'\\kiste\Server\Serien', series: true);
    final root = p.join(temp.path, 'nas', 'Server');
    final movie = File(
      p.join(root, 'Filme', 'Die Reise', 'Die Reise [11].mkv'),
    );
    final season = p.join(root, 'Serien', 'Nordlicht', 'Staffel 1');
    final episode = File(p.join(season, 'Nordlicht - S01E02 - Flut [102].mp4'));
    for (final file in [movie, episode]) {
      await file.create(recursive: true);
      await file.writeAsBytes([1, 2, 3]);
    }
    // Unfertiges und Fremdes bleibt außen vor.
    await File('${episode.path}.part').writeAsBytes([1]);
    await File(p.join(season, 'urlaub.mp4')).writeAsBytes([1]);
    await File(p.join(root, 'Serien', 'Nordlicht', 'poster.jpg'))
        .writeAsBytes([9, 9]);

    expect(await model.refreshNas(), isNull);
    expect(
      [for (final i in model.downloads.items) (i.key, i.label, i.total)],
      [('1:m11', 'Die Reise', 3), ('1:e102', 'Nordlicht · S01E02 · Flut', 3)],
    );
    final found = model.downloads.items.last;
    expect(await model.storage.read('${found.posterPath}.jpg'), [9, 9]);

    // Zweimal einlesen ändert nichts, Gelöschtes verschwindet.
    await movie.delete();
    expect(await model.refreshNas(), isNull);
    expect([for (final i in model.downloads.items) i.key], ['1:e102']);

    await model.downloads.close();
    await server.close();
    await temp.delete(recursive: true);
  });

  for (final own in [true, false]) {
    final where = own ? 'im selbst gewählten Ordner' : 'im Standardordner';
    test('ohne NAS landet der Download $where', () async {
      HttpOverrides.global = null;
      final server = await FakeServer.start();
      await prepare();
      var off = false;
      nas = SmbNas(
        open: ({required host, required username, required password}) async {
          if (off) throw const SocketException('aus');
          return DiskNas(Directory(p.join(temp.path, 'nas')));
        },
      );
      final root = p.join(temp.path, 'standard');
      model = AppModel(
        askLan: false,
        dataDirectory: Directory(p.join(temp.path, 'data')),
        defaultRoot: root,
        passwords: MemoryPasswords(),
        nas: nas,
      );
      await model.saveProfile(
        name: '',
        server: server.url,
        username: 'anna',
        password: 'geheim',
      );
      await model.saveNas(
        name: '',
        address: 'kiste',
        share: 'Server',
        username: 'anna',
        password: 'x',
      );
      final chosen = p.join(temp.path, 'eigene');
      if (own) {
        expect(await model.setFolder(chosen, series: false), isTrue);
      }
      expect(await model.setFolder(r'\\kiste\Server', series: false), isTrue);
      // Ab jetzt ist das NAS aus, auch für die schon offene Verbindung.
      off = true;
      await nas
          .connect(
            const NasServer(id: 9, name: 'x', host: 'kiste', username: 'neu'),
            'x',
          )
          .then((_) {}, onError: (Object _) {});

      await model.download(
        const XtreamMovie(
          id: 11,
          name: 'Die Reise',
          categoryId: '1',
          extension: 'mkv',
        ),
      );
      final end = DateTime.now().add(const Duration(seconds: 20));
      while (model.downloads.items.single.state != DownloadState.done) {
        if (DateTime.now().isAfter(end)) {
          fail('${model.downloads.items.single.toJson()}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final item = model.downloads.items.single;
      expect(item.fallback, isTrue);
      expect(
        item.path,
        p.join(
          own ? chosen : p.join(root, 'Filme'),
          'Die Reise',
          'Die Reise [11].mkv',
        ),
      );
      expect(await File(item.path).readAsBytes(), server.video);
      await model.downloads.close();
      await server.close();
      await temp.delete(recursive: true);
    });
  }

  test('lädt in einen auf dem Handy gewählten Ordner', () async {
    HttpOverrides.global = null;
    final server = await FakeServer.start();
    await prepare();
    final card = await Directory(p.join(temp.path, 'karte')).create();
    AppModel newModel() => AppModel(
      askLan: false,
      dataDirectory: Directory(p.join(temp.path, 'data')),
      defaultRoot: temp.path,
      passwords: passwords,
      nas: SmbNas(openTree: (tree) => DiskNas(card)),
    );
    model = newModel();
    await model.saveProfile(
      name: '',
      server: server.url,
      username: 'anna',
      password: 'geheim',
    );
    // Den Pfad selbst gibt es nicht: Alles muss über die Erlaubnis laufen.
    const chosen = '/storage/1234-ABCD/Videos';
    await model.addDeviceFolder(chosen, 'content://karte');
    expect(await model.setFolder(chosen, series: false), isTrue);

    // Die Erlaubnis bleibt über einen Neustart.
    await model.downloads.close();
    model = newModel();
    await model.start();
    await model.download(
      const XtreamMovie(
        id: 11,
        name: 'Die Reise',
        categoryId: '1',
        extension: 'mkv',
      ),
    );
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (model.downloads.items.single.state != DownloadState.done) {
      if (DateTime.now().isAfter(end)) {
        fail('${model.downloads.items.single.toJson()}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final file = File(p.join(card.path, 'Die Reise', 'Die Reise [11].mkv'));
    expect(await file.readAsBytes(), server.video);
    await model.downloads.remove('1:m11', deleteFile: true);
    expect(await card.list().isEmpty, isTrue);
    await model.downloads.close();
    await server.close();
    await temp.delete(recursive: true);
  });

  testWidgets('die Ordnerwahl liest über die NAS-Verbindung', (tester) async {
    await tester.runAsync(() async {
      await prepare();
      await model.saveNas(
        name: '',
        address: 'kiste',
        share: 'Server',
        username: 'anna',
        password: 'x',
      );
    });
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    String? chosen;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => chosen = await pickNasFolder(
              context,
              model,
              model.servers.single,
              title: 'Ordner',
            ),
            child: const Text('los'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('los'));
    await settle();
    // "kiste" gibt es im Netz nicht: Die Liste kann nur vom NAS-Zugang kommen.
    await tester.tap(find.text('Filme'));
    await settle();
    await tester.tap(find.text('Diesen Ordner wählen'));
    await settle();
    expect(chosen, r'\\kiste\Server\Filme');
    await tester.runAsync(() => temp.delete(recursive: true));
  });
}

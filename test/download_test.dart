import 'dart:io';

import 'package:denns_downloader/app_model.dart';
import 'package:denns_downloader/download/download_item.dart';
import 'package:denns_downloader/download/nfo.dart';
import 'package:denns_downloader/xtream/xtream_exception.dart';
import 'package:denns_downloader/xtream/xtream_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fake_server.dart';

void main() {
  late FakeServer server;
  late Directory temp;
  late MemoryPasswords passwords;
  late AppModel model;

  AppModel newModel([String? root]) => AppModel(
    askLan: false,
    dataDirectory: Directory(p.join(temp.path, 'data')),
    defaultRoot: root ?? p.join(temp.path, 'ziel'),
    passwords: passwords,
  );

  Future<void> signIn(AppModel m, String password, {String name = 'Anna'}) =>
      m.saveProfile(
        name: name,
        server: server.url,
        username: 'anna',
        password: password,
      );

  setUp(() async {
    server = await FakeServer.start();
    temp = await Directory.systemTemp.createTemp('dd');
    passwords = MemoryPasswords();
    model = newModel();
    await signIn(model, 'geheim');
  });

  tearDown(() async {
    await model.downloads.close();
    await server.close();
    await temp.delete(recursive: true);
  });

  Future<DownloadItem> waitFor(String key, DownloadState state) async {
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (model.downloads.find(key)?.state != state) {
      if (DateTime.now().isAfter(end)) {
        fail('$key: ${model.downloads.find(key)?.toJson()}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    return model.downloads.find(key)!;
  }

  Future<XtreamMovie> movie() async => (await model.movies()).items.single;

  test('falsches Passwort wird abgelehnt', () async {
    await expectLater(
      signIn(newModel(), 'falsch'),
      throwsA(isA<XtreamException>()),
    );
  });

  test('Film landet vollständig in seinem Ordner', () async {
    await model.download(await movie());
    final item = await waitFor('1:m11', DownloadState.done);
    expect(
      item.path,
      p.join(
        model.movieFolder,
        'Die Reise Teil 1',
        'Die Reise Teil 1 [11].mkv',
      ),
    );
    expect(await File(item.path).readAsBytes(), server.video);
    expect(await File(item.partPath).exists(), isFalse);
  });

  test('Folgen liegen nach Serie und Staffel', () async {
    final show = (await model.series()).items.single;
    final details = XtreamSeriesDetails.fromJson(
      await model.client!.seriesInfo(show.id),
    );
    await model.downloadEpisodes(show, details.seasons.single.episodes);
    await waitFor('1:e101', DownloadState.done);
    final second = await waitFor('1:e102', DownloadState.done);
    expect(
      second.path,
      p.join(
        model.seriesFolder,
        'Nordlicht',
        'Staffel 1',
        'Nordlicht - S01E02 - Flut [102].mp4',
      ),
    );
    await model.downloads.remove('1:e101', deleteFile: true);
    expect(await File(second.path).exists(), isTrue);
    await model.downloads.remove('1:e102', deleteFile: true);
    expect(await Directory(model.seriesFolder).list().isEmpty, isTrue);
  });

  test('abgebrochene Verbindung wird an der Stelle fortgesetzt', () async {
    server.cutAfter = 1 << 20;
    await model.download(await movie());
    final failed = await waitFor('1:m11', DownloadState.failed);
    expect(failed.error, isNotNull);
    expect(failed.error, isNot(contains('geheim')));
    final size = await File(failed.partPath).length();
    expect(size, greaterThan(0));

    await model.downloads.resume('1:m11');
    final done = await waitFor('1:m11', DownloadState.done);
    expect(server.ranges.last, 'bytes=$size-');
    expect(await File(done.path).readAsBytes(), server.video);
  });

  test('Anhalten, neu starten und fortsetzen', () async {
    server.stall = const Duration(seconds: 3);
    await model.download(await movie());
    await waitFor('1:m11', DownloadState.running);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await model.downloads.pause('1:m11');
    await model.downloads.close();
    server.stall = Duration.zero;

    model = newModel();
    await model.start();
    expect(model.downloads.find('1:m11')!.state, DownloadState.paused);
    await model.downloads.resume('1:m11');
    final done = await waitFor('1:m11', DownloadState.done);
    expect(server.ranges.last, startsWith('bytes='));
    expect(await File(done.path).readAsBytes(), server.video);
  });

  test('Entfernen während des Ladens löscht die Teildatei', () async {
    server.stall = const Duration(seconds: 3);
    await model.download(await movie());
    await waitFor('1:m11', DownloadState.running);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final item = model.downloads.find('1:m11')!;
    await model.downloads.remove('1:m11');
    expect(model.downloads.items, isEmpty);
    expect(await File(item.partPath).exists(), isFalse);
    expect(await File(item.path).exists(), isFalse);
  });

  test('Fehlerseite wird nicht als Video gespeichert', () async {
    server.errorPage = true;
    await model.download(await movie());
    final failed = await waitFor('1:m11', DownloadState.failed);
    expect(failed.error, contains('anderer Stream'));
    expect(await File(failed.path).exists(), isFalse);
  });

  test('lädt auf eine Netzwerkfreigabe', () async {
    // Die versteckte Freigabe C$ steht nur mit Adminrechten offen.
    final unc =
        r'\\localhost\'
        '${temp.path[0]}\$${temp.path.substring(2)}';
    if (!await AppModel.isWritable(unc)) {
      markTestSkipped('Keine Netzwerkfreigabe zum Testen erreichbar');
      return;
    }
    expect(await model.setFolder(p.join(unc, 'nas'), series: false), isTrue);
    await model.download(await movie());
    final done = await waitFor('1:m11', DownloadState.done);
    expect(done.path, startsWith(r'\\localhost'));
    expect(await File(done.path).readAsBytes(), server.video);
  });

  test('Profile wechseln, Downloads bleiben bei ihrem Zugang', () async {
    await model.download(await movie());
    await waitFor('1:m11', DownloadState.done);
    await signIn(model, 'geheim', name: 'Zweit');
    expect(model.active!.name, 'Zweit');
    server.stall = const Duration(seconds: 3);
    // Sonst läge dort schon die Datei des ersten Profils.
    await model.setFolder(p.join(temp.path, 'zweit'), series: false);
    await model.download(await movie());
    await waitFor('2:m11', DownloadState.running);
    await model.switchTo(1);
    expect(model.downloads.items, hasLength(2));

    await model.deleteProfile(2);
    expect(model.downloads.items.single.key, '1:m11');
    expect(passwords.values.keys, [1]);

    await model.downloads.close();
    model = newModel();
    await model.start();
    expect(model.active!.name, 'Anna');
    expect(model.profiles, hasLength(1));
  });

  test('der bisherige Zugang wird zum ersten Profil', () async {
    await model.downloads.close();
    await File(p.join(temp.path, 'data', 'settings.json'))
        .writeAsString('{"server": "${server.url}", "username": "anna"}');
    model = newModel();
    await model.start();
    expect(model.signedIn, isTrue);
    expect(model.profiles.single.id, 1);
    expect(model.active!.username, 'anna');
  });

  test('Größen kommen vom Anbieter, aber nicht neben einem Download', () async {
    Future<int?> size(int id) =>
        model.sizeOf(episode: false, id: id, extension: 'mkv');
    expect(await size(11), server.video.length);

    server.stall = const Duration(seconds: 3);
    await model.download(await movie());
    await waitFor('1:m11', DownloadState.running);
    final asked = server.ranges.length;
    expect(await size(12), isNull);
    // Schon Bekanntes bleibt sichtbar.
    expect(await size(11), server.video.length);
    expect(server.ranges.length, lessThanOrEqualTo(asked + 1));
  });

  test('erst alle Bilder, dann die Videos', () async {
    final show = XtreamSeries(
      id: 5,
      name: 'Nordlicht',
      categoryId: '2',
      cover: '${server.url}/img/serie.jpg',
    );
    await model.downloadEpisodes(show, [
      for (final number in [1, 2])
        XtreamEpisode(
          id: 100 + number,
          season: 1,
          number: number,
          title: 'Teil',
          extension: 'mp4',
          image: '${server.url}/img/folge$number.png',
        ),
    ]);
    await waitFor('1:e102', DownloadState.done);
    expect(server.fetched, [
      'serie.jpg',
      'folge1.png',
      'folge2.png',
      '101.mp4',
      '102.mp4',
    ]);
    final first = model.downloads.find('1:e101')!;
    expect(await File('${first.thumbPath}.png').exists(), isTrue);
    expect(await File('${first.posterPath}.jpg').exists(), isTrue);

    await model.downloads.remove('1:e101', deleteFile: true);
    await model.downloads.remove('1:e102', deleteFile: true);
    expect(await Directory(model.seriesFolder).list().isEmpty, isTrue);
  });

  test('mehrere auf einmal entfernen', () async {
    final show = (await model.series()).items.single;
    final details = XtreamSeriesDetails.fromJson(
      await model.client!.seriesInfo(show.id),
    );
    server.stall = const Duration(seconds: 3);
    await model.download(await movie());
    await model.downloadEpisodes(show, details.seasons.single.episodes);
    await waitFor('1:m11', DownloadState.running);
    await model.downloads.removeAll(['1:m11', '1:e101']);
    expect([for (final i in model.downloads.items) i.key], ['1:e102']);
    // Von den entfernten wurde keiner mehr angefangen.
    server.stall = Duration.zero;
    await waitFor('1:e102', DownloadState.done);
    expect(server.fetched, isNot(contains('101.mp4')));
  });

  group('mehrere Verbindungen', () {
    Future<void> prepare() async {
      await model.setConnections(4);
      model.downloads.chunkSize = 256 << 10;
    }

    test('laden gleichzeitig und ergeben dieselbe Datei', () async {
      await prepare();
      await model.download(await movie());
      final done = await waitFor('1:m11', DownloadState.done);
      expect(await File(done.path).readAsBytes(), server.video);
      expect(server.peak, greaterThan(1));
    });

    test('abgelehnte Verbindungen stören nicht', () async {
      await prepare();
      server.allowed = 1;
      await model.download(await movie());
      final done = await waitFor('1:m11', DownloadState.done);
      expect(await File(done.path).readAsBytes(), server.video);
    });

    test('angehalten geht es mit den fehlenden Stücken weiter', () async {
      await prepare();
      server.stall = const Duration(milliseconds: 150);
      await model.download(await movie());
      final end = DateTime.now().add(const Duration(seconds: 20));
      while (model.downloads.find('1:m11')!.parts.length < 2) {
        expect(DateTime.now().isBefore(end), isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await model.downloads.pause('1:m11');
      await model.downloads.close();
      server.stall = Duration.zero;

      model = newModel();
      await model.start();
      model.downloads.chunkSize = 256 << 10;
      expect(model.connections, 4);
      final kept = model.downloads.find('1:m11')!;
      expect(kept.received, greaterThan(0));
      expect(kept.received, lessThan(server.video.length));
      server.ranges.clear();
      await model.downloads.resume('1:m11');
      final done = await waitFor('1:m11', DownloadState.done);
      expect(await File(done.path).readAsBytes(), server.video);
      // Das erste Stück war schon da.
      expect(server.ranges, isNot(contains('bytes=0-262143')));
    });
  });

  test('Beschreibungen liegen neben den Videos und gehen mit ihnen', () async {
    await model.download(await movie());
    final film = await waitFor('1:m11', DownloadState.done);
    final nfo = File('${p.withoutExtension(film.path)}.nfo');
    final about = Nfo.parse(await nfo.readAsString())!;
    expect(about.plot, 'Eine erfundene Geschichte.');
    expect(about.genre, 'Abenteuer');

    final show = (await model.series()).items.single;
    final details = XtreamSeriesDetails.fromJson(
      await model.client!.seriesInfo(show.id),
    );
    await model.downloadEpisodes(show, details.seasons.single.episodes);
    final first = await waitFor('1:e101', DownloadState.done);
    await waitFor('1:e102', DownloadState.done);
    final tvshow = File(p.join(p.dirname(p.dirname(first.path)), 'tvshow.nfo'));
    expect(Nfo.parse(await tvshow.readAsString())!.plot, 'Erfundene Fälle.');

    await model.downloads.removeAll([
      '1:m11',
      '1:e101',
      '1:e102',
    ], deleteFile: true);
    expect(await Directory(model.movieFolder).list().isEmpty, isTrue);
    expect(await Directory(model.seriesFolder).list().isEmpty, isTrue);
  });

  test('Sonderzeichen überstehen die Beschreibungsdatei', () {
    const nfo = Nfo(title: 'A & B', plot: '<x> "y"', cast: 'Eins, Zwei');
    final read = Nfo.parse(nfo.toXml('movie'))!;
    expect(
      (read.title, read.plot, read.cast),
      ('A & B', '<x> "y"', 'Eins, Zwei'),
    );
  });

  test('der Ordner eines gelöschten Titels geht samt Bildresten', () async {
    final show = (await model.series()).items.single;
    final details = XtreamSeriesDetails.fromJson(
      await model.client!.seriesInfo(show.id),
    );
    await model.download(await movie());
    await model.downloadEpisodes(show, details.seasons.single.episodes);
    final film = await waitFor('1:m11', DownloadState.done);
    final first = await waitFor('1:e101', DownloadState.done);
    await waitFor('1:e102', DownloadState.done);
    final season = p.dirname(first.path);
    // Wie von Denn's IPTV, Windows und einem NAS hinterlassen.
    for (final name in [
      '${p.withoutExtension(p.basename(first.path))}-poster.jpg',
      'Nordlicht - S1 F9 Alt [9]-poster.jpg',
      'Thumbs.db',
    ]) {
      await File(p.join(season, name)).writeAsBytes([1]);
    }
    await Directory(p.join(season, '@eaDir', 'x')).create(recursive: true);
    await File(p.join(p.dirname(film.path), 'fanart.jpg')).writeAsBytes([1]);

    await model.downloads.removeAll([
      '1:m11',
      '1:e101',
      '1:e102',
    ], deleteFile: true);
    expect(await Directory(model.movieFolder).list().isEmpty, isTrue);
    expect(await Directory(model.seriesFolder).list().isEmpty, isTrue);
  });

  test('fremde Dateien und der gewählte Ordner bleiben', () async {
    await model.download(await movie());
    final film = await waitFor('1:m11', DownloadState.done);
    final subtitle = File(p.join(p.dirname(film.path), 'deutsch.srt'));
    await subtitle.writeAsString('1');
    await model.downloads.remove('1:m11', deleteFile: true);
    expect(await subtitle.exists(), isTrue);
    expect(await File(film.path).exists(), isFalse);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:denns_downloader/app_model.dart';
import 'package:denns_downloader/history/watch_history.dart';
import 'package:denns_downloader/ui/app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'fake_server.dart';

WatchRecord _record(
  int id, {
  required bool episode,
  int minutes = 0,
  bool completed = false,
}) => WatchRecord(
  isEpisode: episode,
  id: id,
  positionMs: Duration(minutes: minutes).inMilliseconds,
  durationMs: const Duration(hours: 1).inMilliseconds,
  completed: completed,
  watchedAt: 1700000000000,
);

void main() {
  testWidgets('Fertige Downloads zeigen Gesehenes und den Fortschritt', (
    tester,
  ) async {
    HttpOverrides.global = null;
    late Directory temp;
    late AppModel model;
    await tester.runAsync(() async {
      temp = await Directory.systemTemp.createTemp('dd');
      final server = await FakeServer.start();
      addTearDown(server.close);
      Map<String, Object> movie(int id, String label) => {
        'id': id,
        'label': label,
        'path': p.join(temp.path, 'Filme', label, '$label [$id].mkv'),
        'extension': 'mkv',
        'state': 'done',
        'total': 3000000,
        'received': 3000000,
      };
      Map<String, Object> episode(int id, int number) => {
        'id': id,
        'isEpisode': true,
        'seriesId': 3,
        'label': 'Die Serie · S01E0$number · Teil $number',
        'path': p.join(
          temp.path,
          'Serien',
          'Die Serie',
          'Staffel 1',
          'Die Serie - S01E0$number - Teil $number [$id].mkv',
        ),
        'extension': 'mkv',
        'state': 'done',
        'total': 3000000,
        'received': 3000000,
      };
      await File(p.join(temp.path, 'downloads.json')).writeAsString(
        jsonEncode([
          movie(5, 'Halb gesehen'),
          movie(6, 'Ganz gesehen'),
          movie(7, 'Neu'),
          episode(11, 1),
          episode(12, 2),
          episode(13, 3),
          episode(14, 4),
        ]),
      );
      model = AppModel(
        dataDirectory: temp,
        defaultRoot: temp.path,
        passwords: MemoryPasswords(),
        askLan: false,
      );
      await model.saveProfile(
        name: 'Zuhause',
        server: server.url,
        username: 'anna',
        password: 'geheim',
      );
    });
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await tester.pumpWidget(DownloaderApp(model: model));
    await settle();
    await tester.tap(find.text('Downloads').last);
    await settle();
    await tester.tap(find.textContaining('Fertig ('));
    await settle();
    expect(find.text('Halb gesehen'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);

    // Der Verlauf kommt vom NAS oder von einem IPTV-Gerät.
    model.showWatched({
      'm5': _record(5, episode: false, minutes: 20),
      'm6': _record(6, episode: false, minutes: 59, completed: true),
      'e11': _record(11, episode: true, minutes: 59, completed: true),
      'e12': _record(12, episode: true, minutes: 59, completed: true),
    });
    await settle();
    expect(find.text('33 %'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);

    // Von vier Folgen sind zwei gesehen: Der Serienordner zeigt die Hälfte.
    await tester.tap(find.byIcon(Icons.tv));
    await settle();
    expect(find.text('50 %'), findsOneWidget);
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:denns_downloader/app_model.dart';
import 'package:denns_downloader/ui/app.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'fake_server.dart';

void main() {
  testWidgets('mehrere Downloads auswählen und löschen', (tester) async {
    HttpOverrides.global = null;
    final shots = Platform.environment['SHOTS'];
    final boundary = GlobalKey();
    late Directory temp;
    late AppModel model;
    await tester.runAsync(() async {
      if (shots != null) {
        const fonts = r'C:\src\flutter\bin\cache\artifacts\material_fonts';
        for (final (family, file) in [
          ('Roboto', 'roboto-regular.ttf'),
          ('MaterialIcons', 'materialicons-regular.otf'),
        ]) {
          final bytes = await File(p.join(fonts, file)).readAsBytes();
          await (FontLoader(
            family,
          )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
        }
      }
      temp = await Directory.systemTemp.createTemp('dd');
      final server = await FakeServer.start();
      addTearDown(server.close);
      await File(p.join(temp.path, 'downloads.json')).writeAsString(
        jsonEncode([
          for (final (id, label, state) in [
            (1, 'Film eins', 'paused'),
            (2, 'Film zwei', 'paused'),
            (3, 'Film drei', 'paused'),
            (4, 'Fertig eins', 'done'),
            (5, 'Fertig zwei', 'done'),
          ])
            {
              'id': id,
              'label': label,
              'path': p.join(temp.path, 'f$id', '$id.mkv'),
              'extension': 'mkv',
              'state': state,
              'total': 3000000,
              'received': 1000000,
            },
        ]),
      );
      model = AppModel(
        askLan: false,
        dataDirectory: temp,
        defaultRoot: temp.path,
        passwords: MemoryPasswords(),
      );
      await model.saveProfile(
        name: 'Zuhause',
        server: server.url,
        username: 'anna',
        password: 'geheim',
      );
    });
    // Hoch genug auch mit der breiten Testschrift.
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(String name) async {
      if (shots == null) return;
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final png = await (await render.toImage()).toByteData(
          format: ui.ImageByteFormat.png,
        );
        await File(p.join(shots, '$name.png'))
            .writeAsBytes(png!.buffer.asUint8List());
      });
    }

    List<String> labels() => [for (final i in model.downloads.items) i.label];

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: DownloaderApp(model: model),
      ),
    );
    await settle();
    await tester.tap(find.text('Downloads').last);
    await settle();
    await tester.tap(find.text('Auswählen'));
    await settle();
    await tester.tap(find.text('Film eins'));
    await settle();
    await tester.tap(find.text('Film drei'));
    await settle();
    expect(find.text('2 ausgewählt'), findsOneWidget);
    await shot('auswahl-liste');
    await tester.tap(find.text('Entfernen'));
    await settle();
    // Eine einzige Rückfrage für beide.
    expect(find.textContaining('2 Downloads'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Entfernen').last);
    await settle();
    expect(labels(), ['Film zwei', 'Fertig eins', 'Fertig zwei']);
    expect(find.text('Auswählen'), findsOneWidget);

    // Fertige: langes Drücken beginnt die Auswahl.
    await tester.tap(find.textContaining('Fertig (2)'));
    await settle();
    await tester.tap(find.text('Auswählen'));
    await settle();
    await tester.tap(find.text('Alle'));
    await settle();
    expect(find.text('2 ausgewählt'), findsOneWidget);
    await shot('auswahl-fertig');
    await tester.tap(find.text('Löschen'));
    await settle();
    await tester.tap(find.text('Nur aus der Liste'));
    await settle();
    expect(labels(), ['Film zwei']);
  });
}

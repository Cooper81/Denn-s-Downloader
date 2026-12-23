import 'dart:io';

import 'package:denns_downloader/app_model.dart';
import 'package:denns_downloader/tv/tv.dart';
import 'package:denns_downloader/ui/app.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_server.dart';

void main() {
  testWidgets('mit der Fernbedienung einen Film laden', (tester) async {
    HttpOverrides.global = null;
    isTv = true;
    addTearDown(() => isTv = false);
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    late AppModel model;
    await tester.runAsync(() async {
      final temp = await Directory.systemTemp.createTemp('dd');
      final server = await FakeServer.start();
      addTearDown(server.close);
      model = AppModel(
        askLan: false,
        dataDirectory: temp,
        defaultRoot: temp.path,
        passwords: MemoryPasswords(),
      );
      await model.saveProfile(
        name: 'Wohnzimmer',
        server: server.url,
        username: 'anna',
        password: 'geheim',
      );
    });
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await settle();
    }

    await tester.pumpWidget(DownloaderApp(model: model));
    await settle();
    // Von der Kategorie zum Film, öffnen, und OK lädt ihn.
    await press(LogicalKeyboardKey.arrowRight);
    await press(LogicalKeyboardKey.arrowDown);
    await press(LogicalKeyboardKey.select);
    expect(find.text('Schließen'), findsOneWidget);
    await press(LogicalKeyboardKey.select);
    expect(model.downloads.items, hasLength(1));
    // Bis zu Ende laden, sonst bleiben Zeitgeber der Verbindung offen.
    for (var i = 0; i < 20; i++) {
      if (model.downloads.items.single.state.name == 'done') break;
      await settle();
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  });
}

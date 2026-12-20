import 'dart:io';
import 'dart:ui' as ui;

import 'package:denns_downloader/app_model.dart';
import 'package:denns_downloader/tv/tv.dart';
import 'package:denns_downloader/ui/app.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'fake_server.dart';

const up = LogicalKeyboardKey.arrowUp;
const down = LogicalKeyboardKey.arrowDown;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const ok = LogicalKeyboardKey.select;

void main() {
  testWidgets('Fernbedienung', (tester) async {
    HttpOverrides.global = null;
    isTv = true;
    addTearDown(() => isTv = false);
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    final shots = Platform.environment['SHOTS'];
    final boundary = GlobalKey();
    late AppModel model;
    await tester.runAsync(() async {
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
      final temp = await Directory.systemTemp.createTemp('dd');
      final server = await FakeServer.start();
      addTearDown(server.close);
      model = AppModel(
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

    String focused() {
      final context = FocusManager.instance.primaryFocus?.context;
      if (context == null) return '(nichts)';
      final texts = <String>[];
      void visit(Element e) {
        final w = e.widget;
        if (w is Text && w.data != null) texts.add(w.data!);
        e.visitChildren(visit);
      }

      (context as Element).visitChildren(visit);
      final label = texts.take(4).join(' | ');
      return label.isEmpty
          ? '${context.widget.runtimeType} ${FocusManager.instance.primaryFocus?.debugLabel ?? ''}'
          : label;
    }

    Future<void> press(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await settle();
      debugPrint('TASTE ${key.keyLabel} -> ${focused()}');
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
        await File(p.join(shots, 'tv-$name.png'))
            .writeAsBytes(png!.buffer.asUint8List());
      });
    }

    Future<void> back() async {
      await tester.binding.handlePopRoute();
      await settle();
      debugPrint('ZURÜCK -> ${focused()}');
    }

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: DownloaderApp(model: model),
      ),
    );
    await settle();
    debugPrint('START -> ${focused()}');
    await press(right);
    await press(down);
    await shot('1-filme');
    await press(ok);
    await shot('2-film');
    debugPrint('Dialog offen: ${find.text('Schließen').evaluate().length}');
    await press(ok);
    await settle();
    expect(model.downloads.items, hasLength(1), reason: 'Film eingereiht');
    await press(right);
    await back();
    await press(left);
    await press(left);
    await press(down);
    await press(down);
    await press(ok);
    await press(right);
    await shot('3-downloads');
    for (var i = 0; i < 4; i++) {
      await press(up);
    }
    for (var i = 0; i < 6; i++) {
      await press(down);
    }
    await press(left);
    await press(down);
    await press(ok);
    await shot('4-einstellungen');
    await press(right);
    await press(down);
    await press(down);
    await press(down);
    await press(down);
    await shot('5-einstellungen');
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:denns_downloader/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late HttpServer server;
  late Directory temp;
  final setup = utf8.encode('neue version');
  var sums = '';

  String url() => 'http://127.0.0.1:${server.port}';

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('dd');
    const name = 'denns-downloader-2.0.0-windows-x64-setup.exe';
    sums = '${sha256.convert(setup)}  $name\n';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final path = request.uri.path;
      if (path == '/latest') {
        request.response.write(
          jsonEncode({
            'tag_name': 'v2.0.0',
            'body': '## 2.0.0\n- **Neu**',
            'assets': [
              for (final file in [name, 'SHA256SUMS.txt'])
                {
                  'name': file,
                  'size': setup.length,
                  'browser_download_url': '${url()}/releases/$file',
                },
            ],
          }),
        );
      } else if (path.endsWith('SHA256SUMS.txt')) {
        request.response.write(sums);
      } else {
        request.response.add(setup);
      }
      request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  UpdateService service(String current) => UpdateService(
    target: UpdateTarget.windowsSetup,
    releaseApi: '${url()}/latest',
    downloadBase: '${url()}/releases/',
    currentVersion: () async => current,
    cacheDirectory: () async => temp,
  );

  test('findet, prüft und lädt eine neue Version', () async {
    final updates = service('1.7.0');
    final update = (await updates.check())!;
    expect('${update.version}', '2.0.0');
    expect(updates.canInstall(update), isTrue);
    final file = await updates.download(update, onProgress: (_) {});
    expect(p.basename(file.path), update.fileName);
    expect(await file.readAsBytes(), setup);
  });

  test('keine Meldung, wenn die App aktuell ist', () async {
    expect(await service('2.0.0').check(), isNull);
  });

  test('falsche Prüfsumme wird verworfen', () async {
    final updates = service('1.7.0');
    final update = (await updates.check())!;
    sums = '${'0' * 64}  ${update.fileName}\n';
    await expectLater(
      updates.download(update, onProgress: (_) {}),
      throwsA(isA<UpdateException>()),
    );
  });
}

import 'dart:io';

import 'package:denns_downloader/app_model.dart';
import 'package:denns_downloader/nas/nas.dart';
import 'package:denns_downloader/nas/windows_nas.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fake_server.dart';

class FakeNas implements NasAccess {
  final logins = <(String, String, String)>[];

  @override
  Future<void> connect(NasServer server, String password) async {
    if (password == 'falsch') throw const NasException('falsch');
    logins.add((server.host, server.username, password));
  }

  @override
  Future<List<String>> shares(NasServer server) async => ['Medien'];
}

void main() {
  test('NAS anlegen, merken und entfernen', () async {
    final temp = await Directory.systemTemp.createTemp('dd');
    final passwords = MemoryPasswords();
    final nas = FakeNas();
    AppModel newModel() => AppModel(
      askLan: false,
      dataDirectory: Directory(p.join(temp.path, 'data')),
      defaultRoot: temp.path,
      passwords: passwords,
      nas: nas,
    );
    var model = newModel();
    Future<NasServer> save(String password, {int? id}) => model.saveNas(
      id: id,
      name: '',
      address: r'\\kiste\Medien',
      share: '',
      username: 'anna',
      password: password,
    );

    await expectLater(save('falsch'), throwsA(isA<NasException>()));
    expect(model.servers, isEmpty);

    final server = await save('geheim');
    expect(
      (server.name, server.host, server.share),
      ('kiste', 'kiste', 'Medien'),
    );
    expect(server.holds(r'\\KISTE\Medien\Filme\a.mkv'), isTrue);
    expect(server.holds(r'\\kiste2\Medien'), isFalse);

    // Leer gelassenes Passwort bleibt.
    await save('', id: server.id);
    expect(nas.logins.last, ('kiste', 'anna', 'geheim'));
    final settings = File(p.join(temp.path, 'data', 'settings.json'));
    expect(await settings.readAsString(), isNot(contains('geheim')));

    model = newModel();
    await model.start();
    expect(model.servers.single.host, 'kiste');
    await model.deleteNas(model.servers.single);
    expect(passwords.values, isEmpty);
    await model.downloads.close();
    await temp.delete(recursive: true);
  });

  test('Windows meldet an und nennt Freigaben', () async {
    const here = NasServer(id: 1, name: 'PC', host: 'localhost', username: '');
    final windows = WindowsNas();
    await windows.connect(here, '');
    expect(await windows.shares(here), isA<List<String>>());
    await expectLater(
      windows.connect(
        const NasServer(
          id: 2,
          name: 'weg',
          host: 'gibt-es-nicht.invalid',
          username: '',
        ),
        '',
      ),
      throwsA(isA<NasException>()),
    );
  });
}

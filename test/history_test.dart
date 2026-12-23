import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:denns_downloader/history/watch_history.dart';
import 'package:denns_downloader/storage/storage.dart';
import 'package:flutter_test/flutter_test.dart';

/// Nur das Lesen kleiner Dateien, mehr braucht der Verlauf nicht.
class _Files implements Storage {
  final files = <String, List<int>>{};

  @override
  Future<int?> length(String path) async => files[path]?.length;

  @override
  Future<Uint8List?> read(String path) async =>
      files[path] == null ? null : Uint8List.fromList(files[path]!);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _mac(String secret, String message) =>
    Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(message)).toString();

const _iptv =
    '[{"k":"movie","i":5,"sid":null,"se":null,"ep":null,"t":"Der Film",'
    '"st":null,"im":null,"x":"mkv","p":1200000,"d":3600000,"c":false,'
    '"w":1700000000000},'
    '{"k":"episode","i":11,"sid":3,"se":1,"ep":2,"t":"Die Serie",'
    '"st":"Folge 2","im":null,"x":"mkv","p":3540000,"d":3600000,"c":true,'
    '"w":1700000100000}]';

void main() {
  test('Der Dateiname ist derselbe wie in Denn\'s IPTV', () {
    expect(
      historyFileName('Anna', account: 'http://anbieter.example:8080|anna'),
      '.denns-iptv-verlauf-anna-7ff710.json',
    );
    expect(
      historyFileName('Papa & Mama!', account: 'http://a.b|x'),
      '.denns-iptv-verlauf-papa_mama-ee217f.json',
    );
    expect(
      historyFileName('!!', account: 'x'),
      startsWith('.denns-iptv-verlauf-profil-'),
    );
  });

  test('Die Datei von IPTV wird gelesen, der neuere Stand gewinnt', () {
    final records = WatchRecord.decode(_iptv);
    expect(records.keys, unorderedEquals(['m5', 'e11']));
    expect(records['m5']!.percent, 33);
    expect(records['m5']!.completed, isFalse);
    expect(records['e11']!.completed, isTrue);
    expect(WatchRecord.decode('kein Verlauf'), isEmpty);

    final newer = WatchRecord.decode(
      _iptv
          .replaceFirst('"p":1200000', '"p":2400000')
          .replaceFirst('"w":1700000000000', '"w":1800000000000'),
    );
    final merged = mergeHistory([records, newer]);
    expect(merged['m5']!.percent, 67);
    expect(mergeHistory([newer, records])['m5']!.percent, 67);
  });

  test('Die Freigabe wird aus dem Netzwerkpfad gelesen', () {
    expect(shareRootOf(r'\\nas\Filme\Serien'), r'\\nas\Filme');
    expect(shareRootOf(r'\\nas\Filme'), r'\\nas\Filme');
    expect(shareRootOf(r'C:\Videos'), isNull);
    expect(shareRootOf(r'\\nas'), isNull);
  });

  test('Die Datei im Wurzelordner der Freigabe wird gelesen', () async {
    const root = r'\\nas\Filme';
    final storage = _Files();
    const account = 'http://anbieter.example:8080|anna';
    final name = historyFileName('Anna', account: account);
    storage.files['$root\\$name'] = utf8.encode(_iptv);
    final records = await readHistoryFile(
      storage,
      root,
      profile: 'Anna',
      account: account,
    );
    expect(records, hasLength(2));
    // Anderes Profil: andere Datei, nichts zu lesen.
    expect(
      await readHistoryFile(storage, root, profile: 'Ben', account: account),
      isEmpty,
    );
  });

  test(
    'IPTV-Geräte im WLAN antworten nur mit dem richtigen Passwort',
    () async {
      const account = 'http://anbieter.example:8080|anna';
      final key = historyFileName('Anna', account: account);
      const secret = 'geheim';

      // Ein Gerät mit IPTV, wie es auf Anfragen antwortet.
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => http.close(force: true));
      http.listen((request) async {
        final parts = request.uri.pathSegments;
        if (parts.length == 3 &&
            parts[0] == 'verlauf' &&
            parts[2] == _mac(secret, 'h GET ${parts[1]}')) {
          request.response.write(_iptv);
        } else {
          request.response.statusCode = HttpStatus.forbidden;
        }
        await request.response.close();
      });
      final udp = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        47995,
      );
      addTearDown(udp.close);
      udp.listen((event) {
        final packet = udp.receive();
        if (packet == null) return;
        final parts = utf8.decode(packet.data).split(' ');
        if (parts.length != 6 || parts[3] != key) return;
        if (parts[5] != _mac(secret, 'q ${parts[2]} $key ${parts[4]}')) return;
        final answer = _mac(secret, 'a ${parts[2]} ${parts[4]} ${http.port}');
        udp.send(
          utf8.encode('V1 a geraet ${http.port} $answer'),
          packet.address,
          packet.port,
        );
      });

      final records = await fetchHistoryFromLan(
        profile: 'Anna',
        account: account,
        secret: secret,
        targets: [InternetAddress.loopbackIPv4],
        port: 47995,
        wait: const Duration(milliseconds: 400),
      );
      expect(records.keys, unorderedEquals(['m5', 'e11']));

      final stranger = await fetchHistoryFromLan(
        profile: 'Anna',
        account: account,
        secret: 'falsch',
        targets: [InternetAddress.loopbackIPv4],
        port: 47995,
        wait: const Duration(milliseconds: 400),
      );
      expect(stranger, isEmpty);
    },
  );
}

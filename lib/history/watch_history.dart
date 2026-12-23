/// Liest den Seh-Verlauf, den Denn's IPTV auf dem NAS und im WLAN abgleicht.
/// Der Downloader spielt nichts ab, er zeigt nur an, was auf anderen Geräten
/// gesehen wurde. Gelesen wird die Datei im Wurzelordner der Freigabe und, wo
/// IPTV-Geräte im WLAN laufen, deren Verlauf.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../storage/storage.dart';

/// Wie weit ein Film oder eine Folge gesehen wurde.
class WatchRecord {
  const WatchRecord({
    required this.isEpisode,
    required this.id,
    required this.positionMs,
    required this.durationMs,
    required this.completed,
    required this.watchedAt,
  });

  final bool isEpisode;
  final int id;
  final int positionMs;
  final int durationMs;
  final bool completed;

  /// Millisekunden seit 1970. Bei zwei Ständen gilt der neuere.
  final int watchedAt;

  String get key => '${isEpisode ? 'e' : 'm'}$id';

  /// 1 bis 99, `null` ohne bekannte Länge oder Stelle.
  int? get percent {
    if (durationMs <= 0 || positionMs <= 0) return null;
    return (positionMs * 100 / durationMs).round().clamp(1, 99);
  }

  /// Liest einen Eintrag der Datei. Serien selbst stehen nicht darin, nur
  /// Filme und Folgen.
  static WatchRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    final kind = json['k'];
    final id = json['i'];
    final position = json['p'];
    final duration = json['d'];
    final watched = json['w'];
    if ((kind != 'movie' && kind != 'episode') ||
        id is! int ||
        position is! int ||
        duration is! int ||
        watched is! int) {
      return null;
    }
    return WatchRecord(
      isEpisode: kind == 'episode',
      id: id,
      positionMs: position,
      durationMs: duration,
      completed: json['c'] == true,
      watchedAt: watched,
    );
  }

  /// Der Text der Datei: eine Liste von Einträgen. Unlesbares ergibt nichts.
  static Map<String, WatchRecord> decode(String text) {
    final result = <String, WatchRecord>{};
    try {
      final json = jsonDecode(text);
      if (json is List) {
        for (final item in json) {
          final record = fromJson(item);
          if (record != null) result[record.key] = record;
        }
      }
    } on FormatException {
      // Kein Verlauf.
    }
    return result;
  }
}

/// Der neuere Stand je Titel.
Map<String, WatchRecord> mergeHistory(
  Iterable<Map<String, WatchRecord>> sources,
) {
  final merged = <String, WatchRecord>{};
  for (final source in sources) {
    for (final record in source.values) {
      final known = merged[record.key];
      if (known == null || record.watchedAt > known.watchedAt) {
        merged[record.key] = record;
      }
    }
  }
  return merged;
}

/// Name der Datei, genau wie in Denn's IPTV: Profilname und Konto beim
/// Anbieter. Dieselben Nummern gelten nur beim selben Anbieter.
String historyFileName(String profile, {required String account}) {
  final safe = profile
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9äöüß]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  var hash = 0;
  for (final unit in account.toLowerCase().codeUnits) {
    hash = (hash * 31 + unit) & 0xFFFFFF;
  }
  return '.denns-iptv-verlauf-${safe.isEmpty ? 'profil' : safe}-'
      '${hash.toRadixString(16)}.json';
}

/// Wurzel der Freigabe zu einem Netzwerkpfad: "\\nas\Filme\Serien" liegt in
/// "\\nas\Filme". `null` für Pfade auf dem Gerät.
String? shareRootOf(String path) {
  if (!isNetworkPath(path)) return null;
  final parts = path.split(RegExp(r'[\\/]+')).where((p) => p.isNotEmpty);
  final list = parts.toList();
  return list.length < 2 ? null : '\\\\${list[0]}\\${list[1]}';
}

/// Liest die Datei der Freigabe. Eine fehlende oder unlesbare ergibt nichts.
Future<Map<String, WatchRecord>> readHistoryFile(
  Storage storage,
  String root, {
  required String profile,
  required String account,
}) async {
  try {
    final path = contextOf(root)
        .join(root, historyFileName(profile, account: account));
    final size = await storage.length(path);
    if (size == null || size <= 0 || size > 8 << 20) return {};
    final bytes = await storage.read(path);
    return bytes == null
        ? {}
        : WatchRecord.decode(utf8.decode(bytes, allowMalformed: true));
  } on Object {
    return {};
  }
}

String _mac(String secret, String message) =>
    Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(message)).toString();

String _random() {
  final random = Random.secure();
  return List.generate(
    8,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Fragt IPTV-Geräte im WLAN nach ihrem Verlauf. Das Passwort des Kontos ist
/// der Schlüssel: Nur wer es kennt, bekommt eine Antwort. Der Downloader hört
/// nicht auf Anfragen und schickt nichts zurück.
Future<Map<String, WatchRecord>> fetchHistoryFromLan({
  required String profile,
  required String account,
  required String secret,
  Iterable<InternetAddress>? targets,
  int port = 47816,
  Duration wait = const Duration(seconds: 3),
}) async {
  final key = historyFileName(profile, account: account);
  RawDatagramSocket? socket;
  try {
    socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    socket.broadcastEnabled = true;
    final id = _random();
    final nonce = '${DateTime.now().millisecondsSinceEpoch}-${_random()}';
    final peers = <String, ({InternetAddress address, int port})>{};
    final own = socket;
    own.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = own.receive();
      if (packet == null) return;
      final parts = utf8.decode(packet.data, allowMalformed: true).split(' ');
      if (parts.length != 5 || parts[0] != 'V1' || parts[1] != 'a') return;
      final answered = int.tryParse(parts[3]);
      if (answered == null) return;
      if (parts[4] != _mac(secret, 'a $id $nonce $answered')) return;
      peers['${packet.address.address}:$answered'] = (
        address: packet.address,
        port: answered,
      );
    }, onError: (Object _) {});
    final question = utf8.encode(
      'V1 q $id $key $nonce ${_mac(secret, 'q $id $key $nonce')}',
    );
    final addresses = (targets ?? await _neighbours()).toList();
    for (var i = 0; i < addresses.length; i++) {
      try {
        own.send(question, addresses[i], port);
      } on SocketException {
        // Diese Adresse ist nicht erreichbar.
      }
      // In Häppchen, sonst verwirft das Netz Pakete.
      if (i % 32 == 31) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
    await Future<void>.delayed(wait);
    final all = <Map<String, WatchRecord>>[];
    for (final peer in peers.values.take(5)) {
      all.add(await _download(peer, nonce, secret));
    }
    return mergeHistory(all);
  } on Object {
    return {};
  } finally {
    socket?.close();
  }
}

Future<Map<String, WatchRecord>> _download(
  ({InternetAddress address, int port}) peer,
  String nonce,
  String secret,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final request = await client.getUrl(
      Uri(
        scheme: 'http',
        host: peer.address.address,
        port: peer.port,
        pathSegments: ['verlauf', nonce, _mac(secret, 'h GET $nonce')],
      ),
    );
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != HttpStatus.ok) return {};
    final body = await utf8.decoder.bind(response).join();
    return body.length > 8 << 20 ? {} : WatchRecord.decode(body);
  } on Object {
    return {};
  } finally {
    client.close(force: true);
  }
}

/// Alle Adressen im eigenen Heimnetz. Manche Geräte hören nicht auf Rundrufe,
/// deshalb wird auch jede einzeln gefragt.
Future<List<InternetAddress>> _neighbours() async {
  final result = <String>{'255.255.255.255'};
  for (final interface in await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  )) {
    for (final address in interface.addresses) {
      final parts = address.address.split('.');
      final first = int.parse(parts[0]);
      final second = int.parse(parts[1]);
      final home =
          first == 10 ||
          (first == 192 && second == 168) ||
          (first == 172 && second >= 16 && second < 32);
      if (!home) continue;
      final net = '${parts[0]}.${parts[1]}.${parts[2]}';
      result.addAll([for (var host = 1; host < 255; host++) '$net.$host']);
      result.add('$net.255');
    }
  }
  return [for (final text in result) InternetAddress(text)];
}

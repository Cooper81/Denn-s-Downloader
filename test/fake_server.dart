import 'dart:convert';
import 'dart:io';

import 'package:denns_downloader/app_model.dart';

/// Kleiner HTTP-Server, der sich wie ein Xtream-Panel verhält und Videos mit
/// Teilabrufen ausliefert.
class FakeServer {
  FakeServer._(this._server) {
    _server.listen(_handle);
  }

  static Future<FakeServer> start() async =>
      FakeServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// Inhalt jeder ausgelieferten Videodatei.
  List<int> video = List.generate(3 << 20, (i) => i % 251);

  /// Bricht die nächste Videoantwort nach so vielen Bytes ab.
  int? cutAfter;

  /// Hält die Videoantwort nach der ersten Hälfte so lange zurück.
  Duration stall = Duration.zero;

  /// Statt des Videos kommt eine Fehlerseite.
  bool errorPage = false;

  final ranges = <String?>[];

  /// Reihenfolge der Abrufe von Bildern und Videos.
  final fetched = <String>[];

  String get url => 'http://127.0.0.1:${_server.port}';

  Future<void> close() => _server.close(force: true);

  static const _json = {
    '': {
      'user_info': {
        'auth': 1,
        'status': 'Active',
        'max_connections': '1',
        'exp_date': '4102444800',
      },
    },
    'get_vod_categories': [
      {'category_id': '1', 'category_name': 'Abenteuer'},
    ],
    'get_vod_streams': [
      {
        'stream_id': 11,
        'name': 'Die Reise: Teil 1?',
        'category_id': '1',
        'container_extension': 'mkv',
      },
    ],
    'get_vod_info': {
      'info': {'plot': 'Eine erfundene Geschichte.', 'genre': 'Abenteuer'},
    },
    'get_series_categories': [
      {'category_id': '2', 'category_name': 'Krimi'},
    ],
    'get_series': [
      {'series_id': 5, 'name': 'Nordlicht', 'category_id': '2'},
    ],
    'get_series_info': {
      'info': {'plot': 'Erfundene Fälle.'},
      'episodes': {
        '1': [
          {'id': '101', 'episode_num': 1, 'title': 'Nordlicht - S01E01 - Ebbe'},
          {'id': '102', 'episode_num': 2, 'title': 'Flut'},
        ],
      },
    },
  };

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.uri.path.endsWith('player_api.php')) {
        final query = request.uri.queryParameters;
        response.add(
          utf8.encode(
            jsonEncode(
              query['password'] == 'geheim'
                  ? _json[query['action'] ?? '']
                  : {
                      'user_info': {'auth': 0},
                    },
            ),
          ),
        );
      } else if (request.uri.path.startsWith('/img/')) {
        fetched.add(request.uri.pathSegments.last);
        response.add([1, 2, 3]);
      } else {
        fetched.add(request.uri.pathSegments.last);
        await _video(request);
      }
      await response.close();
    } on Object {
      // Die App hat abgebrochen.
    }
  }

  Future<void> _video(HttpRequest request) async {
    final response = request.response;
    final range = request.headers.value('range');
    ranges.add(range);
    if (errorPage) {
      response.headers.contentType = ContentType.html;
      response.write('<html>max connections</html>');
      return;
    }
    var start = 0;
    if (range != null) {
      start = int.parse(range.substring(6, range.indexOf('-')));
      if (start >= video.length) {
        response.statusCode = 416;
        response.headers.set('content-range', 'bytes */${video.length}');
        return;
      }
      response.statusCode = 206;
      response.headers.set(
        'content-range',
        'bytes $start-${video.length - 1}/${video.length}',
      );
    }
    response.headers.contentType = ContentType('video', 'x-matroska');
    response.contentLength = video.length - start;
    final cut = cutAfter;
    if (cut != null) {
      cutAfter = null;
      final socket = await response.detachSocket();
      socket.add(video.sublist(start, start + cut));
      await socket.flush();
      socket.destroy();
      return;
    }
    final half = start + (video.length - start) ~/ 2;
    response.add(video.sublist(start, half));
    await response.flush();
    await Future<void>.delayed(stall);
    response.add(video.sublist(half));
  }
}

class MemoryPasswords implements PasswordStore {
  final values = <int, String>{};

  @override
  Future<String?> read(int profile) async => values[profile];

  @override
  Future<void> write(int profile, String? password) async =>
      password == null ? values.remove(profile) : values[profile] = password;
}

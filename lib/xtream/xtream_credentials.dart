import 'xtream_exception.dart';

class XtreamCredentials {
  const XtreamCredentials({
    required this.serverUrl,
    required this.username,
    required this.password,
  });

  /// Bereinigt Benutzereingaben, siehe [normalizeServerUrl].
  factory XtreamCredentials.fromInput({
    required String serverUrl,
    required String username,
    required String password,
  }) => XtreamCredentials(
    serverUrl: normalizeServerUrl(serverUrl),
    username: username.trim(),
    password: password.trim(),
  );

  final String serverUrl;
  final String username;
  final String password;

  /// Ergänzt ein fehlendes "http://" und entfernt alles, was beim Kopieren
  /// eines kompletten Links mitkommt (get.php, Zugangsdaten, Schrägstriche).
  static String normalizeServerUrl(String input) {
    var text = input.trim();
    if (!text.contains('://')) text = 'http://$text';
    final uri = Uri.tryParse(text);
    if (uri == null ||
        text.contains(RegExp(r'\s')) ||
        uri.host.isEmpty ||
        !(uri.isScheme('http') || uri.isScheme('https'))) {
      throw const XtreamException(XtreamError.invalidServerUrl);
    }
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty && segments.last.endsWith('.php')) {
      segments.removeLast();
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      pathSegments: segments,
    ).toString();
  }

  Uri _uri(List<String> path, [Map<String, String>? query]) {
    final base = Uri.parse(serverUrl);
    return base.replace(
      pathSegments: [...base.pathSegments.where((s) => s.isNotEmpty), ...path],
      queryParameters: query,
    );
  }

  Uri apiUri([Map<String, String> parameters = const {}]) => _uri(
    ['player_api.php'],
    {'username': username, 'password': password, ...parameters},
  );

  Uri movieUri(int streamId, String extension) =>
      _uri(['movie', username, password, '$streamId.$extension']);

  Uri episodeUri(int episodeId, String extension) =>
      _uri(['series', username, password, '$episodeId.$extension']);
}

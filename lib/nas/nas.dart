/// Ein NAS oder PC im Heimnetz. Das Passwort liegt getrennt im sicheren
/// Speicher.
class NasServer {
  const NasServer({
    required this.id,
    required this.name,
    required this.host,
    required this.username,
    this.share = '',
  });

  static NasServer? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final host = json['host'];
    if (id is! int || host is! String || host.isEmpty) return null;
    return NasServer(
      id: id,
      name: json['name'] as String? ?? host,
      host: host,
      username: json['username'] as String? ?? '',
      share: json['share'] as String? ?? '',
    );
  }

  final int id;
  final String name;
  final String host;

  /// Leer für den Zugriff als Gast.
  final String username;

  /// Freigabe, in der die Ordnerwahl beginnt. Leer zeigt alle.
  final String share;

  /// Kennung im Passwortspeicher, negativ, um nicht mit Profilen zu kollidieren.
  int get passwordId => -id;

  String get root => '\\\\$host';

  /// Gehört der Pfad zu diesem Server?
  bool holds(String path) =>
      path.toLowerCase().startsWith('${root.toLowerCase()}\\');

  Map<String, Object> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'username': username,
    'share': share,
  };

  /// Macht aus "smb://nas/Filme" oder "\\nas\Filme" Adresse und Freigabe.
  static (String host, String share) parseAddress(String input) {
    final parts = input
        .trim()
        .replaceFirst(RegExp(r'^smb:', caseSensitive: false), '')
        .split(RegExp(r'[\\/]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    return parts.isEmpty ? ('', '') : (parts.first, parts.skip(1).join('\\'));
  }
}

class NasException implements Exception {
  const NasException(this.message);

  final String message;
}

/// Zugang zu einem Server im Netz.
abstract class NasAccess {
  /// Meldet an. Wirft [NasException], wenn das nicht gelingt.
  Future<void> connect(NasServer server, String password);

  /// Namen der Freigaben mit Dateien.
  Future<List<String>> shares(NasServer server);
}

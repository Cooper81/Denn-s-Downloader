enum XtreamError {
  invalidServerUrl('Die Server-Adresse ist ungültig.'),
  unauthorized('Benutzername oder Passwort ist falsch.'),
  forbidden('Der Server hat den Zugriff verweigert.'),
  unreachable('Der Server ist nicht erreichbar.'),
  timeout('Der Server antwortet nicht rechtzeitig.'),
  serverError('Der Server meldet einen Fehler.'),
  invalidResponse('Die Antwort des Servers ist kein gültiges Xtream-Format.');

  const XtreamError(this.message);

  final String message;
}

/// Enthält bewusst weder URL noch Originalfehler: In beiden steht das Passwort.
class XtreamException implements Exception {
  const XtreamException(this.error, {this.statusCode});

  final XtreamError error;
  final int? statusCode;

  String get message =>
      statusCode == null ? error.message : '${error.message} ($statusCode)';

  @override
  String toString() => 'XtreamException: $message';
}

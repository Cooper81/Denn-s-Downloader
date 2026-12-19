import 'dart:async';

import 'package:dio/dio.dart';

/// Fragt beim Server nach der Dateigröße eines Films oder einer Folge, ohne
/// sie zu laden. Die Anfragen laufen nacheinander, damit Anbieter mit wenigen
/// Verbindungen nicht blockieren. Ergebnisse bleiben im Speicher.
class SizeLookup {
  SizeLookup({Dio? dio})
    : _dio =
          dio ?? Dio(BaseOptions(headers: {'User-Agent': 'DennsDownloader'}));

  final Dio _dio;
  final _known = <String, int?>{};
  Future<void> _queue = Future.value();

  /// Was schon bekannt ist, ohne den Server zu fragen.
  int? known(String key) => _known[key];

  /// Größe in Bytes oder `null`, wenn der Server sie nicht nennt. [key]
  /// bestimmt, was als gleiche Datei gilt, die Adresse selbst enthält
  /// Zugangsdaten und wird nirgends gespeichert.
  Future<int?> sizeOf(String key, Uri uri, {bool Function()? skip}) {
    if (_known.containsKey(key)) return Future.value(_known[key]);
    final result = _queue.then((_) async {
      if (_known.containsKey(key)) return _known[key];
      // Erst jetzt ist die Anfrage an der Reihe: Lädt inzwischen etwas?
      if (skip?.call() ?? false) return null;
      final size = await _ask(uri);
      // Nur Antworten merken. Ein Netzfehler darf es später noch einmal
      // versuchen.
      if (size != null) _known[key] = size;
      return size;
    });
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<int?> _ask(Uri uri) async {
    // Zuerst ein Bereich von einem Byte: Das erlauben fast alle Anbieter. Die
    // Verbindung wird gleich wieder freigegeben, viele Konten haben nur eine.
    try {
      final response = await _dio.getUri<ResponseBody>(
        uri,
        options: Options(
          responseType: ResponseType.stream,
          headers: {'Range': 'bytes=0-0'},
          receiveTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 10),
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      unawaited(response.data?.stream.listen(null).cancel());
      final range = response.headers.value('content-range') ?? '';
      final total = int.tryParse(
        RegExp(r'/(\d+)$').firstMatch(range)?.group(1) ?? '',
      );
      final size =
          total ??
          int.tryParse(
            response.headers.value(Headers.contentLengthHeader) ?? '',
          );
      // Ohne Bereichsunterstützung antwortet der Server mit der ganzen Datei:
      // dann ist die Länge die Größe. Bei 206 wäre sie nur 1.
      if (size != null && size > 1) return size;
    } on Object {
      // Weiter mit HEAD.
    }
    try {
      final head = await _dio.headUri<Object?>(
        uri,
        options: Options(
          receiveTimeout: const Duration(seconds: 10),
          sendTimeout: const Duration(seconds: 10),
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      final length = int.tryParse(
        head.headers.value(Headers.contentLengthHeader) ?? '',
      );
      return length != null && length > 1 ? length : null;
    } on Object {
      return null;
    }
  }
}

/// Schätzt die Größe einer Staffel aus der ersten Folge: nach Laufzeit, wenn
/// alle Folgen eine nennen, sonst nach Anzahl.
int estimateSeasonBytes(int firstBytes, List<Duration?> durations) {
  if (durations.isEmpty) return firstBytes;
  final first = durations.first?.inSeconds ?? 0;
  if (first <= 0 || durations.any((d) => d == null)) {
    return firstBytes * durations.length;
  }
  final total = durations.fold<int>(0, (sum, d) => sum + d!.inSeconds);
  return (firstBytes * (total / first)).round();
}

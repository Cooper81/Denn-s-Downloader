/// Tolerante Leser für Xtream-Antworten. Panels liefern Zahlen mal als Text,
/// mal als Zahl, und leere Objekte gern als leere Liste.
library;

Map<String, dynamic> readMap(Object? value) =>
    value is Map<String, dynamic> ? value : const {};

/// Alle Objekte aus einer Liste oder aus den Werten eines Objekts.
Iterable<Map<String, dynamic>> readObjects(Object? value) => switch (value) {
  final List<dynamic> list => list.whereType<Map<String, dynamic>>(),
  final Map<String, dynamic> map =>
    map.values.whereType<Map<String, dynamic>>(),
  _ => const [],
};

String? readString(Object? value) {
  if (value is! String && value is! num && value is! bool) return null;
  final text = value.toString().trim();
  return text.isEmpty || text == 'null' ? null : text;
}

int? readInt(Object? value) => switch (value) {
  final int number => number,
  final double number when number.isFinite => number.toInt(),
  final String text =>
    int.tryParse(text.trim()) ?? readInt(double.tryParse(text.trim())),
  _ => null,
};

double? readDouble(Object? value) {
  final number = switch (value) {
    final num number => number.toDouble(),
    final String text => double.tryParse(text.trim().replaceAll(',', '.')),
    _ => null,
  };
  return number != null && number.isFinite ? number : null;
}

bool readBool(Object? value) =>
    value == true || value == 1 || value == '1' || value == 'true';

/// Unix-Zeit in Sekunden. 0 und fehlende Werte bedeuten "nicht gesetzt".
DateTime? readUnixTime(Object? value) {
  final seconds = readInt(value);
  // Obergrenze: Jahr 9999, darüber lehnt DateTime den Wert ab.
  if (seconds == null || seconds <= 0 || seconds > 253402300799) return null;
  return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
}

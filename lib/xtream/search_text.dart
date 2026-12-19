const _replacements = {
  'ß': 'ss',
  'æ': 'ae',
  'œ': 'oe',
  'ø': 'o',
  'ł': 'l',
  'đ': 'd',
  'ı': 'i',
};

const _accents = {
  'a': 'àáâãäåāăą',
  'c': 'çćĉċč',
  'd': 'ďð',
  'e': 'èéêëēĕėęě',
  'g': 'ĝğġģ',
  'h': 'ĥħ',
  'i': 'ìíîïĩīĭį',
  'k': 'ķ',
  'l': 'ĺļľ',
  'n': 'ñńņň',
  'o': 'òóôõöōŏő',
  'r': 'ŕŗř',
  's': 'śŝşšș',
  't': 'ţťŧț',
  'u': 'ùúûüũūŭůűų',
  'w': 'ŵ',
  'y': 'ýÿŷ',
  'z': 'źżž',
};

final Map<int, String> _folding = {
  for (final MapEntry(:key, :value) in _replacements.entries)
    key.codeUnitAt(0): value,
  for (final MapEntry(:key, :value) in _accents.entries)
    for (final unit in value.codeUnits) unit: key,
};

/// Vergleichsform für die Suche: klein geschrieben und ohne Akzente, damit
/// "uber" auch "Über" findet. SQLite kann das von Haus aus nur für ASCII.
String foldForSearch(String text) {
  final lower = text.toLowerCase();
  final buffer = StringBuffer();
  for (final unit in lower.codeUnits) {
    final replacement = unit < 128 ? null : _folding[unit];
    replacement == null
        ? buffer.writeCharCode(unit)
        : buffer.write(replacement);
  }
  return buffer.toString();
}

/// Namen für Ordner und Dateien, die Windows und gängige NAS annehmen.
library;

final _forbidden = RegExp(r'[\\/:*?"<>|\x00-\x1F\s]+');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$',
  caseSensitive: false,
);
final _trailing = RegExp(r'[. ]+$');

String safeName(String text, {int max = 90}) {
  var name = text.replaceAll(_forbidden, ' ').trim();
  if (name.length > max) {
    // Kein halbes Zeichen (Surrogatpaar) am Ende stehen lassen.
    var end = max;
    if ((name.codeUnitAt(end - 1) & 0xFC00) == 0xD800) end--;
    name = name.substring(0, end);
  }
  name = name.replaceFirst(_trailing, '').trim();
  if (name.isEmpty) return 'Unbenannt';
  return _reserved.hasMatch(name) ? '_$name' : name;
}

/// Name der Folge ohne das, was viele Panels voranstellen, zum Beispiel
/// "Meine Serie - S01E03 - Der Anfang". Ohne eigenen Namen "Folge 3".
String episodeTitle(String title, {required int number}) {
  final match = RegExp(
    r's\d{1,3}\s*[ex]\s*\d{1,4}',
    caseSensitive: false,
  ).firstMatch(title);
  final name = (match == null ? title : title.substring(match.end))
      .replaceFirst(RegExp(r'^[\s\-–—:.|_]+'), '')
      .trim();
  return name.isEmpty ? 'Folge $number' : name;
}

/// "S01E03", so erkennen auch Plex, Jellyfin und Kodi die Folge.
String episodeCode(int season, int episode) =>
    'S${'$season'.padLeft(2, '0')}E${'$episode'.padLeft(2, '0')}';

import '../storage/storage.dart';
import 'download_item.dart';

const _videos = {
  'mkv', 'mp4', 'm4v', 'avi', 'mov', 'wmv', 'ts', 'm2ts', 'mpg', 'mpeg',
  'webm', 'flv', //
};

/// So benennt die App ihre Dateien: "… [123].mkv".
final _file = RegExp(r'^(.*) \[(\d+)\]\.([A-Za-z0-9]+)$');
final _episode = RegExp(r'^.*? - (S\d+E\d+) - (.*)$');
final _season = RegExp(r'^(Staffel \d+|Specials)$', caseSensitive: false);

typedef _Entry = ({String name, bool isDirectory, int size});

/// Liest, was in den Ordnern für Filme und Serien liegt, egal welches Gerät
/// es geladen hat. Wirft [FileSystemException], wenn etwas nicht lesbar ist,
/// damit nie ein halbes Ergebnis als Stand gilt.
Future<List<DownloadItem>> scanFolders(
  Storage storage, {
  required int profile,
  String? movies,
  String? series,
}) async {
  final found = <DownloadItem>[];

  Future<List<_Entry>> list(String folder) async => [
    for (final e in await storage.list(folder) ?? const <_Entry>[])
      // Versteckte und Systemordner des NAS.
      if (!e.name.startsWith(RegExp(r'[.@#$]'))) e,
  ];

  void add(String folder, _Entry entry, {String? show, String? showFolder}) {
    final match = _file.firstMatch(entry.name);
    if (match == null || entry.isDirectory) return;
    final [name!, id!, extension!] = match.groups([1, 2, 3]);
    if (!_videos.contains(extension.toLowerCase())) return;
    final path = contextOf(folder);
    final base = path.join(folder, '$name [$id]');
    var label = name;
    if (show != null) {
      final parts = _episode.firstMatch(name);
      label = parts == null
          ? '$show · $name'
          : '$show · ${parts[1]} · ${parts[2]}';
    }
    found.add(
      DownloadItem(
        profile: profile,
        isEpisode: show != null,
        id: int.parse(id),
        extension: extension,
        label: label,
        path: path.join(folder, entry.name),
        posterPath: showFolder == null
            ? '$base-poster'
            : path.join(showFolder, 'poster'),
        thumbPath: show == null ? null : '$base-thumb',
        state: DownloadState.done,
        received: entry.size,
        total: entry.size,
      ),
    );
  }

  if (movies != null) {
    for (final entry in await list(movies)) {
      if (!entry.isDirectory) {
        add(movies, entry);
        continue;
      }
      final folder = contextOf(movies).join(movies, entry.name);
      for (final file in await list(folder)) {
        add(folder, file);
      }
    }
  }
  if (series != null) {
    final path = contextOf(series);
    for (final show in await list(series)) {
      if (!show.isDirectory) continue;
      final showFolder = path.join(series, show.name);
      for (final season in await list(showFolder)) {
        if (!season.isDirectory || !_season.hasMatch(season.name)) continue;
        final folder = path.join(showFolder, season.name);
        for (final file in await list(folder)) {
          add(folder, file, show: show.name, showFolder: showFolder);
        }
      }
    }
  }
  return found;
}

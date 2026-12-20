import '../storage/storage.dart';
import '../xtream/xtream_credentials.dart';
import '../xtream/xtream_models.dart';
import 'file_names.dart';

enum DownloadState { waiting, running, paused, done, failed }

/// Ein Film oder eine Folge in der Download-Liste. Enthält bewusst keine
/// Adresse: In der stehen die Zugangsdaten.
class DownloadItem {
  const DownloadItem({
    required this.profile,
    required this.isEpisode,
    required this.id,
    required this.extension,
    required this.label,
    required this.path,
    this.poster,
    this.posterPath,
    this.thumb,
    this.thumbPath,
    this.received = 0,
    this.total = 0,
    this.state = DownloadState.waiting,
    this.error,
    this.fallback = false,
    this.parts = '',
    this.seriesId,
  });

  /// Zielpfad: `<Filme>\<Name>\<Name> [id].mkv`.
  factory DownloadItem.movie(
    XtreamMovie movie, {
    required int profile,
    required String folder,
  }) {
    final name = safeName(movie.name);
    final extension = safeName(movie.extension, max: 8);
    final file = '$name [${movie.id}]';
    return DownloadItem(
      profile: profile,
      isEpisode: false,
      id: movie.id,
      extension: extension,
      label: movie.name,
      path: contextOf(folder).join(folder, name, '$file.$extension'),
      poster: movie.poster,
      posterPath: contextOf(folder).join(folder, name, '$file-poster'),
    );
  }

  /// Zielpfad: `<Serien>\<Serie>\Staffel 1\<Serie> - S01E01 - <Titel> [id].mkv`.
  factory DownloadItem.episode(
    XtreamSeries series,
    XtreamEpisode episode, {
    required int profile,
    required String folder,
  }) {
    final show = safeName(series.name, max: 60);
    final code = episodeCode(episode.season, episode.number);
    final title = episodeTitle(episode.title, number: episode.number);
    final extension = safeName(episode.extension, max: 8);
    final file = safeName('$show - $code - $title', max: 110);
    final season = episode.season == 0
        ? 'Specials'
        : 'Staffel ${episode.season}';
    return DownloadItem(
      profile: profile,
      seriesId: series.id,
      isEpisode: true,
      id: episode.id,
      extension: extension,
      label: '${series.name} · $code · $title',
      path: contextOf(folder)
          .join(folder, show, season, '$file [${episode.id}].$extension'),
      poster: series.cover,
      thumb: episode.image,
      thumbPath: contextOf(folder)
          .join(folder, show, season, '$file [${episode.id}]-thumb'),
      posterPath: contextOf(folder).join(folder, show, 'poster'),
    );
  }

  static String movieKey(int profile, int id) => '$profile:m$id';
  static String episodeKey(int profile, int id) => '$profile:e$id';

  /// Zu welchem Zugang der Titel gehört. Nur mit ihm lässt er sich laden, und
  /// die Nummern verschiedener Anbieter überschneiden sich.
  final int profile;

  final bool isEpisode;
  final int id;
  final String extension;
  final String label;

  /// Vollständiger Zielpfad, lokal oder `\\NAS\Freigabe\...`.
  final String path;
  final String? poster;

  /// Ziel des Vorschaubilds, ohne Dateiendung.
  final String? posterPath;

  /// Bild der einzelnen Folge und sein Ziel, ohne Dateiendung.
  final String? thumb;
  final String? thumbPath;
  final int received;

  /// 0, solange der Server keine Größe nennt.
  final int total;
  final DownloadState state;
  final String? error;

  /// Das NAS war nicht erreichbar, deshalb liegt die Datei auf dem Gerät.
  final bool fallback;

  /// Derselbe Titel unter [folder] statt im bisherigen Ordner. Die Unterordner
  /// (Name, bei Folgen Serie und Staffel) bleiben.
  DownloadItem movedTo(String folder) {
    String? move(String? old, int levels) {
      if (old == null) return null;
      final parts = contextOf(old).split(old);
      return contextOf(folder)
          .joinAll([folder, ...parts.sublist(parts.length - levels)]);
    }

    final levels = isEpisode ? 3 : 2;
    return DownloadItem(
      profile: profile,
      isEpisode: isEpisode,
      id: id,
      extension: extension,
      label: label,
      path: move(path, levels)!,
      poster: poster,
      posterPath: move(posterPath, 2),
      thumb: thumb,
      thumbPath: move(thumbPath, levels),
      total: total,
      state: state,
      fallback: true,
      seriesId: seriesId,
    );
  }

  /// Beim Laden mit mehreren Verbindungen: die Nummern der fertigen Stücke.
  /// Dann hat die Teildatei Lücken und ihre Länge sagt nichts aus.
  final String parts;

  /// Bei Folgen die Nummer der Serie, für deren Beschreibung.
  final int? seriesId;

  String get key => isEpisode ? episodeKey(profile, id) : movieKey(profile, id);
  String get partPath => '$path.part';
  double? get progress => total <= 0 ? null : (received / total).clamp(0, 1);

  Uri uri(XtreamCredentials credentials) => isEpisode
      ? credentials.episodeUri(id, extension)
      : credentials.movieUri(id, extension);

  DownloadItem copyWith({
    int? received,
    int? total,
    DownloadState? state,
    String? error,
    String? parts,
  }) {
    final next = state ?? this.state;
    return DownloadItem(
      profile: profile,
      isEpisode: isEpisode,
      id: id,
      extension: extension,
      label: label,
      path: path,
      poster: poster,
      posterPath: posterPath,
      thumb: thumb,
      thumbPath: thumbPath,
      received: received ?? this.received,
      total: total ?? this.total,
      state: next,
      // Eine Fehlermeldung gehört nur zum gescheiterten Zustand.
      error: next == DownloadState.failed ? error ?? this.error : null,
      fallback: fallback,
      parts: parts ?? this.parts,
      seriesId: seriesId,
    );
  }

  Map<String, Object?> toJson() => {
    'profile': profile,
    'isEpisode': isEpisode,
    'id': id,
    'extension': extension,
    'label': label,
    'path': path,
    'poster': poster,
    'posterPath': posterPath,
    'thumb': thumb,
    'thumbPath': thumbPath,
    'received': received,
    'total': total,
    // Was beim Beenden lief, wartet beim nächsten Start wieder.
    'state': state == DownloadState.running
        ? DownloadState.waiting.name
        : state.name,
    'error': error,
    'fallback': fallback,
    'parts': parts,
    'seriesId': seriesId,
  };

  static DownloadItem? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final extension = json['extension'];
    final label = json['label'];
    final path = json['path'];
    if (id is! int ||
        extension is! String ||
        label is! String ||
        path is! String) {
      return null;
    }
    return DownloadItem(
      // Listen aus der Fassung ohne Profile gehören zum ersten.
      profile: json['profile'] as int? ?? 1,
      isEpisode: json['isEpisode'] == true,
      id: id,
      extension: extension,
      label: label,
      path: path,
      poster: json['poster'] as String?,
      posterPath: json['posterPath'] as String?,
      thumb: json['thumb'] as String?,
      thumbPath: json['thumbPath'] as String?,
      received: json['received'] as int? ?? 0,
      total: json['total'] as int? ?? 0,
      state:
          DownloadState.values.asNameMap()[json['state']] ??
          DownloadState.paused,
      error: json['error'] as String?,
      fallback: json['fallback'] == true,
      parts: json['parts'] as String? ?? '',
      seriesId: json['seriesId'] as int?,
    );
  }
}

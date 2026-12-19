import 'json_read.dart';

/// Konto- und Serverdaten aus der Anmeldung.
class XtreamAccount {
  const XtreamAccount({
    required this.status,
    required this.isTrial,
    required this.activeConnections,
    required this.maxConnections,
    this.createdAt,
    this.expiresAt,
  });

  factory XtreamAccount.fromJson(Map<String, dynamic> user) => XtreamAccount(
    status: readString(user['status']) ?? 'Active',
    isTrial: readBool(user['is_trial']),
    activeConnections: readInt(user['active_cons']) ?? 0,
    maxConnections: readInt(user['max_connections']) ?? 0,
    createdAt: readUnixTime(user['created_at']),
    expiresAt: readUnixTime(user['exp_date']),
  );

  /// Text des Servers, üblich sind Active, Expired, Banned und Disabled.
  final String status;
  final bool isTrial;
  final int activeConnections;

  /// 0 bedeutet: vom Server nicht angegeben oder unbegrenzt.
  final int maxConnections;
  final DateTime? createdAt;

  /// `null` bedeutet unbegrenzt gültig.
  final DateTime? expiresAt;
}

class XtreamCategory {
  const XtreamCategory({required this.id, required this.name});

  static XtreamCategory? fromJson(Map<String, dynamic> json) {
    final id = readString(json['category_id']);
    if (id == null) return null;
    return XtreamCategory(
      id: id,
      name: readString(json['category_name']) ?? id,
    );
  }

  final String id;
  final String name;
}

/// Leer, wenn der Eintrag keiner Kategorie zugeordnet ist.
String _categoryId(Map<String, dynamic> json) {
  final ids = json['category_ids'];
  return readString(json['category_id']) ??
      (ids is List && ids.isNotEmpty ? readString(ids.first) : null) ??
      '';
}

double? _rating(Map<String, dynamic> json) {
  final rating = readDouble(json['rating']);
  if (rating != null && rating > 0) return rating;
  final outOfFive = readDouble(json['rating_5based']);
  return outOfFive != null && outOfFive > 0 ? outOfFive * 2 : null;
}

class XtreamMovie {
  const XtreamMovie({
    required this.id,
    required this.name,
    required this.categoryId,
    required this.extension,
    this.poster,
    this.rating,
    this.addedAt,
  });

  static XtreamMovie? fromJson(Map<String, dynamic> json) {
    final id = readInt(json['stream_id']);
    if (id == null) return null;
    return XtreamMovie(
      id: id,
      name: readString(json['name']) ?? 'Film $id',
      categoryId: _categoryId(json),
      extension: readString(json['container_extension']) ?? 'mp4',
      poster: readString(json['stream_icon']),
      rating: _rating(json),
      addedAt: readUnixTime(json['added']),
    );
  }

  final int id;
  final String name;
  final String categoryId;
  final String extension;
  final String? poster;

  /// Skala 0 bis 10.
  final double? rating;
  final DateTime? addedAt;
}

class XtreamSeries {
  const XtreamSeries({
    required this.id,
    required this.name,
    required this.categoryId,
    this.cover,
    this.rating,
    this.updatedAt,
  });

  static XtreamSeries? fromJson(Map<String, dynamic> json) {
    final id = readInt(json['series_id']);
    if (id == null) return null;
    return XtreamSeries(
      id: id,
      name: readString(json['name']) ?? 'Serie $id',
      categoryId: _categoryId(json),
      cover: readString(json['cover']),
      rating: _rating(json),
      updatedAt: readUnixTime(json['last_modified']),
    );
  }

  final int id;
  final String name;
  final String categoryId;
  final String? cover;
  final double? rating;
  final DateTime? updatedAt;
}

/// Gemeinsame Beschreibungsdaten von Filmen und Serien.
class XtreamInfo {
  const XtreamInfo({
    this.plot,
    this.cast,
    this.director,
    this.genre,
    this.releaseDate,
    this.rating,
    this.image,
    this.backdrop,
    this.trailer,
  });

  factory XtreamInfo.fromJson(Map<String, dynamic> info) {
    String? first(List<String> keys) {
      for (final key in keys) {
        final value = readString(info[key]);
        if (value != null) return value;
      }
      return null;
    }

    final backdrops = info['backdrop_path'];
    return XtreamInfo(
      plot: first(['plot', 'description']),
      cast: first(['cast', 'actors']),
      director: first(['director']),
      genre: first(['genre']),
      releaseDate: first(['releasedate', 'releaseDate', 'release_date']),
      rating: _rating(info),
      image: first(['cover_big', 'movie_image', 'cover']),
      backdrop: backdrops is List
          ? backdrops.map(readString).nonNulls.firstOrNull
          : readString(backdrops),
      trailer: first(['youtube_trailer']),
    );
  }

  final String? plot;
  final String? cast;
  final String? director;
  final String? genre;
  final String? releaseDate;
  final double? rating;
  final String? image;
  final String? backdrop;

  /// YouTube-Kennung oder vollständiger Link, je nach Panel.
  final String? trailer;
}

Duration? _duration(Map<String, dynamic> info) {
  final seconds = readInt(info['duration_secs']);
  if (seconds != null && seconds > 0) return Duration(seconds: seconds);
  final parts = (readString(info['duration']) ?? '').split(':');
  if (parts.length != 3) return null;
  final numbers = parts.map(int.tryParse).nonNulls.toList();
  if (numbers.length != 3) return null;
  final duration = Duration(
    hours: numbers[0],
    minutes: numbers[1],
    seconds: numbers[2],
  );
  return duration > Duration.zero ? duration : null;
}

class XtreamMovieDetails {
  const XtreamMovieDetails({required this.info, this.duration, this.extension});

  factory XtreamMovieDetails.fromJson(Map<String, dynamic> json) {
    final info = readMap(json['info']);
    return XtreamMovieDetails(
      info: XtreamInfo.fromJson(info),
      duration: _duration(info),
      extension: readString(readMap(json['movie_data'])['container_extension']),
    );
  }

  final XtreamInfo info;
  final Duration? duration;
  final String? extension;
}

class XtreamSeriesDetails {
  const XtreamSeriesDetails({required this.info, required this.seasons});

  factory XtreamSeriesDetails.fromJson(Map<String, dynamic> json) {
    final seasonInfo = {
      for (final season in readObjects(json['seasons']))
        ?readInt(season['season_number']): season,
    };

    // "episodes" ist je nach Panel {"1": [...]}, [[...]] oder eine flache Liste.
    final bySeason = <int, List<XtreamEpisode>>{};
    void add(Map<String, dynamic> episode, int? season) {
      final parsed = XtreamEpisode.fromJson(episode, season);
      if (parsed != null) (bySeason[parsed.season] ??= []).add(parsed);
    }

    final groups = switch (json['episodes']) {
      final Map<String, dynamic> map => map.entries.map(
        (entry) => (int.tryParse(entry.key), entry.value),
      ),
      final List<dynamic> list => list.map((value) => (null, value)),
      _ => const <(int?, Object?)>[],
    };
    for (final (season, group) in groups) {
      if (group is Map<String, dynamic> && group.containsKey('id')) {
        add(group, season);
      } else {
        for (final episode in readObjects(group)) {
          add(episode, season);
        }
      }
    }

    return XtreamSeriesDetails(
      info: XtreamInfo.fromJson(readMap(json['info'])),
      seasons: [
        for (final number in bySeason.keys.toList()..sort())
          XtreamSeason(
            number: number,
            name: readString(seasonInfo[number]?['name']) ?? 'Staffel $number',
            cover: readString(seasonInfo[number]?['cover']),
            episodes: bySeason[number]!
              ..sort((a, b) => a.number.compareTo(b.number)),
          ),
      ],
    );
  }

  final XtreamInfo info;

  /// Aufsteigend sortiert und nur Staffeln mit Folgen.
  final List<XtreamSeason> seasons;

  /// Die Folge nach [episodeId], auch über Staffelgrenzen hinweg.
  XtreamEpisode? episodeAfter(int episodeId) {
    final all = seasons.expand((season) => season.episodes).toList();
    final index = all.indexWhere((episode) => episode.id == episodeId);
    return index < 0 || index + 1 >= all.length ? null : all[index + 1];
  }
}

class XtreamSeason {
  const XtreamSeason({
    required this.number,
    required this.name,
    required this.episodes,
    this.cover,
  });

  final int number;
  final String name;
  final String? cover;
  final List<XtreamEpisode> episodes;
}

class XtreamEpisode {
  const XtreamEpisode({
    required this.id,
    required this.season,
    required this.number,
    required this.title,
    required this.extension,
    this.plot,
    this.image,
    this.duration,
  });

  static XtreamEpisode? fromJson(Map<String, dynamic> json, int? season) {
    final id = readInt(json['id']);
    if (id == null) return null;
    final info = readMap(json['info']);
    final number = readInt(json['episode_num']) ?? 0;
    return XtreamEpisode(
      id: id,
      season: readInt(json['season']) ?? season ?? 1,
      number: number,
      title: readString(json['title']) ?? 'Folge $number',
      extension: readString(json['container_extension']) ?? 'mp4',
      plot: readString(info['plot']),
      image: readString(info['movie_image']),
      duration: _duration(info),
    );
  }

  final int id;
  final int season;
  final int number;
  final String title;
  final String extension;
  final String? plot;
  final String? image;
  final Duration? duration;
}

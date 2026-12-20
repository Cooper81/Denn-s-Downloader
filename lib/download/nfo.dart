/// Beschreibungsdateien im Format von Kodi und Jellyfin.
library;

class Nfo {
  const Nfo({
    required this.title,
    this.plot,
    this.genre,
    this.released,
    this.rating,
    this.cast,
    this.director,
    this.season,
    this.episode,
  });

  final String title;
  final String? plot;
  final String? genre;
  final String? released;
  final double? rating;
  final String? cast;
  final String? director;
  final int? season;
  final int? episode;

  /// Ohne Handlung und Angaben lohnt sich keine Datei.
  bool get isEmpty =>
      plot == null && genre == null && released == null && cast == null;

  /// [kind] ist "movie", "tvshow" oder "episodedetails".
  String toXml(String kind) {
    final out = StringBuffer(
      '<?xml version="1.0" encoding="UTF-8"?>\n<$kind>\n',
    );
    void add(String tag, Object? value) {
      if (value != null) out.write('  <$tag>${_escape('$value')}</$tag>\n');
    }

    add('title', title);
    add('plot', plot);
    add('genre', genre);
    add('premiered', released);
    add('rating', rating?.toStringAsFixed(1));
    add('director', director);
    add('season', season);
    add('episode', episode);
    for (final name in cast?.split(',') ?? const <String>[]) {
      if (name.trim().isNotEmpty) {
        out.write('  <actor><name>${_escape(name.trim())}</name></actor>\n');
      }
    }
    out.write('</$kind>\n');
    return '$out';
  }

  /// `null`, wenn der Text keine Beschreibung enthält.
  static Nfo? parse(String xml) {
    String? first(String tag) {
      final match = RegExp('<$tag>(.*?)</$tag>', dotAll: true).firstMatch(xml);
      final text = match == null ? null : _unescape(match[1]!).trim();
      return text == null || text.isEmpty ? null : text;
    }

    final names = [
      for (final m in RegExp(
        r'<actor>.*?<name>(.*?)</name>',
        dotAll: true,
      ).allMatches(xml))
        _unescape(m[1]!).trim(),
    ];
    final nfo = Nfo(
      title: first('title') ?? '',
      plot: first('plot'),
      genre: first('genre'),
      released: first('premiered') ?? first('year'),
      rating: double.tryParse(first('rating') ?? ''),
      director: first('director'),
      cast: names.isEmpty ? null : names.join(', '),
    );
    return nfo.isEmpty ? null : nfo;
  }

  static String _escape(String text) => text
      // Steuerzeichen sind in XML nicht erlaubt.
      .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  static String _unescape(String text) => text
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

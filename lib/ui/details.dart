import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../download/download_item.dart';
import '../download/file_names.dart';
import '../download/size_lookup.dart';
import '../xtream/xtream_models.dart';
import 'downloads_page.dart' show formatBytes;
import 'file_size.dart';
import '../tv/tv.dart';
import 'theme.dart';

class Poster extends StatelessWidget {
  const Poster({required this.url, super.key});

  final String? url;

  @override
  Widget build(BuildContext context) {
    const empty = ColoredBox(
      color: AppColors.surfaceHigh,
      child: Center(child: Icon(Icons.movie, color: AppColors.textMuted)),
    );
    final url = this.url;
    if (url == null || !url.startsWith('http')) return empty;
    return Image.network(
      url,
      fit: BoxFit.cover,
      cacheWidth: 340,
      errorBuilder: (_, _, _) => empty,
    );
  }
}

/// Laden-Knopf, der zugleich den Stand zeigt.
class DownloadButton extends StatelessWidget {
  const DownloadButton({
    required this.item,
    required this.onDownload,
    super.key,
  });

  final DownloadItem? item;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final (icon, tooltip, color) = switch (item?.state) {
      null => (Icons.download, 'Herunterladen', AppColors.text),
      DownloadState.done => (Icons.check_circle, 'Geladen', AppColors.success),
      DownloadState.running => (Icons.downloading, 'Lädt', AppColors.cyan),
      DownloadState.waiting => (Icons.schedule, 'Wartet', AppColors.cyan),
      DownloadState.paused => (
        Icons.play_circle,
        'Fortsetzen',
        AppColors.textMuted,
      ),
      DownloadState.failed => (
        Icons.error,
        'Erneut versuchen',
        AppColors.error,
      ),
    };
    return IconButton.filledTonal(
      tooltip: tooltip,
      icon: Icon(icon, color: color),
      // Auch bei "Geladen": Fehlt die Datei inzwischen, wird neu geladen.
      onPressed: onDownload,
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts(this.info);

  final XtreamInfo info;

  @override
  Widget build(BuildContext context) {
    final rating = info.rating;
    final facts = [
      ?info.releaseDate,
      ?info.genre,
      if (rating != null) '★ ${rating.toStringAsFixed(1)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (facts.isNotEmpty)
          Text(
            facts.join(' · '),
            style: const TextStyle(color: AppColors.textMuted),
          ),
        if (info.plot case final plot?) Text(plot),
        if (info.cast case final cast?)
          Text(
            'Mit: $cast',
            style: const TextStyle(color: AppColors.textMuted),
          ),
      ],
    );
  }
}

class MovieDialog extends StatefulWidget {
  const MovieDialog({required this.model, required this.movie, super.key});

  final AppModel model;
  final XtreamMovie movie;

  @override
  State<MovieDialog> createState() => _MovieDialogState();
}

class _MovieDialogState extends State<MovieDialog> {
  late final Future<XtreamMovieDetails> _details = widget.model.client!
      .movieInfo(widget.movie.id)
      .then(XtreamMovieDetails.fromJson);

  @override
  Widget build(BuildContext context) {
    final movie = widget.movie;
    final model = widget.model;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final poster = SizedBox(
      width: narrow ? 140 : 180,
      height: narrow ? 210 : 270,
      child: Poster(url: movie.poster),
    );
    final facts = FutureBuilder(
      future: _details,
      builder: (context, snapshot) {
        // Ohne Beschreibung lässt sich trotzdem laden.
        if (snapshot.data case final details?) return _Facts(details.info);
        return snapshot.hasError
            ? const Text('Keine Beschreibung verfügbar.')
            : const Center(child: CircularProgressIndicator());
      },
    );
    return AlertDialog(
      insetPadding: EdgeInsets.all(narrow ? 12 : 40),
      title: Text(movie.name),
      content: SizedBox(
        width: 640,
        child: narrow
            ? SingleChildScrollView(
                child: Column(spacing: 12, children: [poster, facts]),
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  poster,
                  Expanded(
                    child: SizedBox(
                      height: 270,
                      child: SingleChildScrollView(child: facts),
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Schließen'),
        ),
        FileSize(
          model: model,
          episode: false,
          id: movie.id,
          extension: movie.extension,
          builder: (bytes) => ListenableBuilder(
            listenable: model.downloads,
            builder: (context, _) {
              final item = model.downloads.find(
                DownloadItem.movieKey(model.active!.id, movie.id),
              );
              final state = item?.state;
              // Beim Laden kennt die Liste die Größe selbst.
              final total = (item?.total ?? 0) > 0 ? item!.total : bytes;
              final label = switch (state) {
                DownloadState.done => 'Geladen',
                DownloadState.waiting ||
                DownloadState.running => 'In der Liste',
                _ => 'Herunterladen',
              };
              return FilledButton.icon(
                // OK auf der Fernbedienung lädt gleich.
                autofocus: isTv,
                icon: const Icon(Icons.download),
                label: Text(
                  total == null ? label : '$label · ${formatBytes(total)}',
                ),
                onPressed:
                    state == DownloadState.waiting ||
                        state == DownloadState.running
                    ? null
                    : () => model.download(movie),
              );
            },
          ),
        ),
      ],
    );
  }
}

class SeriesDialog extends StatefulWidget {
  const SeriesDialog({required this.model, required this.series, super.key});

  final AppModel model;
  final XtreamSeries series;

  @override
  State<SeriesDialog> createState() => _SeriesDialogState();
}

class _SeriesDialogState extends State<SeriesDialog> {
  late Future<XtreamSeriesDetails> _details = _load();

  Future<XtreamSeriesDetails> _load() => widget.model.client!
      .seriesInfo(widget.series.id)
      .then(XtreamSeriesDetails.fromJson);

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: EdgeInsets.all(
      MediaQuery.sizeOf(context).width < 600 ? 8 : 40,
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 800),
      child: FutureBuilder(
        future: _details,
        builder: (context, snapshot) {
          final details = snapshot.data;
          return Column(
            children: [
              ListTile(
                title: Text(
                  widget.series.name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                trailing: IconButton(
                  tooltip: 'Schließen',
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              Expanded(
                child: snapshot.connectionState != ConnectionState.done
                    ? const Center(child: CircularProgressIndicator())
                    : details == null
                    ? Center(
                        child: FilledButton(
                          onPressed: () => setState(() {
                            _details = _load();
                          }),
                          child: const Text('Erneut versuchen'),
                        ),
                      )
                    : _episodes(details),
              ),
            ],
          );
        },
      ),
    ),
  );

  /// " · ca. 18 GB": Nur die erste Folge wird beim Anbieter erfragt, der Rest
  /// nach Laufzeit hochgerechnet, sonst nach Anzahl.
  Widget _estimate(
    List<XtreamEpisode> episodes,
    Widget Function(String size) builder,
  ) {
    if (episodes.isEmpty) return builder('');
    final first = episodes.first;
    return FileSize(
      // Jede Staffel fragt ihre eigene erste Folge.
      key: ValueKey('size:${first.id}:${episodes.length}'),
      model: widget.model,
      episode: true,
      id: first.id,
      extension: first.extension,
      builder: (bytes) => builder(
        bytes == null
            ? ''
            : ' · ca. ${formatBytes(estimateSeasonBytes(bytes, [for (final e in episodes) e.duration]))}',
      ),
    );
  }

  Widget _episodes(XtreamSeriesDetails details) {
    final model = widget.model;
    final series = widget.series;
    final all = details.seasons.expand((s) => s.episodes).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        _Facts(details.info),
        const SizedBox(height: 12),
        if (all.isEmpty)
          const Text('Der Anbieter nennt keine Folgen.')
        else
          Align(
            alignment: Alignment.centerLeft,
            child: _estimate(
              all,
              (size) => FilledButton.icon(
                autofocus: isTv,
                icon: const Icon(Icons.download),
                label: Text('Ganze Serie laden (${all.length} Folgen)$size'),
                onPressed: () => model.downloadEpisodes(series, all),
              ),
            ),
          ),
        for (final season in details.seasons)
          _season(season, open: details.seasons.length == 1),
      ],
    );
  }

  Widget _season(XtreamSeason season, {required bool open}) {
    final model = widget.model;
    final series = widget.series;
    // Schmal passt der Knopf nicht neben den Namen der Staffel.
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final staffel = _estimate(
      season.episodes,
      (size) => TextButton.icon(
        icon: const Icon(Icons.download),
        label: Text('Staffel laden$size'),
        onPressed: () => model.downloadEpisodes(series, season.episodes),
      ),
    );
    return ExpansionTile(
      initiallyExpanded: open,
      title: Text('${season.name} (${season.episodes.length})'),
      trailing: narrow ? null : staffel,
      controlAffinity: ListTileControlAffinity.leading,
      children: [
        if (narrow) Align(alignment: Alignment.centerRight, child: staffel),
        for (final episode in season.episodes)
          ListTile(
            dense: true,
            title: Text(
              '${episodeCode(episode.season, episode.number)} · '
              '${episodeTitle(episode.title, number: episode.number)}',
            ),
            trailing: FileSize(
              model: model,
              episode: true,
              id: episode.id,
              extension: episode.extension,
              builder: (bytes) => ListenableBuilder(
                listenable: model.downloads,
                builder: (context, _) {
                  final item = model.downloads.find(
                    DownloadItem.episodeKey(model.active!.id, episode.id),
                  );
                  final total = (item?.total ?? 0) > 0 ? item!.total : bytes;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 10,
                    children: [
                      if (total != null)
                        Text(
                          formatBytes(total),
                          style: const TextStyle(color: AppColors.textMuted),
                        ),
                      DownloadButton(
                        item: item,
                        onDownload: () =>
                            model.downloadEpisodes(series, [episode]),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

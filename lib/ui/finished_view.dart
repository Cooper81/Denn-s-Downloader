/// Fertige Downloads wie in Denn's IPTV: Filme als Cover, Serien als Ordner
/// mit Staffeln und Folgenbildern.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../download/download_item.dart';
import '../download/nfo.dart';
import '../storage/storage.dart';
import 'downloads_page.dart' show formatBytes, removeDownloads;
import '../tv/tv.dart';
import 'progress_mark.dart';
import 'selection_bar.dart';
import 'theme.dart';

/// Ordner der Serie, unter ihm liegen die Staffeln.
String _showOf(DownloadItem item) {
  final path = contextOf(item.path);
  return path.dirname(path.dirname(item.path));
}

String _showName(DownloadItem item) => item.label.split(' · ').first;

/// Schlüssel des Titels im Verlauf: m für Filme, e für Folgen.
String _watchKey(DownloadItem item) =>
    '${item.isEpisode ? 'e' : 'm'}${item.id}';

/// "S01E02 · Flut" ohne den Namen der Serie.
String _episodeName(DownloadItem item) {
  final parts = item.label.split(' · ');
  return parts.length > 1 ? parts.skip(1).join(' · ') : item.label;
}

/// Aus dem Ordnernamen "Staffel 2", 0 für Specials.
int _seasonOf(DownloadItem item) {
  final path = contextOf(item.path);
  final folder = path.basename(path.dirname(item.path));
  return int.tryParse(folder.replaceFirst('Staffel ', '')) ?? 0;
}

/// Liest die mitgeladene Beschreibung, `null`, wenn es keine gibt.
Future<Nfo?> _nfo(AppModel model, String path) async {
  try {
    final bytes = await model.storage.read(path);
    return bytes == null
        ? null
        : Nfo.parse(utf8.decode(bytes, allowMalformed: true));
  } on FileSystemException {
    return null;
  }
}

/// Titel und Beschreibung, unter Windows mit dem Weg zur Datei.
Future<void> _describe(
  BuildContext context,
  AppModel model,
  DownloadItem item,
) {
  final path = contextOf(item.path);
  final text = _nfo(model, '${path.withoutExtension(item.path)}.nfo');
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(item.label),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: FutureBuilder<Nfo?>(
            future: text,
            builder: (context, snapshot) =>
                snapshot.connectionState != ConnectionState.done
                ? const Center(child: CircularProgressIndicator())
                : _NfoText(snapshot.data),
          ),
        ),
      ),
      actions: [
        if (Platform.isWindows)
          TextButton(
            onPressed: () => _reveal(item),
            child: const Text('Im Explorer zeigen'),
          ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('Schließen'),
        ),
      ],
    ),
  );
}

class _NfoText extends StatelessWidget {
  const _NfoText(this.nfo);

  final Nfo? nfo;

  @override
  Widget build(BuildContext context) {
    final nfo = this.nfo;
    if (nfo == null) return const Text('Keine Beschreibung.');
    const muted = TextStyle(color: AppColors.textMuted);
    final facts = [
      ?nfo.released,
      ?nfo.genre,
      if (nfo.rating case final rating?) '★ ${rating.toStringAsFixed(1)}',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        if (facts.isNotEmpty) Text(facts.join(' · '), style: muted),
        if (nfo.plot case final plot?) Text(plot),
        if (nfo.cast case final cast?) Text('Mit: $cast', style: muted),
      ],
    );
  }
}

/// Im Explorer zeigen. Unter Android gibt es das nicht.
void _reveal(DownloadItem item) {
  if (Platform.isWindows) {
    unawaited(Process.run('explorer.exe', ['/select,', item.path]));
  }
}

class FinishedView extends StatelessWidget {
  const FinishedView({
    required this.model,
    required this.items,
    required this.series,
    required this.selected,
    required this.onToggle,
    super.key,
  });

  final AppModel model;

  /// Nur fertige, schon nach Lokal/NAS und Filme/Serien gefiltert.
  final List<DownloadItem> items;
  final bool series;

  /// Schlüssel der Ausgewählten, `null`, solange nicht ausgewählt wird.
  final Set<String>? selected;

  /// Wählt alle davon an oder ab und beginnt notfalls die Auswahl.
  final void Function(List<DownloadItem>) onToggle;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    if (!series) {
      return _Grid(
        children: [
          for (final item in items)
            _Tile(
              key: ValueKey(item.key),
              title: item.label,
              badge: formatBytes(item.total),
              mark: ProgressMark.of(model.watched[_watchKey(item)]),
              cover: _Cover(
                model: model,
                stem: item.posterPath,
                url: item.poster,
              ),
              selected: selected?.contains(item.key),
              onTap: () => selected == null
                  ? _describe(context, model, item)
                  : onToggle([item]),
              onLongPress: () => onToggle([item]),
              onDelete: () => removeDownloads(context, model, [item]),
            ),
        ],
      );
    }
    final shows = <String, List<DownloadItem>>{};
    for (final item in items) {
      (shows[_showOf(item)] ??= []).add(item);
    }
    return _Grid(
      children: [
        for (final MapEntry(:key, value: episodes) in shows.entries)
          _Tile(
            key: ValueKey(key),
            title: _showName(episodes.first),
            badge: episodes.length == 1
                ? '1 Folge'
                : '${episodes.length} Folgen',
            mark: ProgressMark.ofSeries(
              episodes
                  .where((e) => model.watched[_watchKey(e)]?.completed ?? false)
                  .length,
              episodes.length,
            ),
            folder: true,
            cover: _Cover(
              model: model,
              stem: episodes.first.posterPath,
              url: episodes.first.poster,
            ),
            selected: selected == null
                ? null
                : episodes.every((e) => selected!.contains(e.key)),
            onTap: () => selected == null
                ? Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => _ShowPage(
                        model: model,
                        show: key,
                        onNas: isNetworkPath(episodes.first.path),
                        name: _showName(episodes.first),
                      ),
                    ),
                  )
                : onToggle(episodes),
            onLongPress: () => onToggle(episodes),
            onDelete: () => removeDownloads(context, model, episodes),
          ),
      ],
    );
  }
}

/// Die Folgen einer Serie, nach Staffeln getrennt.
class _ShowPage extends StatefulWidget {
  const _ShowPage({
    required this.model,
    required this.show,
    required this.onNas,
    required this.name,
  });

  final AppModel model;
  final String show;
  final bool onNas;
  final String name;

  @override
  State<_ShowPage> createState() => _ShowPageState();
}

class _ShowPageState extends State<_ShowPage> {
  int? _season;
  Future<Nfo?>? _about;
  Set<String>? _selected;

  void _toggle(DownloadItem item) => setState(() {
    final selected = _selected ??= {};
    if (!selected.remove(item.key)) selected.add(item.key);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.name)),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: Listenable.merge([widget.model.downloads, widget.model]),
        builder: (context, _) {
          final episodes = [
            for (final i in widget.model.downloads.items)
              if (i.state == DownloadState.done &&
                  i.isEpisode &&
                  isNetworkPath(i.path) == widget.onNas &&
                  _showOf(i) == widget.show)
                i,
          ]..sort((a, b) => a.label.compareTo(b.label));
          if (episodes.isEmpty) {
            // Die letzte Folge wurde entfernt.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted &&
                  (ModalRoute.isCurrentOf(context) ?? false)) {
                Navigator.pop(context);
              }
            });
            return const SizedBox();
          }
          final seasons = {for (final e in episodes) _seasonOf(e)}.toList()
            ..sort();
          final season = seasons.contains(_season) ? _season! : seasons.first;
          final first = episodes.first;
          final path = contextOf(first.path);
          final showFile = path.join(
            path.dirname(path.dirname(first.path)),
            'tvshow.nfo',
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: FutureBuilder<Nfo?>(
                  future: _about ??= _nfo(widget.model, showFile),
                  builder: (context, snapshot) {
                    final about = snapshot.data?.plot;
                    return about == null
                        ? const SizedBox.shrink()
                        : Text(
                            about,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final number in seasons)
                      ChoiceChip(
                        avatar: const Icon(Icons.folder, size: 18),
                        showCheckmark: false,
                        label: Text(
                          number == 0 ? 'Specials' : 'Staffel $number',
                        ),
                        selected: number == season,
                        onSelected: (_) => setState(() => _season = number),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: SelectionBar(
                  selected: _selected?.length,
                  onStart: () => setState(() => _selected = {}),
                  // "Alle" meint die gezeigte Staffel.
                  onAll: () => setState(
                    () => (_selected ??= {}).addAll([
                      for (final e in episodes)
                        if (_seasonOf(e) == season) e.key,
                    ]),
                  ),
                  onCancel: () => setState(() => _selected = null),
                  onRemove: () async {
                    final removed = await removeDownloads(
                      context,
                      widget.model,
                      [
                        for (final e in episodes)
                          if (_selected?.contains(e.key) ?? false) e,
                      ],
                    );
                    if (removed && mounted) setState(() => _selected = null);
                  },
                ),
              ),
              Expanded(
                child: _Grid(
                  wide: true,
                  children: [
                    for (final item in episodes)
                      if (_seasonOf(item) == season)
                        _Tile(
                          key: ValueKey(item.key),
                          title: _episodeName(item),
                          badge: formatBytes(item.total),
                          mark: ProgressMark.of(
                            widget.model.watched[_watchKey(item)],
                          ),
                          cover: _Cover(
                            model: widget.model,
                            stem: item.thumbPath,
                            url: item.thumb ?? item.poster,
                          ),
                          selected: _selected?.contains(item.key),
                          onTap: () => _selected == null
                              ? _describe(context, widget.model, item)
                              : _toggle(item),
                          onLongPress: () => _toggle(item),
                          onDelete: () =>
                              removeDownloads(context, widget.model, [item]),
                        ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

const _titleHeight = 48.0;

class _Grid extends StatelessWidget {
  const _Grid({required this.children, this.wide = false});

  /// Querformat für die Bilder der Folgen statt Hochformat für Cover.
  final bool wide;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 12.0;
      final width = constraints.maxWidth - 2 * gap;
      final columns = (width / (wide ? 250 : 160)).ceil().clamp(2, 12);
      final itemWidth = (width - (columns - 1) * gap) / columns;
      return GridView.count(
        padding: const EdgeInsets.all(gap),
        crossAxisCount: columns,
        mainAxisSpacing: gap,
        crossAxisSpacing: gap,
        childAspectRatio:
            itemWidth / (itemWidth * (wide ? 9 / 16 : 1.5) + _titleHeight),
        children: children,
      );
    },
  );
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.title,
    required this.badge,
    required this.cover,
    required this.onTap,
    required this.onDelete,
    required this.onLongPress,
    this.selected,
    this.folder = false,
    this.mark,
    super.key,
  });

  /// Gesehen oder Prozent, `null`, wenn noch nichts gesehen ist.
  final Widget? mark;

  final String title;
  final String badge;
  final Widget cover;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final VoidCallback onLongPress;

  /// `null`, solange nicht ausgewählt wird.
  final bool? selected;
  final bool folder;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: TvFrame(
          radius: 10,
          child: ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                cover,
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(onTap: onTap, onLongPress: onLongPress),
                ),
                if (selected == null && mark != null)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: IgnorePointer(child: mark),
                  ),
                if (selected case final chosen?)
                  Positioned(
                    top: 6,
                    left: 6,
                    // Antippen geht durch auf die Kachel.
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          color: Color(0xCC000000),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          chosen
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          color: chosen ? AppColors.cyan : Colors.white,
                          size: 26,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Color(0xB3000000),
                      borderRadius: BorderRadius.all(Radius.circular(6)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          Icon(
                            folder ? Icons.folder : Icons.download_done,
                            size: 13,
                            color: folder ? AppColors.cyan : AppColors.success,
                          ),
                          Text(
                            badge,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      SizedBox(
        height: _titleHeight,
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Tooltip(
                  message: title,
                  waitDuration: const Duration(milliseconds: 600),
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, height: 1.2),
                  ),
                ),
              ),
            ),
            if (selected == null)
              IconButton(
                tooltip: 'Entfernen',
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: onDelete,
              ),
          ],
        ),
      ),
    ],
  );
}

/// Das mitgeladene Bild, das geht auch ohne Internet, sonst das des Anbieters.
class _Cover extends StatefulWidget {
  const _Cover({required this.model, required this.stem, required this.url});

  final AppModel model;
  final String? stem;
  final String? url;

  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  late final Future<Uint8List?> _bytes = _read();

  Future<Uint8List?> _read() async {
    final stem = widget.stem;
    if (stem == null) return null;
    try {
      for (final type in ['jpg', 'jpeg', 'png', 'webp']) {
        // Über den Speicher der App: auch unter Android vom NAS.
        final bytes = await widget.model.storage.read('$stem.$type');
        if (bytes != null) return bytes;
      }
    } on FileSystemException {
      // NAS nicht erreichbar.
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    const empty = ColoredBox(
      color: AppColors.surfaceHigh,
      child: Center(child: Icon(Icons.movie, color: AppColors.textMuted)),
    );
    final url = widget.url;
    final online = url == null || !url.startsWith('http')
        ? empty
        : Image.network(
            url,
            fit: BoxFit.cover,
            cacheWidth: 500,
            errorBuilder: (_, _, _) => empty,
          );
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes == null) {
          return snapshot.connectionState == ConnectionState.done
              ? online
              : empty;
        }
        return Image.memory(
          bytes,
          fit: BoxFit.cover,
          cacheWidth: 500,
          errorBuilder: (_, _, _) => online,
        );
      },
    );
  }
}

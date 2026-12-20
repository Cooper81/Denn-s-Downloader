import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../download/download_item.dart';
import '../download/download_manager.dart';
import '../tv/tv.dart';
import 'finished_view.dart';
import 'selection_bar.dart';
import 'theme.dart';

String formatBytes(num bytes) {
  if (bytes >= 1 << 30) {
    return '${(bytes / (1 << 30)).toStringAsFixed(2).replaceAll('.', ',')} GB';
  }
  return '${(bytes / (1 << 20)).toStringAsFixed(1).replaceAll('.', ',')} MB';
}

String _remaining(double seconds) {
  final time = Duration(seconds: seconds.round());
  if (time.inHours > 0) {
    return 'noch ${time.inHours} h ${time.inMinutes % 60} min';
  }
  return time.inMinutes > 0
      ? 'noch ${time.inMinutes} min'
      : 'noch ${time.inSeconds} s';
}

/// NAS heißt: Das Ziel ist ein Netzwerkpfad.
bool _onNas(DownloadItem item) => item.path.startsWith(r'\\');

/// Fragt einmal für alle und entfernt. `false` bei Abbruch.
Future<bool> removeDownloads(
  BuildContext context,
  AppModel model,
  List<DownloadItem> items,
) async {
  final done = items.every((i) => i.state == DownloadState.done);
  // Vom NAS zeigt die Liste, was dort liegt: Nur ausblenden ginge nicht.
  final onNas = done && items.every(_onNas);
  final one = items.length == 1;
  final shows = {for (final i in items) i.label.split(' · ').first};
  final what = one
      ? items.single.label
      : shows.length == 1 && items.every((i) => i.isEpisode)
      ? '${shows.first}: ${items.length} Folgen'
      : '${items.length} Downloads';
  final deleteFile = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(one ? 'Download entfernen?' : 'Downloads entfernen?'),
      content: Text(
        !done
            ? one
                  ? '$what\n\nDie angefangene Datei wird gelöscht.'
                  : '$what\n\nAngefangene Dateien werden gelöscht.'
            : onNas
            ? one
                  ? '$what\n\nDie Datei wird vom NAS gelöscht.'
                  : '$what\n\nDie Dateien werden vom NAS gelöscht.'
            : one
            ? '$what\n\nSoll auch die Datei gelöscht werden?'
            : '$what\n\nSollen auch die Dateien gelöscht werden?',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        if (done)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(one ? 'Datei löschen' : 'Dateien löschen'),
          ),
        if (!onNas)
          FilledButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(done ? 'Nur aus der Liste' : 'Entfernen'),
          ),
      ],
    ),
  );
  if (deleteFile == null) return false;
  await model.downloads.removeAll([
    for (final i in items) i.key,
  ], deleteFile: deleteFile);
  return true;
}

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({required this.model, super.key});

  final AppModel model;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  late bool _nas;
  late bool _series;

  AppModel get model => widget.model;

  bool _reading = false;
  String? _nasError;

  Future<void> _readNas() async {
    if (_reading || model.nasFolders.isEmpty) return;
    setState(() => _reading = true);
    final error = await model.refreshNas();
    if (mounted) {
      setState(() {
        _reading = false;
        _nasError = error;
      });
    }
  }

  /// Fertige wandern von selbst unter "Fertig".
  bool _done = false;

  /// Schlüssel der Ausgewählten, `null`, solange nicht ausgewählt wird.
  Set<String>? _selected;

  /// Eine andere Ansicht beginnt ohne Auswahl.
  void _show(VoidCallback change) => setState(() {
    change();
    _selected = null;
  });

  void _toggle(List<DownloadItem> items) => setState(() {
    final selected = _selected ??= {};
    final keys = [for (final i in items) i.key];
    keys.every(selected.contains)
        ? selected.removeAll(keys)
        : selected.addAll(keys);
  });

  Widget _selectionBar(List<DownloadItem> items) {
    final manager = model.downloads;
    final selected = _selected;
    // Inzwischen Fertiggewordene zählen nicht mehr mit.
    final chosen = [
      for (final i in items)
        if (selected?.contains(i.key) ?? false) i,
    ];
    return SelectionBar(
      selected: selected == null ? null : chosen.length,
      onStart: () => setState(() => _selected = {}),
      onAll: () => setState(() => _selected = {for (final i in items) i.key}),
      onCancel: () => setState(() => _selected = null),
      removeLabel: _done ? 'Löschen' : 'Entfernen',
      onPause: _done
          ? null
          : () async {
              for (final item in chosen) {
                await manager.pause(item.key);
              }
              if (mounted) setState(() => _selected = null);
            },
      onResume: _done
          ? null
          : () async {
              for (final item in chosen) {
                await manager.resume(item.key);
              }
              if (mounted) setState(() => _selected = null);
            },
      onRemove: () async {
        if (await removeDownloads(context, model, chosen) && mounted) {
          setState(() => _selected = null);
        }
      },
    );
  }

  List<DownloadItem> get _shown => [
    for (final i in model.downloads.items)
      if ((i.state == DownloadState.done) == _done) i,
  ];

  @override
  void initState() {
    super.initState();
    // Beim ersten Öffnen dorthin, wo gerade etwas passiert.
    final first = _shown.firstOrNull;
    _nas = first != null && _onNas(first);
    _series = first?.isEpisode ?? false;
    // Nach dem ersten Bild, vorher darf die Seite sich nicht neu bauen.
    WidgetsBinding.instance.addPostFrameCallback((_) => _readNas());
  }

  @override
  Widget build(BuildContext context) {
    final manager = model.downloads;
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final shown = _shown;
        final here = [
          for (final i in shown)
            if (_onNas(i) == _nas) i,
        ];
        final items = [
          for (final i in here)
            if (i.isEpisode == _series) i,
        ];
        final onNas = shown.where(_onNas).length;
        final episodes = here.where((i) => i.isEpisode).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 10,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      _Pill(
                        icon: Platform.isAndroid
                            ? Icons.smartphone
                            : Icons.computer,
                        label: 'Lokal',
                        count: shown.length - onNas,
                        selected: !_nas,
                        big: true,
                        onTap: () => _show(() => _nas = false),
                      ),
                      _Pill(
                        icon: Icons.dns,
                        label: 'NAS',
                        count: onNas,
                        selected: _nas,
                        big: true,
                        onTap: () {
                          _show(() => _nas = true);
                          _readNas();
                        },
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      _Pill(
                        icon: Icons.movie,
                        label: 'Filme',
                        count: here.length - episodes,
                        selected: !_series,
                        onTap: () => _show(() => _series = false),
                      ),
                      _Pill(
                        icon: Icons.tv,
                        label: 'Serien',
                        count: episodes,
                        selected: _series,
                        onTap: () => _show(() => _series = true),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      _Pill(
                        icon: Icons.downloading,
                        label: 'Laufend',
                        count: manager.items
                            .where((i) => i.state != DownloadState.done)
                            .length,
                        selected: !_done,
                        onTap: () => _show(() => _done = false),
                      ),
                      _Pill(
                        icon: Icons.check_circle_outline,
                        label: 'Fertig',
                        count: manager.items
                            .where((i) => i.state == DownloadState.done)
                            .length,
                        selected: _done,
                        onTap: () {
                          _show(() => _done = true);
                          _readNas();
                        },
                      ),
                    ],
                  ),
                  if (_done && _nas) ...[
                    if (model.nasFolders.isEmpty)
                      const Text(
                        'Wähle unter Einstellungen → Speicherorte Ordner auf '
                        'dem NAS, dann erscheint hier, was dort liegt.',
                      )
                    else
                      OutlinedButton.icon(
                        icon: _reading
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh),
                        label: Text(
                          _reading ? 'NAS wird gelesen …' : 'NAS neu einlesen',
                        ),
                        onPressed: _reading ? null : _readNas,
                      ),
                    if (_nasError != null)
                      Text(
                        _nasError!,
                        style: const TextStyle(color: AppColors.error),
                      ),
                  ],
                  // Beim Auswählen ersetzt die Auswahlleiste die übrigen Knöpfe.
                  if (_selected != null)
                    if (items.isNotEmpty)
                      _selectionBar(items)
                    else
                      const SizedBox()
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (items.isNotEmpty) _selectionBar(items),
                        if (_done && !_nas && shown.isNotEmpty)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.clear_all),
                            label: const Text('Fertige aus der Liste nehmen'),
                            onPressed: manager.clearDone,
                          ),
                        if (!_done && shown.isNotEmpty) ...[
                          OutlinedButton.icon(
                            icon: const Icon(Icons.pause),
                            label: const Text('Alle anhalten'),
                            onPressed: manager.pauseAll,
                          ),
                          OutlinedButton.icon(
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Alle fortsetzen'),
                            onPressed: manager.resumeAll,
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text(
                        _done
                            ? 'Hier ist noch nichts fertig.'
                            : 'Hier läuft gerade nichts.',
                      ),
                    )
                  : _done
                  ? FinishedView(
                      model: model,
                      items: items,
                      series: _series,
                      selected: _selected,
                      onToggle: _toggle,
                    )
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) =>
                          _row(context, manager, items[index]),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _row(
    BuildContext context,
    DownloadManager manager,
    DownloadItem item,
  ) {
    final speed = manager.speedOf(item.key);
    final size = item.total > 0
        ? '${formatBytes(item.received)} von ${formatBytes(item.total)}'
        : item.received > 0
        ? formatBytes(item.received)
        : null;
    final status = switch (item.state) {
      DownloadState.waiting => ['Wartet', ?size],
      DownloadState.running => [
        ?size,
        if (speed != null) '${formatBytes(speed)}/s',
        if (speed != null && item.total > 0)
          _remaining((item.total - item.received) / speed),
      ],
      DownloadState.paused => ['Angehalten', ?size],
      // Fertige zeigt die Ansicht mit den Covern.
      DownloadState.done => <String>[],
      DownloadState.failed => [
        ?item.error,
        if (manager.willRetry(item.key)) 'Neuer Versuch folgt von selbst.',
      ],
    };
    final active =
        item.state == DownloadState.running ||
        item.state == DownloadState.waiting;
    final selected = _selected;
    return ListTile(
      leading: selected == null
          ? null
          : Checkbox(
              value: selected.contains(item.key),
              onChanged: (_) => _toggle([item]),
            ),
      onTap: selected == null ? null : () => _toggle([item]),
      onLongPress: () => _toggle([item]),
      title: Text(
        [
          item.label,
          // Erst bei mehreren Profilen ist die Herkunft wichtig.
          if (model.profiles.length > 1)
            ?model.profiles
                .where((p) => p.id == item.profile)
                .firstOrNull
                ?.name,
        ].join(' · '),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text(
            [
              ...status,
              if (item.fallback) 'NAS nicht erreichbar, auf dem Gerät',
            ].join(' · '),
            style: TextStyle(
              color: switch (item.state) {
                DownloadState.failed => AppColors.error,
                _ => AppColors.textMuted,
              },
            ),
          ),
          LinearProgressIndicator(
            value: item.state == DownloadState.running
                ? item.progress
                : item.progress ?? 0,
          ),
          Text(
            item.path,
            style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
        ],
      ),
      // Beim Auswählen gelten die Knöpfe oben.
      trailing: selected != null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: active ? 'Anhalten' : 'Fortsetzen',
                  icon: Icon(active ? Icons.pause : Icons.play_arrow),
                  onPressed: () => active
                      ? manager.pause(item.key)
                      : manager.resume(item.key),
                ),
                IconButton(
                  tooltip: 'Entfernen',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => removeDownloads(context, model, [item]),
                ),
              ],
            ),
    );
  }
}

/// Umschalter wie in Denn's IPTV.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    this.big = false,
  });

  final IconData icon;
  final String label;
  final int count;
  final bool selected;
  final bool big;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(40));
    return TvFrame(
      radius: 40,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          color: selected ? null : AppColors.surfaceHigh,
          gradient: selected
              ? const LinearGradient(
                  colors: [
                    Color(0xFF0E9DB5),
                    Color(0xFF7C4DEB),
                    Color(0xFFD6337F),
                  ],
                )
              : null,
          border: Border.all(
            width: 2,
            color: selected && big ? Colors.white : AppColors.outline,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: radius,
            onTap: onTap,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: big ? 24 : 16,
                vertical: big ? 12 : 8,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Icon(icon, size: big ? 22 : 18),
                  Text(
                    count > 0 ? '$label ($count)' : label,
                    style: TextStyle(
                      fontSize: big ? 16 : 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

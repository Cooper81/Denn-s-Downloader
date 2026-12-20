import 'package:material_ui/material_ui.dart';

import '../tv/tv.dart';

import '../app_model.dart';
import '../download/download_item.dart';
import '../xtream/search_text.dart';
import '../xtream/xtream_exception.dart';
import '../xtream/xtream_models.dart';
import 'details.dart';
import 'theme.dart';

class MoviesPage extends StatelessWidget {
  const MoviesPage({required this.model, super.key});

  final AppModel model;

  @override
  Widget build(BuildContext context) => CatalogPage<XtreamMovie>(
    load: model.movies,
    nameOf: (m) => m.name,
    categoryOf: (m) => m.categoryId,
    imageOf: (m) => m.poster,
    onOpen: (m) => showDialog<void>(
      context: context,
      builder: (_) => MovieDialog(model: model, movie: m),
    ),
    badge: (m) => ListenableBuilder(
      listenable: model.downloads,
      builder: (context, _) => DownloadButton(
        item: model.downloads.find(
          DownloadItem.movieKey(model.active!.id, m.id),
        ),
        onDownload: () => model.download(m),
      ),
    ),
  );
}

class SeriesPage extends StatelessWidget {
  const SeriesPage({required this.model, super.key});

  final AppModel model;

  @override
  Widget build(BuildContext context) => CatalogPage<XtreamSeries>(
    load: model.series,
    nameOf: (s) => s.name,
    categoryOf: (s) => s.categoryId,
    imageOf: (s) => s.cover,
    onOpen: (s) => showDialog<void>(
      context: context,
      builder: (_) => SeriesDialog(model: model, series: s),
    ),
  );
}

/// Links die Kategorien, rechts Suche und Cover.
class CatalogPage<T> extends StatefulWidget {
  const CatalogPage({
    required this.load,
    required this.nameOf,
    required this.categoryOf,
    required this.imageOf,
    required this.onOpen,
    this.badge,
    super.key,
  });

  final Future<Catalog<T>> Function({bool reload}) load;
  final String Function(T) nameOf;
  final String Function(T) categoryOf;
  final String? Function(T) imageOf;
  final void Function(T) onOpen;
  final Widget Function(T)? badge;

  @override
  State<CatalogPage<T>> createState() => _CatalogPageState<T>();
}

class _CatalogPageState<T> extends State<CatalogPage<T>> {
  late Future<Catalog<T>> _catalog = widget.load();
  final _search = TextEditingController();
  String? _category;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _catalog = widget.load(reload: true);
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Catalog<T>>(
    future: _catalog,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (snapshot.hasError) {
        final error = snapshot.error;
        final cause = error is ParallelWaitError
            ? (error.errors.$1 ?? error.errors.$2)?.error
            : error;
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(
                cause is XtreamException
                    ? cause.message
                    : 'Die Liste konnte nicht geladen werden.',
              ),
              FilledButton(
                onPressed: _reload,
                child: const Text('Erneut versuchen'),
              ),
            ],
          ),
        );
      }
      return _content(snapshot.requireData);
    },
  );

  Widget _content(Catalog<T> catalog) {
    final query = foldForSearch(_search.text.trim());
    // Die Suche gilt für alles, nicht nur für die gewählte Kategorie.
    final items = [
      for (final item in catalog.items)
        if (query.isNotEmpty
            ? foldForSearch(widget.nameOf(item)).contains(query)
            : _category == null || widget.categoryOf(item) == _category)
          item,
    ];
    final narrow = MediaQuery.sizeOf(context).width < 700;
    return Row(
      children: [
        if (!narrow) ...[
          SizedBox(
            width: 230,
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: catalog.categories.length + 1,
              itemBuilder: (context, index) {
                final category = index == 0
                    ? null
                    : catalog.categories[index - 1];
                return ListTile(
                  autofocus: isTv && index == 0,
                  dense: true,
                  selected: query.isEmpty && _category == category?.id,
                  selectedColor: AppColors.cyan,
                  selectedTileColor: AppColors.surfaceHigh,
                  title: Text(category?.name ?? 'Alle'),
                  onTap: () => setState(() {
                    _category = category?.id;
                    _search.clear();
                  }),
                );
              },
            ),
          ),
          const VerticalDivider(width: 1),
        ],
        Expanded(
          child: Column(
            children: [
              if (narrow)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  child: DropdownButton<String>(
                    isExpanded: true,
                    // Leer steht für "Alle".
                    value: catalog.categories.any((c) => c.id == _category)
                        ? _category
                        : '',
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Alle')),
                      for (final category in catalog.categories)
                        DropdownMenuItem(
                          value: category.id,
                          child: Text(
                            category.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) => setState(() {
                      _category = id == '' ? null : id;
                      _search.clear();
                    }),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: TvInput(
                        builder: (node, focus) => TextField(
                          focusNode: node,
                          autofocus: focus,
                          controller: _search,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Suchen',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Suche leeren',
                                    icon: const Icon(Icons.close),
                                    onPressed: () => setState(_search.clear),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Liste neu laden',
                      icon: const Icon(Icons.refresh),
                      onPressed: _reload,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? const Center(child: Text('Nichts gefunden.'))
                    : GridView.builder(
                        // Neue Auswahl beginnt wieder oben.
                        key: ValueKey('$_category|$query'),
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 170,
                              childAspectRatio: 0.56,
                              mainAxisSpacing: 12,
                              crossAxisSpacing: 12,
                            ),
                        itemCount: items.length,
                        itemBuilder: (context, index) => _card(items[index]),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _card(T item) => TvFrame(
    child: Card(
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      child: InkWell(
        focusColor: AppColors.accent.withValues(alpha: 0.35),
        onTap: () => widget.onOpen(item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Poster(url: widget.imageOf(item)),
                  if (widget.badge case final badge? when !isTv)
                    Positioned(right: 4, bottom: 4, child: badge(item)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(6),
              child: Tooltip(
                message: widget.nameOf(item),
                waitDuration: const Duration(milliseconds: 600),
                child: Text(
                  widget.nameOf(item),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

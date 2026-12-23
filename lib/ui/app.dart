import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import '../download/download_item.dart';
import '../update/update_dialog.dart';
import '../tv/tv.dart';
import '../update/update_service.dart';
import 'catalog_page.dart';
import 'downloads_page.dart';
import 'login_page.dart';
import 'profile_menu.dart';
import 'settings_page.dart';
import 'theme.dart';

class DownloaderApp extends StatelessWidget {
  const DownloaderApp({required this.model, this.updates, super.key});

  final AppModel model;

  /// Ohne wird nicht nach neuen Versionen gesucht, etwa in Tests.
  final UpdateService? updates;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: "Denn's Downloader",
    debugShowCheckedModeBanner: false,
    theme: appTheme,
    // Aus Sofa-Entfernung wirkt die Schrift größer als gedacht.
    builder: (context, child) => isTv
        ? MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(0.85)),
            child: child!,
          )
        : child!,
    home: ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final page = model.signedIn
            ? HomePage(model: model)
            : LoginPage(model: model);
        final updates = this.updates;
        return updates == null
            ? page
            : UpdateCheck(
                service: updates,
                skippedFile: File(
                  '${model.dataDirectory.path}/update_skipped.txt',
                ),
                child: page,
              );
      },
    ),
  );
}

class HomePage extends StatefulWidget {
  const HomePage({required this.model, super.key});

  final AppModel model;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _page = 0;

  /// Seiten entstehen erst beim ersten Öffnen und bleiben dann erhalten.
  final _opened = <int>{0};

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final pages = <Widget Function()>[
      // Ein anderes Profil bringt andere Listen.
      () => MoviesPage(key: ValueKey(model.active?.id), model: model),
      () => SeriesPage(key: ValueKey(model.active?.id), model: model),
      () => DownloadsPage(model: model),
      () => SettingsPage(model: model),
    ];
    final size = MediaQuery.sizeOf(context);
    final body = IndexedStack(
      index: _page,
      children: [
        for (var i = 0; i < pages.length; i++)
          _opened.contains(i) ? pages[i]() : const SizedBox(),
      ],
    );
    // Schmal wie ein Handy hochkant: Menü unten.
    if (size.width < 700) return _keepRunning(_narrow(body));
    return _keepRunning(
      Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              ListenableBuilder(
                listenable: model.downloads,
                builder: (context, _) {
                  final open = model.downloads.items
                      .where((i) => i.state != DownloadState.done)
                      .length;
                  return NavigationRail(
                    backgroundColor: AppColors.surface,
                    labelType: NavigationRailLabelType.all,
                    selectedIndex: _page,
                    onDestinationSelected: (page) => setState(() {
                      _page = page;
                      _opened.add(page);
                      // Unter Downloads steht, was anderswo gesehen wurde.
                      if (page == 2) unawaited(widget.model.refreshHistory());
                    }),
                    leading: size.height < 600
                        ? null
                        : Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Image.asset('assets/logo.png', width: 76),
                          ),
                    trailing: Padding(
                      padding: EdgeInsets.only(top: size.height < 600 ? 0 : 24),
                      child: ProfileMenu(model: model),
                    ),
                    destinations: [
                      const NavigationRailDestination(
                        icon: Icon(Icons.movie_outlined),
                        selectedIcon: Icon(Icons.movie),
                        label: Text('Filme'),
                      ),
                      const NavigationRailDestination(
                        icon: Icon(Icons.tv_outlined),
                        selectedIcon: Icon(Icons.tv),
                        label: Text('Serien'),
                      ),
                      NavigationRailDestination(
                        icon: Badge(
                          isLabelVisible: open > 0,
                          label: Text('$open'),
                          child: const Icon(Icons.download_outlined),
                        ),
                        selectedIcon: const Icon(Icons.download),
                        label: const Text('Downloads'),
                      ),
                      const NavigationRailDestination(
                        icon: Icon(Icons.settings_outlined),
                        selectedIcon: Icon(Icons.settings),
                        label: Text('Einstellungen'),
                      ),
                    ],
                  );
                },
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }

  /// Unter Android legt "Zurück" die App nur in den Hintergrund.
  Widget _keepRunning(Widget child) => !Platform.isAndroid
      ? child
      : PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              unawaited(
                const MethodChannel('denns/background').invokeMethod('toBack'),
              );
            }
          },
          child: child,
        );

  Widget _narrow(Widget body) => Scaffold(
    appBar: AppBar(
      backgroundColor: AppColors.surface,
      leading: Padding(
        padding: const EdgeInsets.all(8),
        child: Image.asset('assets/logo.png'),
      ),
      title: const Text("Denn's Downloader", style: TextStyle(fontSize: 18)),
      actions: [ProfileMenu(model: widget.model)],
    ),
    body: SafeArea(child: body),
    bottomNavigationBar: ListenableBuilder(
      listenable: widget.model.downloads,
      builder: (context, _) {
        final open = widget.model.downloads.items
            .where((i) => i.state != DownloadState.done)
            .length;
        return NavigationBar(
          backgroundColor: AppColors.surface,
          selectedIndex: _page,
          onDestinationSelected: (page) => setState(() {
            _page = page;
            _opened.add(page);
            // Unter Downloads steht, was anderswo gesehen wurde.
            if (page == 2) unawaited(widget.model.refreshHistory());
          }),
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.movie_outlined),
              label: 'Filme',
            ),
            const NavigationDestination(
              icon: Icon(Icons.tv_outlined),
              label: 'Serien',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: open > 0,
                label: Text('$open'),
                child: const Icon(Icons.download_outlined),
              ),
              label: 'Downloads',
            ),
            const NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              label: 'Einstellungen',
            ),
          ],
        );
      },
    ),
  );
}

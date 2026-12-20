import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../tv/tv.dart';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../app_model.dart';
import '../nas/nas.dart';
import '../storage/device_folder.dart';
import '../storage/storage.dart';
import '../update/update_dialog.dart';
import '../update/update_service.dart';
import 'nas_dialogs.dart';
import 'profile_menu.dart';
import 'theme.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({required this.model, super.key});

  final AppModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final account = model.account;
      final expires = account?.expiresAt?.toLocal();
      final titles = Theme.of(context).textTheme.titleMedium;
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('Speicherorte', style: titles),
          const SizedBox(height: 4),
          const Text(
            'Auf diesem Gerät oder auf einem verbundenen NAS, siehe unten.',
            style: TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: 16),
          _FolderField(
            key: ValueKey('movies:${model.movieFolder}'),
            model: model,
            series: false,
          ),
          const SizedBox(height: 12),
          _FolderField(
            key: ValueKey('series:${model.seriesFolder}'),
            model: model,
            series: true,
          ),
          const SizedBox(height: 32),
          Text('Verbindungen je Download', style: titles),
          const SizedBox(height: 4),
          Text(
            'Mehr Verbindungen laden schneller, wenn dein Anbieter jede einzeln '
            'drosselt. Sie zählen wie Geräte, die gleichzeitig schauen'
            '${account != null && account.maxConnections > 0 ? '. Dein Konto erlaubt ${account.maxConnections}.' : '.'}',
            style: const TextStyle(color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 1, label: Text('1')),
                ButtonSegment(value: 2, label: Text('2')),
                ButtonSegment(value: 3, label: Text('3')),
                ButtonSegment(value: 4, label: Text('4')),
              ],
              selected: {model.connections},
              showSelectedIcon: false,
              onSelectionChanged: (value) => model.setConnections(value.single),
            ),
          ),
          const SizedBox(height: 32),
          Text('NAS', style: titles),
          const SizedBox(height: 8),
          for (final server in model.servers) _server(context, server),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('NAS hinzufügen'),
              onPressed: () => editNas(context, model),
            ),
          ),
          const SizedBox(height: 32),
          Text('Profile', style: titles),
          const SizedBox(height: 8),
          for (final profile in model.profiles)
            _profile(context, profile, profile.id == model.active?.id),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.person_add_alt),
              label: const Text('Profil hinzufügen'),
              onPressed: () => openProfile(context, model),
            ),
          ),
          if (account != null) ...[
            const SizedBox(height: 16),
            Text(
              [
                'Status: ${account.status}',
                'Gültig bis: ${expires == null ? 'unbegrenzt' : '${expires.day}'
                          '.${expires.month}.${expires.year}'}',
                if (account.maxConnections > 0)
                  'Verbindungen: ${account.maxConnections}',
              ].join('\n'),
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ],
          const SizedBox(height: 32),
          Text('App', style: titles),
          const SizedBox(height: 8),
          const Align(alignment: Alignment.centerLeft, child: _UpdateButton()),
        ],
      );
    },
  );

  Widget _server(BuildContext context, NasServer server) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.dns_outlined),
    title: Text(server.name),
    subtitle: Text(
      server.share.isEmpty ? server.root : '${server.root}\\${server.share}',
    ),
    trailing: Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: 'Bearbeiten',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => editNas(context, model, server: server),
        ),
        IconButton(
          tooltip: 'Entfernen',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => _removeNas(context, server),
        ),
      ],
    ),
  );

  Future<void> _removeNas(BuildContext context, NasServer server) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('NAS entfernen?'),
        content: Text(
          '${server.name}\n\nDie gespeicherte Anmeldung wird gelöscht. Dateien '
          'auf dem NAS bleiben.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Entfernen'),
          ),
        ],
      ),
    );
    if (yes == true) await model.deleteNas(server);
  }

  Widget _profile(BuildContext context, Profile profile, bool active) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(
          active ? Icons.radio_button_checked : Icons.radio_button_off,
          color: active ? AppColors.cyan : AppColors.textMuted,
        ),
        title: Text(profile.name),
        subtitle: Text('${profile.username} · ${profile.server}'),
        onTap: () => model.switchTo(profile.id),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Bearbeiten',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => openProfile(context, model, profile: profile),
            ),
            IconButton(
              tooltip: 'Löschen',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _delete(context, profile),
            ),
          ],
        ),
      );

  Future<void> _delete(BuildContext context, Profile profile) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Profil löschen?'),
        content: Text(
          '${profile.name}\n\nAngefangene Downloads dieses Profils werden '
          'entfernt. Fertige Dateien bleiben.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (yes == true) await model.deleteProfile(profile.id);
  }
}

class _UpdateButton extends StatefulWidget {
  const _UpdateButton();

  @override
  State<_UpdateButton> createState() => _UpdateButtonState();
}

class _UpdateButtonState extends State<_UpdateButton> {
  bool _busy = false;
  final Future<PackageInfo> _info = PackageInfo.fromPlatform();

  Future<void> _check() async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final service = UpdateService();
    try {
      final update = await service.check();
      if (!mounted) return;
      if (update == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Du hast die neueste Version.')),
        );
      } else {
        await showUpdate(context, service, update);
      }
    } on UpdateException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 16,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      OutlinedButton.icon(
        icon: const Icon(Icons.system_update_alt),
        label: Text(_busy ? 'Suche …' : 'Nach Updates suchen'),
        onPressed: _busy ? null : _check,
      ),
      FutureBuilder<PackageInfo>(
        future: _info,
        builder: (context, snapshot) => switch (snapshot.data) {
          final info? => Text(
            'Installiert: Version ${info.version}',
            style: const TextStyle(color: AppColors.textMuted),
          ),
          null => const SizedBox.shrink(),
        },
      ),
    ],
  );
}

class _FolderField extends StatefulWidget {
  const _FolderField({required this.model, required this.series, super.key});

  final AppModel model;
  final bool series;

  @override
  State<_FolderField> createState() => _FolderFieldState();
}

class _FolderFieldState extends State<_FolderField> {
  late final _text = TextEditingController(text: _current);

  String get _current =>
      widget.series ? widget.model.seriesFolder : widget.model.movieFolder;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _apply(String path) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await widget.model.setFolder(path, series: widget.series);
    if (!mounted) return;
    if (ok) _text.text = _current;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Neue ${widget.series ? 'Serien' : 'Filme'} landen in $_current.'
              : 'In diesen Ordner kann nicht geschrieben werden.',
        ),
      ),
    );
  }

  /// Ohne NAS gleich der Ordnerdialog, sonst erst die Frage wohin.
  Future<void> _pick() async {
    final title = widget.series ? 'Ordner für Serien' : 'Ordner für Filme';
    final servers = widget.model.servers;
    NasServer? server;
    if (servers.isNotEmpty || Platform.isAndroid) {
      // -1 steht für dieses Gerät.
      final choice = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(title),
          children: [
            if (!isTv)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, -1),
                child: Text(
                  Platform.isAndroid ? 'Ordner auf dem Handy …' : 'Auf dem PC',
                ),
              ),
            if (Platform.isAndroid)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, -2),
                child: const Text('Standardordner'),
              ),
            for (final s in servers)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, s.id),
                child: Text('NAS: ${s.name}'),
              ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      if (choice == -2) {
        await _apply(
          p.join(widget.model.defaultRoot, widget.series ? 'Serien' : 'Filme'),
        );
        return;
      }
      server = servers.where((s) => s.id == choice).firstOrNull;
    }
    if (server != null) {
      final path = await pickNasFolder(
        context,
        widget.model,
        server,
        title: title,
      );
      if (path != null && mounted) await _apply(path);
      return;
    }
    // Android: Der Dialog des Geräts fragt, ob die App in den angetippten
    // Ordner schreiben darf.
    if (isTv) {
      // Ohne Dateidialog: der Standardordner, ein anderer lässt sich eintippen.
      await _apply(
        p.join(widget.model.defaultRoot, widget.series ? 'Serien' : 'Filme'),
      );
      return;
    }
    if (Platform.isAndroid) {
      final messenger = ScaffoldMessenger.of(context);
      final tree = await pickDeviceFolder();
      if (tree == null || !mounted) return;
      final path = folderFromPicker(Uri.parse(tree));
      if (path == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Dieser Ordner ist nicht nutzbar.')),
        );
        return;
      }
      await widget.model.addDeviceFolder(path, tree);
      if (mounted) await _apply(path);
      return;
    }
    final uri = await FilePicker.pickDirectory(dialogTitle: title);
    if (uri == null || !mounted) return;
    await _apply(
      uri.scheme == 'file' || uri.scheme.isEmpty
          ? uri.toFilePath(windows: true)
          : uri.toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final field = TvInput(
      builder: (node, focus) => TextField(
        focusNode: node,
        autofocus: focus,
        controller: _text,
        onSubmitted: _apply,
        decoration: InputDecoration(
          labelText: widget.series ? 'Ordner für Serien' : 'Ordner für Filme',
          helperText: isNetworkPath(_current)
              ? 'Ist das NAS nicht erreichbar: '
                    '${widget.model.localFolder(series: widget.series)}'
              : null,
          helperMaxLines: 2,
        ),
      ),
    );
    final buttons = [
      OutlinedButton(onPressed: _pick, child: const Text('Wählen …')),
      FilledButton(
        onPressed: () => _apply(_text.text),
        child: const Text('Übernehmen'),
      ),
    ];
    if (MediaQuery.sizeOf(context).width < 700) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 6,
        children: [
          field,
          Wrap(spacing: 8, children: buttons),
        ],
      );
    }
    return Row(
      spacing: 8,
      children: [
        Expanded(child: field),
        ...buttons,
      ],
    );
  }
}

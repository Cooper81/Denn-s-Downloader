import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../tv/tv.dart';

import 'package:path/path.dart' as p;

import '../app_model.dart';
import '../download/file_names.dart';
import '../nas/nas.dart';
import 'theme.dart';

/// Legt ein NAS an oder ändert [server]. Liefert den gespeicherten Server.
Future<NasServer?> editNas(
  BuildContext context,
  AppModel model, {
  NasServer? server,
}) => showDialog<NasServer>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _NasDialog(model: model, server: server),
);

class _NasDialog extends StatefulWidget {
  const _NasDialog({required this.model, this.server});

  final AppModel model;
  final NasServer? server;

  @override
  State<_NasDialog> createState() => _NasDialogState();
}

class _NasDialogState extends State<_NasDialog> {
  late final _name = TextEditingController(text: widget.server?.name);
  late final _host = TextEditingController(text: widget.server?.host);
  late final _share = TextEditingController(text: widget.server?.share);
  late final _user = TextEditingController(text: widget.server?.username);
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _host, _share, _user, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.model.saveNas(
        id: widget.server?.id,
        name: _name.text,
        address: _host.text,
        share: _share.text,
        username: _user.text,
        password: _password.text,
      );
      if (mounted) Navigator.pop(context, saved);
    } on NasException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object {
      if (mounted) setState(() => _error = 'Speichern nicht möglich.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String? hint, {
    bool secret = false,
    bool focus = false,
  }) => TvInput(
    autofocus: focus,
    builder: (node, focus) => TextField(
      focusNode: node,
      autofocus: focus,
      controller: controller,
      obscureText: secret,
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(labelText: label, hintText: hint),
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.server == null ? 'NAS hinzufügen' : 'NAS ändern'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(top: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 12,
          children: [
            _field(_name, 'Name', 'z. B. Heim-NAS'),
            _field(
              _host,
              'Adresse',
              '192.168.1.20 oder nas.local',
              focus: true,
            ),
            _field(_share, 'Freigabe (optional)', 'z. B. Filme'),
            _field(_user, 'Benutzername', 'leer für Gast'),
            _field(
              _password,
              'Passwort',
              widget.server == null ? null : 'Unverändert lassen',
              secret: true,
            ),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: AppColors.error)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Abbrechen'),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(_busy ? 'Verbinden …' : 'Speichern'),
      ),
    ],
  );
}

/// Ordner auf dem NAS durchklicken. Liefert den vollen Pfad.
Future<String?> pickNasFolder(
  BuildContext context,
  AppModel model,
  NasServer server, {
  required String title,
}) => showDialog<String>(
  context: context,
  builder: (_) => _FolderDialog(model: model, server: server, title: title),
);

class _FolderDialog extends StatefulWidget {
  const _FolderDialog({
    required this.model,
    required this.server,
    required this.title,
  });

  final AppModel model;
  final NasServer server;
  final String title;

  @override
  State<_FolderDialog> createState() => _FolderDialogState();
}

class _FolderDialogState extends State<_FolderDialog> {
  /// Ab dem Server, erst die Freigabe, dann die Ordner.
  late final _path = [
    ...widget.server.share.split('\\').where((s) => s.isNotEmpty),
  ];
  List<String>? _folders;
  String? _error;

  String get _current => [widget.server.root, ..._path].join('\\');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final asked = _current;
    setState(() {
      _folders = null;
      _error = null;
    });
    List<String> folders = const [];
    String? error;
    try {
      await widget.model.connectNas(widget.server);
      if (_path.isEmpty) {
        folders = await widget.model.nas.shares(widget.server);
      } else {
        // Über den Speicher der App: Android kennt keine Netzwerkpfade.
        final entries = await widget.model.storage.list(asked);
        if (entries == null) {
          throw FileSystemException('Diesen Ordner gibt es nicht.', asked);
        }
        folders = [
          for (final e in entries)
            if (e.isDirectory && !e.name.startsWith('.')) e.name,
        ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      }
    } on NasException catch (e) {
      error = e.message;
    } on FileSystemException catch (e) {
      error = 'Dieser Ordner lässt sich nicht öffnen. ${e.message}';
    }
    // Inzwischen woanders?
    if (!mounted || asked != _current) return;
    setState(() {
      _folders = folders;
      _error = error;
    });
  }

  void _go(void Function() change) {
    change();
    _load();
  }

  Future<void> _newFolder() async {
    final name = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Neuer Ordner'),
        content: TvInput(
          autofocus: true,
          builder: (node, focus) => TextField(
            focusNode: node,
            autofocus: focus,
            controller: name,
            onSubmitted: (text) => Navigator.pop(context, text),
            decoration: const InputDecoration(labelText: 'Name'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, name.text),
            child: const Text('Anlegen'),
          ),
        ],
      ),
    );
    if (entered == null || entered.trim().isEmpty || !mounted) return;
    final folder = safeName(entered);
    try {
      await widget.model.storage.createDirectory(
        p.windows.join(_current, folder),
      );
      _go(() => _path.add(folder));
    } on FileSystemException {
      if (mounted) setState(() => _error = 'Anlegen nicht möglich.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final folders = _folders;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 520,
        height: 380,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(_current, style: const TextStyle(color: AppColors.cyan)),
            if (_path.isNotEmpty)
              ListTile(
                dense: true,
                leading: const Icon(Icons.arrow_upward),
                title: const Text('Eine Ebene hoch'),
                onTap: () => _go(_path.removeLast),
              ),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: AppColors.error)),
            Expanded(
              child: folders == null
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: folders.length,
                      itemBuilder: (context, index) => ListTile(
                        dense: true,
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(folders[index]),
                        onTap: () => _go(() => _path.add(folders[index])),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        if (_path.isNotEmpty)
          TextButton(onPressed: _newFolder, child: const Text('Neuer Ordner')),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          // Ganz oben liegen nur Freigaben, dort lässt sich nichts speichern.
          onPressed: _path.isEmpty
              ? null
              : () => Navigator.pop(context, _current),
          child: const Text('Diesen Ordner wählen'),
        ),
      ],
    );
  }
}

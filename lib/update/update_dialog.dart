import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/downloads_page.dart' show formatBytes;
import '../ui/theme.dart';
import 'update_service.dart';

/// Sucht kurz nach dem Start einmal nach einer neuen Version. Fehler bleiben
/// still, denn ohne Internet soll niemand beim Start eine Meldung sehen.
class UpdateCheck extends StatefulWidget {
  const UpdateCheck({
    required this.service,
    required this.skippedFile,
    required this.child,
    super.key,
  });

  final UpdateService service;

  /// Merkt sich die Version, die übersprungen wurde.
  final File skippedFile;
  final Widget child;

  @override
  State<UpdateCheck> createState() => _UpdateCheckState();
}

class _UpdateCheckState extends State<UpdateCheck> {
  late final Timer _timer = Timer(const Duration(seconds: 3), _check);

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final update = await widget.service.check();
      if (update == null) return;
      final file = widget.skippedFile;
      if (await file.exists() &&
          await file.readAsString() == '${update.version}') {
        return;
      }
      if (!mounted) return;
      final skip = await showUpdate(
        context,
        widget.service,
        update,
        canSkip: true,
      );
      if (skip) await file.writeAsString('${update.version}');
    } on UpdateException {
      // Beim nächsten Start.
    } on FileSystemException {
      // Dann kommt der Hinweis noch einmal.
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Liefert `true`, wenn diese Version übersprungen werden soll.
Future<bool> showUpdate(
  BuildContext context,
  UpdateService service,
  AppUpdate update, {
  bool canSkip = false,
}) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UpdateDialog(service, update, canSkip),
    ) ??
    false;

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog(this.service, this.update, this.canSkip);

  final UpdateService service;
  final AppUpdate update;
  final bool canSkip;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  final _cancel = CancelToken();
  double? _progress;
  File? _file;
  String? _error;

  Future<void> _install() async {
    setState(() {
      _error = null;
      _progress = 0;
    });
    try {
      // Android fragt beim ersten Mal nach der Erlaubnis; die geladene Datei
      // bleibt für den zweiten Versuch.
      _file ??= await widget.service.download(
        widget.update,
        cancelToken: _cancel,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      if (await widget.service.install(_file!)) exit(0);
    } on UpdateException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final update = widget.update;
    final installable = widget.service.canInstall(update);
    final busy = _progress != null;
    return AlertDialog(
      title: Text('Version ${update.version} ist da'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            spacing: 12,
            children: [
              Text(
                [
                  if (update.installed != null)
                    'Installiert: ${update.installed}',
                  if (update.size > 0) formatBytes(update.size),
                ].join(' · '),
                style: const TextStyle(color: AppColors.textMuted),
              ),
              if (update.notes.isNotEmpty) Text(update.notes),
              if (!installable)
                const SelectableText(
                  'Lade die neue Version hier herunter:\n'
                  '${AppInfo.repositoryUrl}/releases/latest',
                ),
              if (busy) LinearProgressIndicator(value: _progress),
              if (_error != null)
                Text(_error!, style: const TextStyle(color: AppColors.error)),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.canSkip && !busy)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Diese Version überspringen'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(busy ? 'Abbrechen' : 'Später'),
        ),
        if (installable)
          FilledButton(
            onPressed: busy ? null : _install,
            child: const Text('Jetzt aktualisieren'),
          ),
      ],
    );
  }
}

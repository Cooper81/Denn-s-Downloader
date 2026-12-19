import 'package:material_ui/material_ui.dart';

import '../app_model.dart';

/// Erfragt die Größe einer Datei und baut sich damit neu. Kam wegen eines
/// laufenden Downloads nichts, wird danach noch einmal gefragt.
class FileSize extends StatefulWidget {
  const FileSize({
    required this.model,
    required this.episode,
    required this.id,
    required this.extension,
    required this.builder,
    super.key,
  });

  final AppModel model;
  final bool episode;
  final int id;
  final String extension;
  final Widget Function(int? bytes) builder;

  @override
  State<FileSize> createState() => _FileSizeState();
}

class _FileSizeState extends State<FileSize> {
  int? _bytes;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    widget.model.downloads.addListener(_ask);
    _ask();
  }

  @override
  void dispose() {
    widget.model.downloads.removeListener(_ask);
    super.dispose();
  }

  Future<void> _ask() async {
    if (widget.model.busy) _asked = false;
    if (_bytes != null || _asked) return;
    _asked = !widget.model.busy;
    final bytes = await widget.model.sizeOf(
      episode: widget.episode,
      id: widget.id,
      extension: widget.extension,
    );
    if (mounted && bytes != null) setState(() => _bytes = bytes);
  }

  @override
  Widget build(BuildContext context) => widget.builder(_bytes);
}

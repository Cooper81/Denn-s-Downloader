import 'package:material_ui/material_ui.dart';

/// Leiste für die Mehrfachauswahl. Ohne [selected] zeigt sie nur den Knopf,
/// mit dem die Auswahl beginnt.
class SelectionBar extends StatelessWidget {
  const SelectionBar({
    required this.selected,
    required this.onStart,
    required this.onAll,
    required this.onCancel,
    required this.onRemove,
    this.onPause,
    this.onResume,
    this.removeLabel = 'Löschen',
    super.key,
  });

  /// Anzahl der Ausgewählten, `null`, solange nicht ausgewählt wird.
  final int? selected;
  final VoidCallback onStart;
  final VoidCallback onAll;
  final VoidCallback onCancel;
  final VoidCallback onRemove;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final String removeLabel;

  @override
  Widget build(BuildContext context) {
    final count = selected;
    if (count == null) {
      return OutlinedButton.icon(
        icon: const Icon(Icons.checklist),
        label: const Text('Auswählen'),
        onPressed: onStart,
      );
    }
    final any = count > 0;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('$count ausgewählt'),
        OutlinedButton(onPressed: onAll, child: const Text('Alle')),
        if (onPause case final pause?)
          OutlinedButton.icon(
            icon: const Icon(Icons.pause),
            label: const Text('Anhalten'),
            onPressed: any ? pause : null,
          ),
        if (onResume case final resume?)
          OutlinedButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: const Text('Fortsetzen'),
            onPressed: any ? resume : null,
          ),
        FilledButton.icon(
          icon: const Icon(Icons.delete_outline),
          label: Text(removeLabel),
          onPressed: any ? onRemove : null,
        ),
        TextButton(onPressed: onCancel, child: const Text('Abbrechen')),
      ],
    );
  }
}

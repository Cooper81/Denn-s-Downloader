import 'package:material_ui/material_ui.dart';

import '../history/watch_history.dart';
import 'theme.dart';

/// Häkchen für Gesehenes, sonst der Fortschritt in Prozent. Sitzt in der Ecke
/// eines Covers.
class ProgressMark extends StatelessWidget {
  const ProgressMark({super.key, this.percent});

  /// 1 bis 99, `null` heißt gesehen.
  final int? percent;

  /// Für einen Film oder eine Folge, `null`, wenn noch nichts gesehen ist.
  static Widget? of(WatchRecord? record) {
    if (record == null) return null;
    if (record.completed) return const ProgressMark();
    final percent = record.percent;
    return percent == null ? null : ProgressMark(percent: percent);
  }

  /// Für eine Serie: wie viele ihrer [total] Folgen gesehen sind.
  static Widget? ofSeries(int seen, int total) {
    if (seen <= 0 || total <= 0) return null;
    if (seen >= total) return const ProgressMark();
    return ProgressMark(percent: (seen * 100 / total).round().clamp(1, 99));
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xA6000000),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: percent == null
          ? const Icon(
              Icons.check_circle,
              size: 18,
              color: AppColors.success,
              semanticLabel: 'Gesehen',
            )
          : Text(
              '$percent %',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
    ),
  );
}

import 'package:material_ui/material_ui.dart';

import '../app_model.dart';
import 'login_page.dart';
import 'theme.dart';

/// Öffnet die Seite zum Anlegen oder, mit [profile], zum Ändern.
Future<void> openProfile(
  BuildContext context,
  AppModel model, {
  Profile? profile,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        LoginPage(model: model, profile: profile, adding: profile == null),
  ),
);

/// Schnellwechsel unter den Menüpunkten.
class ProfileMenu extends StatelessWidget {
  const ProfileMenu({required this.model, super.key});

  final AppModel model;

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    tooltip: 'Profil wechseln',
    onSelected: (id) => switch (id) {
      -1 => openProfile(context, model),
      -2 => openProfile(context, model, profile: model.active),
      _ => model.switchTo(id),
    },
    itemBuilder: (_) => [
      for (final profile in model.profiles)
        CheckedPopupMenuItem(
          value: profile.id,
          checked: profile.id == model.active?.id,
          child: Text(profile.name),
        ),
      const PopupMenuDivider(),
      const PopupMenuItem(value: -2, child: Text('Profil bearbeiten …')),
      const PopupMenuItem(value: -1, child: Text('Profil hinzufügen …')),
    ],
    child: SizedBox(
      width: 80,
      child: Column(
        spacing: 4,
        children: [
          const Icon(Icons.account_circle_outlined),
          Text(
            model.active?.name ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: AppColors.cyan),
          ),
        ],
      ),
    ),
  );
}

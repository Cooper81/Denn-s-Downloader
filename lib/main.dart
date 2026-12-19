import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_model.dart';
import 'keep_awake.dart';
import 'ui/app.dart';
import 'update/update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final root = Platform.isAndroid ? await _androidRoot() : await _desktopRoot();
  final model = AppModel(
    dataDirectory: Directory((await getApplicationSupportDirectory()).path),
    defaultRoot: root,
    passwords: SecurePasswordStore(),
    onBusy: keepAwake,
  );
  await model.start();
  runApp(DownloaderApp(model: model, updates: UpdateService()));
}

Future<String> _desktopRoot() async {
  final downloads =
      await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  return p.join(downloads.path, 'Denns Downloader');
}

/// Der öffentliche Download-Ordner, wo Android es ohne Berechtigung erlaubt,
/// sonst der Speicher der App.
Future<String> _androidRoot() async {
  const public = '/storage/emulated/0/Download/Denns Downloader';
  if (await AppModel.isWritable(public)) return public;
  final own =
      await getExternalStorageDirectory() ??
      await getApplicationDocumentsDirectory();
  return p.join(own.path, 'Denns Downloader');
}

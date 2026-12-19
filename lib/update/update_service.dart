import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

import '../xtream/json_read.dart';

abstract final class AppInfo {
  static const repositoryUrl = 'https://github.com/Cooper81/Denn-s-Downloader';
  static const latestReleaseApi =
      'https://api.github.com/repos/Cooper81/Denn-s-Downloader/releases/latest';
}

class UpdateException implements Exception {
  const UpdateException(this.message);

  /// Verständlicher Text für die Oberfläche.
  final String message;

  @override
  String toString() => message;
}

/// Eine neuere Version, die zu diesem Gerät passt.
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.notes,
    required this.file,
    required this.checksums,
    required this.size,
    this.installed,
  });

  final Version version;

  /// Was sich geändert hat, als einfacher Text. Kann leer sein.
  final String notes;
  final Uri file;
  final Uri checksums;
  final int size;

  /// Die laufende Version, zum Anzeigen.
  final String? installed;

  String get fileName => file.pathSegments.last;
}

/// Wie sich ein Update auf diesem Gerät einspielen lässt.
enum UpdateTarget {
  androidTv('-android-armeabi-v7a.apk'),
  androidPhone('-android-arm64-v8a.apk'),
  windowsSetup('-windows-x64-setup.exe'),

  /// Zum Beispiel die entpackte ZIP-Datei: Hier gibt es nur den Hinweis.
  manual(null);

  const UpdateTarget(this.fileSuffix);

  final String? fileSuffix;

  static UpdateTarget detect() {
    if (Platform.isAndroid) {
      // Ein Update muss dieselbe Variante sein wie die laufende App, sonst
      // passt die interne Versionsnummer nicht und Android lehnt es ab.
      return switch (Abi.current()) {
        Abi.androidArm => androidTv,
        Abi.androidArm64 => androidPhone,
        _ => manual,
      };
    }
    if (Platform.isWindows) {
      final folder = p.dirname(Platform.resolvedExecutable);
      final installed = File(p.join(folder, 'unins000.exe')).existsSync();
      return installed ? windowsSetup : manual;
    }
    return manual;
  }
}

/// Sucht, lädt und installiert neue Versionen aus den GitHub-Releases.
class UpdateService {
  UpdateService({
    UpdateTarget? target,
    Dio? dio,
    this.releaseApi = AppInfo.latestReleaseApi,
    this.downloadBase = '${AppInfo.repositoryUrl}/releases/download/',
    Future<String> Function()? currentVersion,
    Future<Directory> Function()? cacheDirectory,
  }) : target = target ?? UpdateTarget.detect(),
       _currentVersion = currentVersion ?? _installedVersion,
       _cacheDirectory = cacheDirectory ?? getTemporaryDirectory,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 30),
               headers: {'User-Agent': 'DennsDownloader'},
             ),
           );

  final UpdateTarget target;
  final String releaseApi;

  /// Nur Dateien von dieser Adresse werden geladen.
  final String downloadBase;
  final Future<String> Function() _currentVersion;
  final Future<Directory> Function() _cacheDirectory;
  final Dio _dio;

  static Future<String> _installedVersion() async =>
      (await PackageInfo.fromPlatform()).version;

  /// `null`, wenn die App aktuell ist oder es noch kein Release gibt.
  Future<AppUpdate?> check() async {
    final Map<String, dynamic> release;
    try {
      final response = await _dio.get<String>(
        releaseApi,
        options: Options(
          responseType: ResponseType.plain,
          headers: {'Accept': 'application/vnd.github+json'},
        ),
      );
      release = readMap(jsonDecode(response.data ?? ''));
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) return null;
      throw const UpdateException(
        'GitHub ist gerade nicht erreichbar. Versuche es später noch einmal.',
      );
    } on FormatException {
      throw const UpdateException('GitHub hat unerwartet geantwortet.');
    }

    final version = _parseVersion('${release['tag_name']}');
    final current = _parseVersion(await _currentVersion());
    if (version == null || current == null || version <= current) return null;

    final assets = {
      if (release['assets'] case final List<Object?> list)
        for (final asset in list.map(readMap))
          '${asset['name']}': (
            url: Uri.tryParse('${asset['browser_download_url']}'),
            size: readInt(asset['size']) ?? 0,
          ),
    };
    final suffix = target.fileSuffix;
    final file = suffix == null
        ? null
        : assets.entries
              .where((asset) => asset.key.endsWith(suffix))
              .firstOrNull
              ?.value;
    final checksums = assets['SHA256SUMS.txt'];
    final isComplete = _isTrusted(file?.url) && _isTrusted(checksums?.url);
    // Für dieses Gerät gibt es keine Datei: Der Hinweis führt zur Webseite.
    final page = Uri.parse('${AppInfo.repositoryUrl}/releases/latest');
    return AppUpdate(
      version: version,
      notes: _plainNotes('${release['body'] ?? ''}'),
      file: isComplete ? file!.url! : page,
      checksums: isComplete ? checksums!.url! : page,
      size: isComplete ? file!.size : 0,
      installed: '$current',
    );
  }

  /// Ob [update] direkt aus der App installiert werden kann.
  bool canInstall(AppUpdate update) =>
      target != UpdateTarget.manual && _isTrusted(update.file);

  bool _isTrusted(Uri? url) =>
      url != null &&
      url.normalizePath().toString().toLowerCase().startsWith(
        downloadBase.toLowerCase(),
      );

  static Version? _parseVersion(String text) {
    try {
      return Version.parse(text.startsWith('v') ? text.substring(1) : text);
    } on FormatException {
      return null;
    }
  }

  /// Entfernt die Formatierung der automatisch erzeugten Versionshinweise.
  static String _plainNotes(String markdown) => markdown
      .split('\n')
      .map((line) => line.trim())
      .where(
        (line) =>
            line.isNotEmpty &&
            !line.startsWith('<!--') &&
            !line.startsWith('**Full Changelog') &&
            !line.startsWith("## What's Changed"),
      )
      .map(
        (line) => line
            .replaceFirst(RegExp('^#+ *'), '')
            .replaceFirst(RegExp(r'^[*-] +'), '• ')
            .replaceAll('**', '')
            .replaceAll('`', '')
            .replaceFirst(RegExp(r' by @\S+ in https://\S+$'), ''),
      )
      .join('\n');

  /// Lädt die Datei und prüft sie. [onProgress] meldet Werte von 0 bis 1.
  Future<File> download(
    AppUpdate update, {
    required void Function(double progress) onProgress,
    CancelToken? cancelToken,
  }) async {
    try {
      final cache = await _cacheDirectory();
      final folder = Directory(p.join(cache.path, 'updates'));
      // Auch alte Dateien belegen sonst dauerhaft Platz.
      if (folder.existsSync()) await folder.delete(recursive: true);
      await folder.create(recursive: true);
      final file = File(p.join(folder.path, p.basename(update.fileName)));

      final sums = await _dio.getUri<String>(
        update.checksums,
        options: Options(responseType: ResponseType.plain),
        cancelToken: cancelToken,
      );
      final expected = _checksumOf(update.fileName, sums.data ?? '');
      if (expected == null) {
        throw const UpdateException('Die Prüfsumme des Updates fehlt.');
      }
      await _dio.downloadUri(
        update.file,
        file.path,
        cancelToken: cancelToken,
        onReceiveProgress: (received, total) {
          final size = total > 0 ? total : update.size;
          if (size > 0) onProgress((received / size).clamp(0, 1).toDouble());
        },
      );
      final actual = await sha256.bind(file.openRead()).first;
      if ('$actual' != expected) {
        await file.delete();
        throw const UpdateException(
          'Die geladene Datei ist beschädigt und wurde verworfen.',
        );
      }
      return file;
    } on DioException catch (error) {
      throw UpdateException(
        CancelToken.isCancel(error)
            ? 'Abgebrochen'
            : 'Der Download wurde unterbrochen. Versuche es noch einmal.',
      );
    } on FileSystemException {
      throw const UpdateException(
        'Das Update konnte nicht gespeichert werden. Ist genug Platz frei?',
      );
    }
  }

  /// Jede Zeile enthält Prüfsumme und Dateiname.
  static String? _checksumOf(String fileName, String sums) {
    for (final line in const LineSplitter().convert(sums)) {
      final parts = line.trim().split(RegExp(r'\s+\*?'));
      if (parts.length == 2 && parts[1] == fileName && parts[0].length == 64) {
        return parts[0].toLowerCase();
      }
    }
    return null;
  }

  /// Startet die Installation. Liefert `true`, wenn sich die App dafür selbst
  /// beenden muss.
  Future<bool> install(File file) async {
    try {
      switch (target) {
        case UpdateTarget.androidTv || UpdateTarget.androidPhone:
          final result = await OpenFilex.open(
            file.path,
            type: 'application/vnd.android.package-archive',
          );
          if (result.type != ResultType.done) {
            throw const UpdateException(
              'Android konnte die Installation nicht starten.',
            );
          }
          return false;
        case UpdateTarget.windowsSetup:
          await Process.start(file.path, const [
            '/SILENT',
            '/NORESTART',
          ], mode: ProcessStartMode.detached);
          return true;
        case UpdateTarget.manual:
          throw const UpdateException(
            'Auf diesem Gerät musst du das Update selbst herunterladen.',
          );
      }
    } on ProcessException {
      throw const UpdateException(
        'Die Installation konnte nicht gestartet werden.',
      );
    }
  }
}

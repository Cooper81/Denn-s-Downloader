import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import 'download/download_item.dart';
import 'download/download_manager.dart';
import 'download/nas_scan.dart';
import 'download/nfo.dart';
import 'download/size_lookup.dart';
import 'nas/nas.dart';
import 'nas/smb_nas.dart';
import 'nas/windows_nas.dart';
import 'storage/storage.dart';
import 'xtream/xtream_client.dart';
import 'xtream/xtream_credentials.dart';
import 'xtream/xtream_models.dart';
import 'history/watch_history.dart';

/// Wo die Passwörter verschlüsselt liegen.
abstract class PasswordStore {
  Future<String?> read(int profile);
  Future<void> write(int profile, String? password);
}

class SecurePasswordStore implements PasswordStore {
  static const _key = 'denns_downloader.password';
  final _storage = const FlutterSecureStorage();

  @override
  Future<String?> read(int profile) async {
    final password = await _storage.read(key: '$_key.$profile');
    // Die Fassung ohne Profile hatte nur einen Eintrag.
    if (password != null || profile != 1) return password;
    return _storage.read(key: _key);
  }

  @override
  Future<void> write(int profile, String? password) async {
    if (password != null) {
      await _storage.write(key: '$_key.$profile', value: password);
      return;
    }
    await _storage.delete(key: '$_key.$profile');
    if (profile == 1) await _storage.delete(key: _key);
  }
}

/// Ein Zugang. Das Passwort liegt getrennt im [PasswordStore].
class Profile {
  const Profile({
    required this.id,
    required this.name,
    required this.server,
    required this.username,
  });

  static Profile? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final server = json['server'];
    final username = json['username'];
    if (id is! int || server is! String || username is! String) return null;
    return Profile(
      id: id,
      name: json['name'] as String? ?? username,
      server: server,
      username: username,
    );
  }

  final int id;
  final String name;
  final String server;
  final String username;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'server': server,
    'username': username,
  };
}

typedef Catalog<T> = ({List<XtreamCategory> categories, List<T> items});

/// Profile, Zielordner und die geladenen Listen.
class AppModel extends ChangeNotifier {
  AppModel({
    required this.dataDirectory,
    required this.defaultRoot,
    required this.passwords,
    void Function(bool busy)? onBusy,
    NasAccess? nas,
    this.askLan = true,
  }) : nas = nas ?? (Platform.isAndroid ? SmbNas() : WindowsNas()) {
    downloads = DownloadManager(
      stateFile: File(p.join(dataDirectory.path, 'downloads.json')),
      // Jeder Download nutzt den Zugang, aus dem er stammt.
      resolveUri: (item) => item.uri(_credentials[item.profile]!),
      onBusy: onBusy,
      prepare: _prepare,
      fallbackFolder: (episode) => fallbackFolder(series: episode),
      connections: () => connections,
      describe: _describe,
      storage: storage,
    );
  }

  final Directory dataDirectory;

  /// Hier liegen Filme und Serien, solange nichts anderes gewählt ist.
  final String defaultRoot;
  final PasswordStore passwords;
  late final DownloadManager downloads;
  final NasAccess nas;

  /// Unter Android spricht das NAS selbst mit den Netzwerkpfaden.
  Storage get storage => switch (nas) {
    final Storage own => own,
    _ => const FileStorage(),
  };
  final _sizes = SizeLookup();
  final _servers = <NasServer>[];
  int _nextNasId = 1;

  /// Was auf anderen Geräten gesehen wurde, nach [WatchRecord.key].
  Map<String, WatchRecord> watched = const {};
  DateTime? _historyAt;
  bool _historyBusy = false;

  /// Ob nach IPTV-Geräten im WLAN gefragt wird. Im Test aus.
  final bool askLan;

  XtreamClient? client;
  XtreamAccount? account;
  final _profiles = <Profile>[];
  final _credentials = <int, XtreamCredentials>{};
  int? _activeId;
  int _nextId = 1;
  bool _loaded = false;
  String? _movieFolder;
  String? _seriesFolder;

  /// Verbindungen je Download, 1 bis 4.
  int connections = 1;

  /// Der zuletzt selbst gewählte Ordner auf dem Gerät.
  String? _localMovieFolder;
  String? _localSeriesFolder;

  /// Unter Android gewählte Ordner: Pfad und Erlaubnis.
  final _trees = <String, String>{};
  Future<Catalog<XtreamMovie>>? _movies;
  Future<Catalog<XtreamSeries>>? _series;

  String get movieFolder => _movieFolder ?? p.join(defaultRoot, 'Filme');
  String get seriesFolder => _seriesFolder ?? p.join(defaultRoot, 'Serien');
  bool get signedIn => client != null;

  /// Der Ausweichordner, wenn das NAS fehlt, ohne Prüfung.
  String localFolder({required bool series}) =>
      (series ? _localSeriesFolder : _localMovieFolder) ??
      p.join(defaultRoot, series ? 'Serien' : 'Filme');

  /// Der selbst gewählte Ordner, wenn sich dort schreiben lässt, sonst der
  /// Standardordner.
  Future<String> fallbackFolder({required bool series}) async {
    final own = series ? _localSeriesFolder : _localMovieFolder;
    if (own != null && await isWritable(own, storage)) return own;
    return p.join(defaultRoot, series ? 'Serien' : 'Filme');
  }

  List<NasServer> get servers => List.unmodifiable(_servers);
  List<Profile> get profiles => List.unmodifiable(_profiles);
  Profile? get active => _profiles.where((p) => p.id == _activeId).firstOrNull;
  String? passwordOf(int profile) => _credentials[profile]?.password;

  File get _settings => File(p.join(dataDirectory.path, 'settings.json'));

  void _useTrees() {
    if (nas case final SmbNas android) android.trees = _trees;
  }

  /// Merkt sich die Erlaubnis [tree] für den gewählten Ordner [path].
  Future<void> addDeviceFolder(String path, String tree) async {
    _trees[path] = tree;
    _useTrees();
    await _save();
  }

  /// Je Serie nur eine Anfrage, auch wenn viele Folgen geladen werden.
  final _descriptions = <String, Future<Map<String, dynamic>>>{};

  Future<Map<String, String>> _describe(DownloadItem item) async {
    final credentials = _credentials[item.profile];
    final series = item.seriesId;
    if (credentials == null || (item.isEpisode && series == null)) {
      return const {};
    }
    final key =
        '${item.profile}:${item.isEpisode ? 's$series' : 'm${item.id}'}';
    final request = _descriptions.putIfAbsent(key, () async {
      final client = XtreamClient(credentials);
      try {
        return item.isEpisode
            ? await client.seriesInfo(series!)
            : await client.movieInfo(item.id);
      } finally {
        client.close();
      }
    });
    final Map<String, dynamic> json;
    try {
      json = await request;
    } on Object {
      _descriptions.remove(key);
      rethrow;
    }
    final path = contextOf(item.path);
    final file = '${path.withoutExtension(item.path)}.nfo';
    Nfo describe(
      XtreamInfo info,
      String title, {
      String? plot,
      int? season,
      int? episode,
    }) => Nfo(
      title: title,
      plot: plot ?? info.plot,
      genre: info.genre,
      released: info.releaseDate,
      rating: info.rating,
      cast: info.cast,
      director: info.director,
      season: season,
      episode: episode,
    );
    if (!item.isEpisode) {
      final nfo = describe(XtreamMovieDetails.fromJson(json).info, item.label);
      return nfo.isEmpty ? const {} : {file: nfo.toXml('movie')};
    }
    final details = XtreamSeriesDetails.fromJson(json);
    final show = describe(details.info, item.label.split(' · ').first);
    final episode = details.seasons
        .expand((s) => s.episodes)
        .where((e) => e.id == item.id)
        .firstOrNull;
    final plot = episode?.plot;
    return {
      if (!show.isEmpty)
        path.join(path.dirname(path.dirname(item.path)), 'tvshow.nfo'): show
            .toXml('tvshow'),
      if (episode != null && plot != null)
        file: Nfo(
          title: episode.title,
          plot: plot,
          season: episode.season,
          episode: episode.number,
        ).toXml('episodedetails'),
    };
  }

  /// Setzt den Verlauf von Hand, für Tests.
  @visibleForTesting
  void showWatched(Map<String, WatchRecord> records) {
    watched = records;
    notifyListeners();
  }

  /// Holt den Seh-Verlauf des aktiven Profils: aus der Datei im Wurzelordner
  /// der NAS-Freigabe und von IPTV-Geräten im WLAN. Höchstens einmal je
  /// Minute, wenn nicht [force]. Ohne beides bleibt alles leer.
  Future<void> refreshHistory({bool force = false}) async {
    final profile = active;
    final credentials = profile == null ? null : _credentials[profile.id];
    final last = _historyAt;
    if (profile == null ||
        credentials == null ||
        _historyBusy ||
        (!force &&
            last != null &&
            DateTime.now().difference(last) < const Duration(seconds: 60))) {
      return;
    }
    _historyBusy = true;
    _historyAt = DateTime.now();
    try {
      final account = '${profile.server}|${profile.username}';
      final roots = {
        for (final folder in [movieFolder, seriesFolder]) ?shareRootOf(folder),
      };
      final sources = await Future.wait([
        for (final root in roots)
          readHistoryFile(
            storage,
            root,
            profile: profile.name,
            account: account,
          ).timeout(const Duration(seconds: 15), onTimeout: () => {}),
        if (askLan)
          fetchHistoryFromLan(
            profile: profile.name,
            account: account,
            secret: credentials.password,
          ),
      ]);
      // Inzwischen das Profil gewechselt: Der Stand gehört nicht mehr hierher.
      if (active?.id != profile.id) return;
      final merged = mergeHistory(sources);
      if (merged.length != watched.length ||
          merged.entries.any(
            (e) => watched[e.key]?.watchedAt != e.value.watchedAt,
          )) {
        watched = merged;
        notifyListeners();
      }
    } on Object {
      // Ohne NAS und ohne IPTV-Geräte bleibt der Stand leer.
    } finally {
      _historyBusy = false;
    }
  }

  Future<void> setConnections(int count) async {
    connections = count.clamp(1, 4);
    notifyListeners();
    await _save();
  }

  static String? _ownLocal(String? folder) =>
      folder == null || isNetworkPath(folder) ? null : folder;

  Future<void> start() async {
    try {
      if (await _settings.exists()) {
        final json = jsonDecode(await _settings.readAsString()) as Map;
        _movieFolder = json['movieFolder'] as String?;
        _seriesFolder = json['seriesFolder'] as String?;
        connections = ((json['connections'] as int?) ?? 1).clamp(1, 4);
        _localMovieFolder =
            json['localMovieFolder'] as String? ?? _ownLocal(_movieFolder);
        _localSeriesFolder =
            json['localSeriesFolder'] as String? ?? _ownLocal(_seriesFolder);
        final trees = json['trees'];
        if (trees is Map) _trees.addAll(trees.cast<String, String>());
        _useTrees();
        final servers = json['nas'];
        if (servers is List) {
          _servers.addAll(servers.map(NasServer.fromJson).nonNulls);
          for (final server in _servers) {
            if (server.id >= _nextNasId) _nextNasId = server.id + 1;
          }
        }
        final stored = json['profiles'];
        if (stored is List) {
          _profiles.addAll(stored.map(Profile.fromJson).nonNulls);
          _activeId = json['active'] as int?;
          _nextId = json['nextId'] as int? ?? 1;
        } else if ((json['server'] as String? ?? '').isNotEmpty) {
          // Aus der Fassung mit nur einem Zugang.
          final username = json['username'] as String? ?? '';
          _profiles.add(
            Profile(
              id: 1,
              name: username,
              server: json['server'] as String,
              username: username,
            ),
          );
          _activeId = 1;
        }
        for (final profile in _profiles) {
          if (profile.id >= _nextId) _nextId = profile.id + 1;
          final password = await passwords.read(profile.id);
          if (password == null) continue;
          _credentials[profile.id] = XtreamCredentials(
            serverUrl: profile.server,
            username: profile.username,
            password: password,
          );
        }
        _connect(_activeId);
        // Android braucht die Anmeldung auch zum Aufräumen und Prüfen. Ein
        // ausgeschaltetes NAS darf den Start nicht aufhalten.
        for (final server in _servers) {
          unawaited(connectNas(server).then((_) {}, onError: (Object _) {}));
        }
        // Erst mit den Zugängen: Die Liste setzt sofort fort.
        if (_credentials.isNotEmpty) await _loadDownloads();
      }
    } on Object {
      // Beschädigte Einstellungen: neu anmelden.
    }
    notifyListeners();
    // Was auf anderen Geräten gesehen wurde, ohne den Start aufzuhalten.
    unawaited(refreshHistory());
  }

  Future<void> _loadDownloads() async {
    if (_loaded) return;
    _loaded = true;
    await downloads.load();
  }

  void _connect(int? id) {
    final credentials = _credentials[id];
    client?.close();
    client = credentials == null ? null : XtreamClient(credentials);
    account = null;
    _movies = null;
    _series = null;
    if (client != null) unawaited(_refreshAccount());
  }

  Future<void> _refreshAccount() async {
    final asked = client;
    try {
      final answer = await asked?.authenticate();
      // Inzwischen gewechselt?
      if (asked != client) return;
      account = answer;
      notifyListeners();
    } on Object {
      // Ohne Netz bleibt die Angabe leer.
    }
  }

  /// Legt ein Profil an oder ändert das mit [id] und wechselt dorthin. Wirft
  /// [XtreamException], wenn die Daten nicht stimmen.
  Future<void> saveProfile({
    int? id,
    required String name,
    required String server,
    required String username,
    required String password,
  }) async {
    final credentials = XtreamCredentials.fromInput(
      serverUrl: server,
      username: username,
      password: password,
    );
    final check = XtreamClient(credentials);
    try {
      await check.authenticate();
    } finally {
      check.close();
    }
    final profile = Profile(
      id: id ?? _nextId++,
      name: name.trim().isEmpty ? credentials.username : name.trim(),
      server: credentials.serverUrl,
      username: credentials.username,
    );
    await passwords.write(profile.id, credentials.password);
    final index = _profiles.indexWhere((p) => p.id == profile.id);
    index < 0 ? _profiles.add(profile) : _profiles[index] = profile;
    _credentials[profile.id] = credentials;
    _activeId = profile.id;
    await _save();
    watched = const {};
    _connect(profile.id);
    await _loadDownloads();
    notifyListeners();
    unawaited(refreshHistory(force: true));
  }

  Future<void> switchTo(int id) async {
    if (id == _activeId) return;
    _activeId = id;
    watched = const {};
    _connect(id);
    notifyListeners();
    unawaited(refreshHistory(force: true));
    await _save();
  }

  /// Löscht den Zugang samt angefangenen Downloads. Fertige Dateien bleiben.
  Future<void> deleteProfile(int id) async {
    await downloads.dropProfile(id);
    await passwords.write(id, null);
    _profiles.removeWhere((p) => p.id == id);
    _credentials.remove(id);
    if (_activeId == id) {
      _activeId = _profiles.firstOrNull?.id;
      _connect(_activeId);
    }
    await _save();
    notifyListeners();
  }

  /// Legt ein NAS an oder ändert das mit [id]. Meldet zur Probe an und wirft
  /// sonst [NasException]. Ein leeres [password] lässt das vorhandene stehen.
  Future<NasServer> saveNas({
    int? id,
    required String name,
    required String address,
    required String share,
    required String username,
    required String password,
  }) async {
    final (host, fromAddress) = NasServer.parseAddress(address);
    if (host.isEmpty) {
      throw const NasException('Bitte die Adresse des Servers eingeben.');
    }
    final folder = NasServer.parseAddress('x\\$share').$2;
    final server = NasServer(
      id: id ?? _nextNasId,
      name: name.trim().isEmpty ? host : name.trim(),
      host: host,
      username: username.trim(),
      share: folder.isEmpty ? fromAddress : folder,
    );
    final secret = password.isNotEmpty || id == null
        ? password
        : await passwords.read(server.passwordId) ?? '';
    await nas.connect(server, secret);
    await passwords.write(server.passwordId, secret.isEmpty ? null : secret);
    final index = _servers.indexWhere((s) => s.id == server.id);
    if (index < 0) {
      _servers.add(server);
      _nextNasId++;
    } else {
      _servers[index] = server;
    }
    await _save();
    notifyListeners();
    return server;
  }

  Future<void> deleteNas(NasServer server) async {
    await passwords.write(server.passwordId, null);
    _servers.removeWhere((s) => s.id == server.id);
    await _save();
    notifyListeners();
  }

  Future<void> connectNas(NasServer server) async =>
      nas.connect(server, await passwords.read(server.passwordId) ?? '');

  /// Meldet vor einem Download am NAS an, auf dem das Ziel liegt, auch nach
  /// einem Neustart von PC oder NAS.
  Future<void> _prepare(String path) async {
    final server = _servers.where((s) => s.holds(path)).firstOrNull;
    if (server != null) await connectNas(server);
  }

  Future<Catalog<XtreamMovie>> movies({bool reload = false}) {
    if (reload || _movies == null) {
      _movies = _catalog(client!.movieCategories(), client!.movies());
    }
    return _movies!;
  }

  Future<Catalog<XtreamSeries>> series({bool reload = false}) {
    if (reload || _series == null) {
      _series = _catalog(client!.seriesCategories(), client!.series());
    }
    return _series!;
  }

  static Future<Catalog<T>> _catalog<T>(
    Future<List<XtreamCategory>> categories,
    Future<List<T>> items,
  ) async {
    final (c, i) = await (categories, items).wait;
    return (categories: c, items: i);
  }

  /// Gibt `false` zurück, wenn in den Ordner nicht geschrieben werden kann.
  /// Bereits eingereihte Downloads behalten ihr Ziel.
  Future<bool> setFolder(String path, {required bool series}) async {
    final folder = path.trim();
    if (!(p.isAbsolute(folder) || isNetworkPath(folder)) ||
        !await isWritable(folder, storage)) {
      return false;
    }
    if (series) {
      _seriesFolder = folder;
      _localSeriesFolder = _ownLocal(folder) ?? _localSeriesFolder;
    } else {
      _movieFolder = folder;
      _localMovieFolder = _ownLocal(folder) ?? _localMovieFolder;
    }
    await _save();
    notifyListeners();
    return true;
  }

  static Future<bool> isWritable(
    String path, [
    Storage storage = const FileStorage(),
  ]) async {
    try {
      await storage.createDirectory(path);
      // Ohne Punkt am Anfang: Den lehnt Android in manchen Ordnern ab.
      final probe = contextOf(path).join(path, 'denns_probe.tmp');
      await (await storage.openWrite(probe, append: false)).close();
      await storage.delete(probe);
      return true;
    } on Object {
      return false;
    }
  }

  /// Neben einem laufenden Download wird nicht nachgefragt: Viele Anbieter
  /// erlauben nur eine Verbindung.
  bool get busy => downloads.items.any((i) => i.state == DownloadState.running);

  /// Größe eines Films oder einer Folge in Bytes, soweit zu erfahren.
  Future<int?> sizeOf({
    required bool episode,
    required int id,
    required String extension,
  }) {
    final credentials = _credentials[_activeId];
    if (credentials == null) return Future.value();
    final key = '$_activeId:${episode ? 'e' : 'm'}$id';
    final known = _sizes.known(key);
    if (known != null || busy) return Future.value(known);
    return _sizes.sizeOf(
      key,
      episode
          ? credentials.episodeUri(id, extension)
          : credentials.movieUri(id, extension),
      skip: () => busy,
    );
  }

  /// Die gewählten Ordner, die auf einem NAS liegen.
  List<String> get nasFolders => {
    for (final folder in [movieFolder, seriesFolder])
      if (isNetworkPath(folder)) folder,
  }.toList();

  Future<String?>? _scan;

  /// Liest die NAS-Ordner ein, damit auch erscheint, was ein anderes Gerät
  /// geladen hat. Liefert eine Fehlermeldung oder `null`.
  Future<String?> refreshNas() =>
      _scan ??= _readNas().whenComplete(() => _scan = null);

  Future<String?> _readNas() async {
    final folders = nasFolders;
    final profile = _activeId;
    if (folders.isEmpty || profile == null) return null;
    // Nur was schon vor dem Lesen fertig war, darf als verschwunden gelten.
    final known = {
      for (final i in downloads.items)
        if (i.state == DownloadState.done) i.key,
    };
    try {
      for (final folder in folders) {
        await _prepare(folder);
      }
      final found = await scanFolders(
        storage,
        profile: profile,
        movies: isNetworkPath(movieFolder) ? movieFolder : null,
        series: isNetworkPath(seriesFolder) ? seriesFolder : null,
      );
      await downloads.syncFolders(folders, found, known: known);
      return null;
    } on NasException catch (e) {
      return 'NAS: ${e.message}';
    } on FileSystemException catch (e) {
      return 'Das NAS lässt sich nicht lesen. ${e.message}';
    }
  }

  Future<void> download(XtreamMovie movie) => downloads.enqueue([
    DownloadItem.movie(movie, profile: _activeId!, folder: movieFolder),
  ]);

  Future<void> downloadEpisodes(
    XtreamSeries show,
    Iterable<XtreamEpisode> episodes,
  ) => downloads.enqueue([
    for (final episode in episodes)
      DownloadItem.episode(
        show,
        episode,
        profile: _activeId!,
        folder: seriesFolder,
      ),
  ]);

  Future<void> _save() async {
    await dataDirectory.create(recursive: true);
    await _settings.writeAsString(
      jsonEncode({
        'profiles': [for (final p in _profiles) p.toJson()],
        'active': _activeId,
        'nextId': _nextId,
        'trees': _trees,
        'nas': [for (final s in _servers) s.toJson()],
        'movieFolder': _movieFolder,
        'seriesFolder': _seriesFolder,
        'connections': connections,
        'localMovieFolder': _localMovieFolder,
        'localSeriesFolder': _localSeriesFolder,
      }),
    );
  }
}

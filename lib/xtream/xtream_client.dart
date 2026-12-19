import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'json_read.dart';
import 'xtream_credentials.dart';
import 'xtream_exception.dart';
import 'xtream_models.dart';

/// Zugriff auf `player_api.php`. Jede Methode wirft bei Fehlern ausschließlich
/// [XtreamException].
class XtreamClient {
  XtreamClient(
    this.credentials, {
    this.retryDelay = const Duration(seconds: 1),
    Duration connectTimeout = const Duration(seconds: 10),
    Duration receiveTimeout = const Duration(seconds: 60),
  }) : _dio = Dio(
         BaseOptions(
           connectTimeout: connectTimeout,
           receiveTimeout: receiveTimeout,
           responseType: ResponseType.bytes,
           headers: {'User-Agent': userAgent},
         ),
       );

  static const userAgent = 'DennsDownloader';

  /// Dekodiert direkt aus den Bytes. Das spart bei großen Filmlisten den
  /// Zwischenschritt über einen vollständigen String.
  static final _jsonDecoder = const Utf8Decoder(allowMalformed: true)
      .fuse(const JsonDecoder());

  final XtreamCredentials credentials;
  final Duration retryDelay;
  final Dio _dio;

  bool _closed = false;

  /// Bricht laufende Anfragen ab, sie werden auch nicht wiederholt.
  void close() {
    _closed = true;
    _dio.close(force: true);
  }

  /// Prüft die Zugangsdaten. Abgelaufene oder gesperrte Konten werden mit
  /// ihrem Status zurückgegeben. Ohne Wiederholung, damit ein Tippfehler in der
  /// Adresse schnell auffällt.
  Future<XtreamAccount> authenticate() async {
    final user = readMap(readMap(await _get(const {}, 1))['user_info']);
    if (user.isEmpty) throw const XtreamException(XtreamError.invalidResponse);
    if (user.containsKey('auth') && !readBool(user['auth'])) {
      throw const XtreamException(XtreamError.unauthorized);
    }
    return XtreamAccount.fromJson(user);
  }

  Future<List<XtreamCategory>> movieCategories() =>
      _list('get_vod_categories', XtreamCategory.fromJson);

  Future<List<XtreamCategory>> seriesCategories() =>
      _list('get_series_categories', XtreamCategory.fromJson);

  Future<List<XtreamMovie>> movies() =>
      _list('get_vod_streams', XtreamMovie.fromJson);

  Future<List<XtreamSeries>> series() =>
      _list('get_series', XtreamSeries.fromJson);

  /// Rohdaten für [XtreamMovieDetails.fromJson], damit sie sich cachen lassen.
  Future<Map<String, dynamic>> movieInfo(int streamId) =>
      _object('get_vod_info', {'vod_id': '$streamId'});

  /// Rohdaten für [XtreamSeriesDetails.fromJson].
  Future<Map<String, dynamic>> seriesInfo(int seriesId) =>
      _object('get_series_info', {'series_id': '$seriesId'});

  Future<Map<String, dynamic>> _object(
    String action,
    Map<String, String> parameters,
  ) async {
    final json = await _get({'action': action, ...parameters});
    if (json is Map<String, dynamic>) return json;
    // Unbekannte Einträge beantworten viele Panels mit einer leeren Liste.
    if (json is List && json.isEmpty) return const {};
    throw const XtreamException(XtreamError.invalidResponse);
  }

  Future<List<T>> _list<T extends Object>(
    String action,
    T? Function(Map<String, dynamic>) parse,
  ) async {
    final json = await _get({'action': action});
    if (json is Map<String, dynamic> && json.containsKey('user_info')) {
      // Abgelehnte Aktionen beantworten manche Panels mit den Kontodaten. Das
      // darf nicht als leere Liste gelten, sonst würde der Cache geleert.
      throw const XtreamException(XtreamError.forbidden);
    }
    if (json is! List && json is! Map) {
      throw const XtreamException(XtreamError.invalidResponse);
    }
    final items = readObjects(json).map(parse).nonNulls.toList();
    if (items.isEmpty && json is Map && json.isNotEmpty) {
      throw const XtreamException(XtreamError.invalidResponse);
    }
    return items;
  }

  Future<Object?> _get(
    Map<String, String> parameters, [
    int maxAttempts = 3,
  ]) async {
    for (var attempt = 1; ; attempt++) {
      try {
        final response = await _dio.getUri<Uint8List>(
          credentials.apiUri(parameters),
        );
        return _jsonDecoder.convert(response.data ?? Uint8List(0));
      } on FormatException {
        throw const XtreamException(XtreamError.invalidResponse);
      } on DioException catch (exception) {
        final (error, retry) = _translate(exception);
        if (!retry || _closed || attempt >= maxAttempts) throw error;
        await Future<void>.delayed(retryDelay * attempt);
        if (_closed) throw error;
      }
    }
  }

  (XtreamException, bool retry) _translate(DioException exception) {
    final status = exception.response?.statusCode;
    return switch (exception.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => (
        const XtreamException(XtreamError.timeout),
        true,
      ),
      DioExceptionType.badResponse => switch (status) {
        401 => (const XtreamException(XtreamError.unauthorized), false),
        403 => (const XtreamException(XtreamError.forbidden), false),
        _ => (
          XtreamException(XtreamError.serverError, statusCode: status),
          status == 429 || (status != null && status >= 500 && status < 600),
        ),
      },
      _ => (const XtreamException(XtreamError.unreachable), true),
    };
  }
}

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../vod/models.dart';
import 'models.dart';

class LiveSourceError implements Exception {
  LiveSourceError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Cliente Xtream Codes (player_api.php): TV en vivo, películas y series.
/// Mismos endpoints y mensajes que ATV+ para Android.
class XtreamClient {
  XtreamClient(LiveSource source, {http.Client? client})
    : _source = source,
      _client = client ?? http.Client(),
      base = normServer(source.server);

  final LiveSource _source;
  final http.Client _client;
  final String base;

  String get _user => _source.user;
  String get _pass => _source.pass;

  static String _enc(String s) => Uri.encodeQueryComponent(s);

  /// URL de la API. Pura y probada: las credenciales van codificadas.
  String apiUrl(String action, [String extra = '']) {
    final b = StringBuffer(
      '$base/player_api.php?username=${_enc(_user)}&password=${_enc(_pass)}',
    );
    if (action.isNotEmpty) b.write('&action=$action');
    b.write(extra);
    return b.toString();
  }

  /// URL de reproducción de un canal en vivo (HLS, como en Android).
  String liveStreamUrl(int streamId) =>
      '$base/live/${_enc(_user)}/${_enc(_pass)}/$streamId.m3u8';

  Future<dynamic> _getJson(String url) async {
    final http.Response r;
    try {
      r = await _client
          .get(Uri.parse(url), headers: {'User-Agent': 'ATV+ iOS'})
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      throw LiveSourceError(
        'No se pudo conectar con el servidor Xtream. '
        'Revisa la dirección y tu internet.',
      );
    }
    if (r.statusCode != 200) {
      throw LiveSourceError(
        'No se pudo entrar al servidor Xtream (HTTP ${r.statusCode}). '
        'Revisa el servidor, usuario y contraseña.',
      );
    }
    try {
      return jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true));
    } catch (_) {
      throw LiveSourceError(
        'El servidor no respondió como Xtream. Revisa la dirección.',
      );
    }
  }

  /// Categorías de TV en vivo: id → nombre.
  Future<Map<String, String>> liveCategories() async {
    final data = await _getJson(apiUrl('get_live_categories'));
    return parseCategories(data);
  }

  static Map<String, String> parseCategories(dynamic data) {
    final out = <String, String>{};
    if (data is List) {
      for (final item in data) {
        if (item is Map) {
          final id = item['category_id']?.toString() ?? '';
          if (id.isNotEmpty) {
            out[id] = item['category_name']?.toString() ?? '';
          }
        }
      }
    }
    return out;
  }

  /// Canales en vivo de la cuenta, con su categoría ya resuelta.
  Future<List<LiveChannel>> liveChannels() async {
    // Primero se valida la cuenta, igual que en Android, para dar un
    // mensaje claro si el usuario o la contraseña están mal.
    final info = await _getJson(apiUrl(''));
    final ui = info is Map ? info['user_info'] : null;
    if (ui is! Map) {
      throw LiveSourceError(
        'El servidor no respondió como Xtream. Revisa la dirección.',
      );
    }
    if (ui['auth']?.toString() == '0') {
      throw LiveSourceError('Usuario o contraseña de Xtream incorrectos.');
    }
    final cats = await liveCategories().catchError((_) => <String, String>{});
    final data = await _getJson(apiUrl('get_live_streams'));
    return parseLiveStreams(data, cats, _source.id, liveStreamUrl);
  }

  static List<LiveChannel> parseLiveStreams(
    dynamic data,
    Map<String, String> categories,
    String sourceId,
    String Function(int streamId) streamUrl,
  ) {
    final out = <LiveChannel>[];
    if (data is! List) return out;
    for (final item in data) {
      if (item is! Map) continue;
      final id = int.tryParse(item['stream_id']?.toString() ?? '') ?? 0;
      if (id == 0) continue;
      final catId = item['category_id']?.toString() ?? '';
      out.add(
        LiveChannel(
          id: 'l$id',
          name: item['name']?.toString() ?? '',
          url: streamUrl(id),
          logo: item['stream_icon']?.toString() ?? '',
          group: categories[catId] ?? 'Sin categoría',
          sourceId: sourceId,
          epgId: item['epg_channel_id']?.toString() ?? '',
          xtStream: id,
        ),
      );
    }
    return out;
  }

  /// Guía corta de un canal (ahora y después), como `shortEpg` en
  /// Android: títulos en base64 y marcas en segundos.
  Future<List<ProgramInfo>> shortEpg(int streamId) async {
    try {
      final data = await _getJson(
        apiUrl('get_short_epg', '&stream_id=$streamId&limit=8'),
      );
      return parseShortEpg(data);
    } catch (_) {
      return const [];
    }
  }

  static List<ProgramInfo> parseShortEpg(dynamic data) {
    final out = <ProgramInfo>[];
    final listings = data is Map ? data['epg_listings'] : null;
    if (listings is! List) return out;
    for (final p in listings) {
      if (p is! Map) continue;
      final startSec =
          int.tryParse(p['start_timestamp']?.toString() ?? '') ?? 0;
      if (startSec == 0) continue;
      final stopSec = int.tryParse(p['stop_timestamp']?.toString() ?? '') ?? 0;
      final start = DateTime.fromMillisecondsSinceEpoch(startSec * 1000);
      final end = stopSec > 0
          ? DateTime.fromMillisecondsSinceEpoch(stopSec * 1000)
          : start.add(const Duration(hours: 1));
      out.add(
        ProgramInfo(
          start: start,
          end: end,
          title: _b64(p['title']?.toString() ?? ''),
          desc: _b64(p['description']?.toString() ?? ''),
        ),
      );
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  static String _b64(String s) {
    if (s.isEmpty) return '';
    try {
      return utf8.decode(base64.decode(s), allowMalformed: true);
    } catch (_) {
      return s;
    }
  }
  // ---- Películas y series (Fase 3) ----

  /// URL de reproducción de una película, con su extensión real.
  String movieUrl(int streamId, String ext) =>
      '$base/movie/${_enc(_user)}/${_enc(_pass)}/$streamId.${ext.isEmpty ? 'mp4' : ext}';

  /// URL de reproducción de un episodio de serie.
  String episodeUrl(String episodeId, String ext) =>
      '$base/series/${_enc(_user)}/${_enc(_pass)}/$episodeId.${ext.isEmpty ? 'mp4' : ext}';

  static int _tmdbOf(Map<dynamic, dynamic> o) =>
      int.tryParse((o['tmdb'] ?? o['tmdb_id'] ?? '').toString()) ?? 0;

  static int _addedOf(Map<dynamic, dynamic> o) =>
      int.tryParse((o['added'] ?? o['last_modified'] ?? '').toString()) ?? 0;

  static double _ratingOf(Map<dynamic, dynamic> o) =>
      double.tryParse((o['rating'] ?? '').toString()) ?? 0;

  /// Películas de la cuenta (`get_vod_streams` + categorías).
  Future<List<VodItem>> movies() async {
    final cats = await _getJson(apiUrl('get_vod_categories'))
        .then(parseCategories)
        .catchError((_) => <String, String>{});
    final data = await _getJson(apiUrl('get_vod_streams'));
    return parseMovies(data, cats, _source.id, movieUrl);
  }

  static List<VodItem> parseMovies(
    dynamic data,
    Map<String, String> categories,
    String sourceId,
    String Function(int streamId, String ext) streamUrl,
  ) {
    final out = <VodItem>[];
    if (data is! List) return out;
    for (final item in data) {
      if (item is! Map) continue;
      final id = int.tryParse(item['stream_id']?.toString() ?? '') ?? 0;
      if (id == 0) continue;
      final catId = item['category_id']?.toString() ?? '';
      out.add(
        VodItem(
          id: 'm$id',
          name: item['name']?.toString() ?? '',
          kind: VodKind.movie,
          sourceId: sourceId,
          url: streamUrl(id, item['container_extension']?.toString() ?? ''),
          poster: item['stream_icon']?.toString() ?? '',
          group: categories[catId] ?? 'Sin categoría',
          tmdbId: _tmdbOf(item),
          xtId: id,
          added: _addedOf(item),
          rating: _ratingOf(item),
        ),
      );
    }
    return out;
  }

  /// Series de la cuenta (`get_series` + categorías). Los episodios se
  /// piden al abrir cada serie.
  Future<List<VodItem>> seriesList() async {
    final cats = await _getJson(apiUrl('get_series_categories'))
        .then(parseCategories)
        .catchError((_) => <String, String>{});
    final data = await _getJson(apiUrl('get_series'));
    return parseSeries(data, cats, _source.id);
  }

  static List<VodItem> parseSeries(
    dynamic data,
    Map<String, String> categories,
    String sourceId,
  ) {
    final out = <VodItem>[];
    if (data is! List) return out;
    for (final item in data) {
      if (item is! Map) continue;
      final id = int.tryParse(item['series_id']?.toString() ?? '') ?? 0;
      if (id == 0) continue;
      final catId = item['category_id']?.toString() ?? '';
      out.add(
        VodItem(
          id: 's$id',
          name: item['name']?.toString() ?? '',
          kind: VodKind.series,
          sourceId: sourceId,
          poster: item['cover']?.toString() ?? '',
          group: categories[catId] ?? 'Sin categoría',
          tmdbId: _tmdbOf(item),
          xtId: id,
          added: _addedOf(item),
          rating: _ratingOf(item),
        ),
      );
    }
    return out;
  }

  /// Ficha de una película según el proveedor (`get_vod_info`).
  /// Si el servidor no la da, devuelve una ficha vacía (no es error).
  Future<VodInfo> vodInfo(int streamId) async {
    try {
      final data = await _getJson(apiUrl('get_vod_info', '&vod_id=$streamId'));
      return parseVodInfo(data);
    } catch (_) {
      return const VodInfo();
    }
  }

  static VodInfo parseVodInfo(dynamic data) {
    final info = data is Map ? data['info'] : null;
    if (info is! Map) return const VodInfo();
    String s(String k) => info[k]?.toString() ?? '';
    var backdrop = '';
    final paths = info['backdrop_path'];
    if (paths is List && paths.isNotEmpty) {
      backdrop = paths.first?.toString() ?? '';
    } else if (paths is String) {
      backdrop = paths;
    }
    return VodInfo(
      plot: s('plot').isNotEmpty ? s('plot') : s('description'),
      cast: s('cast'),
      director: s('director'),
      genre: s('genre'),
      duration: s('duration'),
      releaseDate: s('releasedate').isNotEmpty
          ? s('releasedate')
          : s('release_date'),
      backdrop: backdrop,
      poster: s('movie_image'),
      rating: double.tryParse(s('rating')) ?? 0,
    );
  }

  /// Episodios e info de una serie (`get_series_info`), igual que
  /// `episodes` en Android: episodios agrupados por temporada, que
  /// puede venir como objeto o como lista.
  Future<({VodInfo info, List<Episode> episodes})> seriesInfo(
    VodItem series,
  ) async {
    final data = await _getJson(
      apiUrl('get_series_info', '&series_id=${series.xtId}'),
    );
    return parseSeriesInfo(data, series, episodeUrl);
  }

  static ({VodInfo info, List<Episode> episodes}) parseSeriesInfo(
    dynamic data,
    VodItem series,
    String Function(String episodeId, String ext) streamUrl,
  ) {
    var info = const VodInfo();
    final episodes = <Episode>[];
    if (data is! Map) return (info: info, episodes: episodes);
    final rawInfo = data['info'];
    if (rawInfo is Map) {
      String s(String k) => rawInfo[k]?.toString() ?? '';
      var backdrop = '';
      final paths = rawInfo['backdrop_path'];
      if (paths is List && paths.isNotEmpty) {
        backdrop = paths.first?.toString() ?? '';
      } else if (paths is String) {
        backdrop = paths;
      }
      info = VodInfo(
        plot: s('plot'),
        cast: s('cast'),
        director: s('director'),
        genre: s('genre'),
        duration: s('episode_run_time'),
        releaseDate: s('releaseDate').isNotEmpty
            ? s('releaseDate')
            : s('release_date'),
        backdrop: backdrop,
        poster: s('cover'),
        rating: double.tryParse(s('rating')) ?? 0,
      );
    }
    final eps = data['episodes'];
    final groups = <(String, List<dynamic>)>[];
    if (eps is Map) {
      for (final entry in eps.entries) {
        if (entry.value is List) {
          groups.add((entry.key.toString(), entry.value as List));
        }
      }
    } else if (eps is List) {
      for (var i = 0; i < eps.length; i++) {
        if (eps[i] is List) groups.add(('${i + 1}', eps[i] as List));
      }
    }
    final title = series.displayTitle;
    for (final (seasonKey, list) in groups) {
      for (final e in list) {
        if (e is! Map) continue;
        final seasonRaw = int.tryParse(e['season']?.toString() ?? '') ?? 0;
        final season = seasonRaw > 0
            ? seasonRaw
            : (int.tryParse(seasonKey) ?? 1);
        final number = int.tryParse(e['episode_num']?.toString() ?? '') ?? 0;
        final epId = e['id']?.toString() ?? '';
        if (epId.isEmpty) continue;
        final epInfo = e['info'];
        final img = epInfo is Map
            ? (epInfo['movie_image']?.toString() ?? '')
            : '';
        final plot = epInfo is Map ? (epInfo['plot']?.toString() ?? '') : '';
        final durSec = epInfo is Map
            ? (int.tryParse(epInfo['duration_secs']?.toString() ?? '') ?? 0)
            : 0;
        final epTitle = e['title']?.toString() ?? '';
        episodes.add(
          Episode(
            id: 'e$epId',
            title: epTitle.isEmpty
                ? '$title S${season.toString().padLeft(2, '0')}'
                      'E${number.toString().padLeft(2, '0')}'
                : epTitle,
            url: streamUrl(epId, e['container_extension']?.toString() ?? ''),
            season: season,
            number: number,
            poster: img.isEmpty ? series.poster : img,
            plot: plot,
            durationSec: durSec,
          ),
        );
      }
    }
    episodes.sort((a, b) {
      final bySeason = a.season.compareTo(b.season);
      return bySeason != 0 ? bySeason : a.number.compareTo(b.number);
    });
    return (info: info, episodes: episodes);
  }
}

/// Descarga una lista M3U y la devuelve como texto, con errores claros.
Future<String> fetchM3uText(String url, {http.Client? client}) async {
  final c = client ?? http.Client();
  final http.Response r;
  try {
    r = await c
        .get(Uri.parse(url.trim()), headers: {'User-Agent': 'ATV+ iOS'})
        .timeout(const Duration(seconds: 60));
  } catch (_) {
    throw LiveSourceError(
      'No se pudo descargar la lista M3U. Revisa la dirección y tu internet.',
    );
  }
  if (r.statusCode != 200) {
    throw LiveSourceError(
      'No se pudo descargar la lista M3U (HTTP ${r.statusCode}).',
    );
  }
  return utf8.decode(r.bodyBytes, allowMalformed: true);
}

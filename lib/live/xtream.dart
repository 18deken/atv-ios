import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

class LiveSourceError implements Exception {
  LiveSourceError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Cliente Xtream Codes (player_api.php), solo TV en vivo en esta fase.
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

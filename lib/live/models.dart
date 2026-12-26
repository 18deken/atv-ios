/// Modelos de TV en vivo (Fase 2).
///
/// La estructura de [LiveSource] es la misma que guarda ATV+ para Android
/// en `cfg.sources` del documento `family` de la cuenta familiar:
/// `{id, name, type, server, user, pass, url, epgUrl, enabled}`, con
/// `type` = `"xtream"` o `"m3u"`. Así las listas ya sincronizadas se
/// usan tal cual, sin cambios en el servidor.
class LiveSource {
  const LiveSource({
    required this.id,
    required this.name,
    required this.type,
    this.server = '',
    this.user = '',
    this.pass = '',
    this.url = '',
    this.epgUrl = '',
    this.enabled = true,
    this.manual = false,
  });

  final String id;
  final String name;

  /// `"xtream"` o `"m3u"`.
  final String type;
  final String server;
  final String user;
  final String pass;
  final String url;
  final String epgUrl;
  final bool enabled;

  /// true si se agregó a mano en este aparato (modo sin cuenta). Las
  /// fuentes de la cuenta familiar nunca se escriben en disco: viven en
  /// memoria mientras dura la sesión.
  final bool manual;

  bool get isXtream => type == 'xtream';
  bool get isM3u => type == 'm3u';

  factory LiveSource.fromCfgJson(Map<String, dynamic> json) {
    String s(String k) => json[k]?.toString() ?? '';
    return LiveSource(
      id: s('id'),
      name: s('name'),
      type: s('type'),
      server: s('server'),
      user: s('user'),
      pass: s('pass'),
      url: s('url'),
      epgUrl: s('epgUrl'),
      enabled: json['enabled'] is bool ? json['enabled'] as bool : true,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'server': server,
    'user': user,
    'pass': pass,
    'url': url,
    'epgUrl': epgUrl,
    'enabled': enabled,
    'manual': manual,
  };

  factory LiveSource.fromStoredJson(Map<String, dynamic> json) {
    final base = LiveSource.fromCfgJson(json);
    return LiveSource(
      id: base.id,
      name: base.name,
      type: base.type,
      server: base.server,
      user: base.user,
      pass: base.pass,
      url: base.url,
      epgUrl: base.epgUrl,
      enabled: base.enabled,
      manual: json['manual'] == true,
    );
  }

  /// Identifica la configuración: si cambian servidor/usuario/dirección,
  /// la copia guardada de canales ya no sirve.
  String get fingerprint =>
      [type, server, user, pass.hashCode.toString(), url].join('|');
}

/// Un canal en vivo de una fuente.
class LiveChannel {
  const LiveChannel({
    required this.id,
    required this.name,
    required this.url,
    required this.logo,
    required this.group,
    required this.sourceId,
    this.epgId = '',
    this.xtStream = 0,
  });

  /// Id dentro de la fuente (`l<stream_id>` en Xtream, `c<n>` en M3U,
  /// igual que en Android).
  final String id;
  final String name;
  final String url;
  final String logo;
  final String group;
  final String sourceId;
  final String epgId;

  /// stream_id de Xtream (para pedir la guía corta); 0 si no es Xtream.
  final int xtStream;

  /// Clave estable para favoritos/recientes locales.
  String get key => '$sourceId|$id';

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'logo': logo,
    'group': group,
    'sourceId': sourceId,
    'epgId': epgId,
    'xtStream': xtStream,
  };

  factory LiveChannel.fromJson(Map<String, dynamic> json) {
    String s(String k) => json[k]?.toString() ?? '';
    return LiveChannel(
      id: s('id'),
      name: s('name'),
      url: s('url'),
      logo: s('logo'),
      group: s('group'),
      sourceId: s('sourceId'),
      epgId: s('epgId'),
      xtStream: json['xtStream'] is num ? (json['xtStream'] as num).toInt() : 0,
    );
  }
}

/// Un programa de la guía (ahora/después).
class ProgramInfo {
  const ProgramInfo({
    required this.start,
    required this.end,
    required this.title,
    this.desc = '',
  });

  final DateTime start;
  final DateTime end;
  final String title;
  final String desc;

  bool isOnAt(DateTime now) => !now.isBefore(start) && now.isBefore(end);
}

/// Normaliza el servidor Xtream igual que Android (`normServer`):
/// sin barra final y con `http://` si no trae esquema.
String normServer(String s) {
  var v = s.trim();
  while (v.endsWith('/')) {
    v = v.substring(0, v.length - 1);
  }
  if (v.isNotEmpty &&
      !RegExp(r'^https?://', caseSensitive: false).hasMatch(v)) {
    v = 'http://$v';
  }
  return v;
}

/// ¿Este elemento de una lista M3U parece TV en vivo (y no película o
/// serie)? Misma idea que `guessType` en Android.
bool looksLive(String group, String url) {
  final u = url.toLowerCase();
  final g = group.toLowerCase();
  if (u.contains('/series/') || u.contains('/movie/')) return false;
  if (u.contains('/live/')) return true;
  if (RegExp(r'serie|tv show|temporada|novela').hasMatch(g)) return false;
  if (RegExp(r'pel[ií]cula|movie|vod').hasMatch(g)) return false;
  if (RegExp(r'\.(mp4|mkv|avi|webm)(\?|$)').hasMatch(u)) return false;
  return true;
}

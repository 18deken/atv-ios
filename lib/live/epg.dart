import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Guía XMLTV completa (Fase 4), como `Epg.kt` en Android: acepta
/// `.xml` y `.gz`, solo guarda los canales que están en tus listas y
/// solo la ventana útil (desde el inicio de hoy hasta dentro de
/// 36 horas), porque las guías de los proveedores traen miles de
/// canales y días enteros. El parseo corre en un isolate para no
/// congelar la pantalla con archivos grandes.
class XmltvGuide {
  const XmltvGuide(this.programs, this.names);

  /// id de canal XMLTV → programas ordenados por hora.
  final Map<String, List<ProgramInfo>> programs;

  /// nombre normalizado → id de canal XMLTV.
  final Map<String, String> names;

  bool get isEmpty => programs.isEmpty;

  /// Programas de un canal de la lista: primero por `tvg-id` /
  /// `epg_channel_id`, y si no, por nombre normalizado.
  List<ProgramInfo>? forChannel(LiveChannel ch) {
    if (ch.epgId.isNotEmpty) {
      final byId = programs[ch.epgId];
      if (byId != null) return byId;
    }
    final id = names[normKey(ch.name)];
    return id == null ? null : programs[id];
  }
}

/// Ahora y siguiente de una lista de programas (como `nowNext` en
/// Android). Si nada está al aire, devuelve el próximo programa.
({ProgramInfo? now, ProgramInfo? next}) nowNext(
  List<ProgramInfo>? list, [
  DateTime? at,
]) {
  if (list == null || list.isEmpty) return (now: null, next: null);
  final now = at ?? DateTime.now();
  for (var i = 0; i < list.length; i++) {
    final p = list[i];
    if (p.isOnAt(now)) {
      return (now: p, next: i + 1 < list.length ? list[i + 1] : null);
    }
    if (p.start.isAfter(now)) return (now: null, next: p);
  }
  return (now: null, next: null);
}

/// Progreso 0–1 del programa actual.
double programProgress(ProgramInfo p, [DateTime? at]) {
  final total = p.end.difference(p.start).inMilliseconds;
  if (total <= 0) return 0;
  final done = (at ?? DateTime.now()).difference(p.start).inMilliseconds;
  return (done / total).clamp(0.0, 1.0);
}

const _accents = {
  'á': 'a',
  'à': 'a',
  'ä': 'a',
  'â': 'a',
  'ã': 'a',
  'å': 'a',
  'é': 'e',
  'è': 'e',
  'ë': 'e',
  'ê': 'e',
  'í': 'i',
  'ì': 'i',
  'ï': 'i',
  'î': 'i',
  'ó': 'o',
  'ò': 'o',
  'ö': 'o',
  'ô': 'o',
  'õ': 'o',
  'ø': 'o',
  'ú': 'u',
  'ù': 'u',
  'ü': 'u',
  'û': 'u',
  'ñ': 'n',
  'ç': 'c',
  'ß': 'ss',
  'æ': 'ae',
  'œ': 'oe',
};

String _fold(String s) {
  final b = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    b.write(_accents[ch] ?? ch);
  }
  return b.toString();
}

/// Nombre sin acentos, espacios ni símbolos, como `normKey` en
/// Android: «ESPN 2 HD» y «espn2» quedan comparables.
String normKey(String? s) {
  if (s == null || s.isEmpty) return '';
  return _fold(s).replaceAll(RegExp(r'[^a-z0-9]'), '');
}

/// Palabras normalizadas, como `normWords` en Android.
List<String> normWords(String? s) {
  if (s == null || s.isEmpty) return const [];
  return _fold(s)
      .split(RegExp(r'[^a-z0-9]+'))
      .where((w) => w.isNotEmpty)
      .toList();
}

/// «20261227193000 -0600» → instante. Sin zona se asume UTC, igual
/// que Android. Devuelve null si no se puede leer.
DateTime? xmltvTime(String? s) {
  if (s == null) return null;
  final m = RegExp(
    r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?\s*(?:([+-])(\d{2})(\d{2}))?',
  ).firstMatch(s.trim());
  if (m == null) return null;
  var t = DateTime.utc(
    int.parse(m.group(1)!),
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
    int.parse(m.group(4)!),
    int.parse(m.group(5)!),
    int.parse(m.group(6) ?? '0'),
  );
  final sign = m.group(7);
  if (sign != null) {
    final off = Duration(
      hours: int.parse(m.group(8)!),
      minutes: int.parse(m.group(9)!),
    );
    t = sign == '+' ? t.subtract(off) : t.add(off);
  }
  return t.toLocal();
}

String _unescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAllMapped(
      RegExp(r'&#(\d+);'),
      (m) => String.fromCharCode(int.tryParse(m.group(1)!) ?? 32),
    )
    .replaceAll('&amp;', '&')
    .trim();

String? _attr(String tag, String name) {
  final m = RegExp('$name="([^"]*)"').firstMatch(tag);
  return m == null ? null : _unescape(m.group(1)!);
}

/// Parsea XMLTV quedándose solo con los canales pedidos ([wantIds] =
/// tvg-id de la lista, [wantNames] = nombres normalizados) y con los
/// programas que cruzan la ventana [from]–[to]. Pura y probada; el
/// servicio la corre en un isolate con [parseXmltvBytes].
XmltvGuide parseXmltv(
  String xml, {
  required Set<String> wantIds,
  required Set<String> wantNames,
  required DateTime from,
  required DateTime to,
}) {
  final kept = <String>{};
  final names = <String, String>{};
  final channelRx = RegExp(
    r'<channel\b[^>]*\bid="([^"]*)"[^>]*>(.*?)</channel>',
    dotAll: true,
  );
  final nameRx = RegExp(r'<display-name[^>]*>([^<]*)</display-name>');
  for (final m in channelRx.allMatches(xml)) {
    final id = _unescape(m.group(1)!);
    if (id.isEmpty) continue;
    final display = nameRx
        .allMatches(m.group(2)!)
        .map((n) => _unescape(n.group(1)!))
        .where((n) => n.isNotEmpty)
        .toList();
    final wanted =
        wantIds.contains(id) ||
        display.any((n) => wantNames.contains(normKey(n)));
    if (!wanted) continue;
    kept.add(id);
    for (final n in display) {
      names[normKey(n)] = id;
    }
  }

  final programs = <String, List<ProgramInfo>>{};
  final progRx = RegExp(r'<programme\b([^>]*)>(.*?)</programme>', dotAll: true);
  final titleRx = RegExp(r'<title[^>]*>([^<]*)</title>');
  final descRx = RegExp(r'<desc[^>]*>([^<]*)</desc>');
  for (final m in progRx.allMatches(xml)) {
    final attrs = m.group(1)!;
    final ch = _attr(attrs, 'channel');
    if (ch == null || (!kept.contains(ch) && !wantIds.contains(ch))) {
      continue;
    }
    final start = xmltvTime(_attr(attrs, 'start'));
    if (start == null) continue;
    final end =
        xmltvTime(_attr(attrs, 'stop')) ?? start.add(const Duration(hours: 1));
    if (end.isBefore(from) || start.isAfter(to)) continue;
    final body = m.group(2)!;
    final title = titleRx.firstMatch(body);
    final desc = descRx.firstMatch(body);
    var descText = desc == null ? '' : _unescape(desc.group(1)!);
    if (descText.length > 220) descText = descText.substring(0, 220);
    programs
        .putIfAbsent(ch, () => [])
        .add(
          ProgramInfo(
            start: start,
            end: end,
            title: title == null ? '' : _unescape(title.group(1)!),
            desc: descText,
          ),
        );
  }
  for (final list in programs.values) {
    list.sort((a, b) => a.start.compareTo(b.start));
  }
  return XmltvGuide(programs, names);
}

/// Decodifica bytes XMLTV (`.xml` o `.gz`, se detecta por la firma
/// gzip igual que Android) y parsea. Pensada para `compute`.
XmltvGuide parseXmltvBytes(Map<String, Object?> args) {
  var bytes = args['bytes'] as List<int>;
  if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
    bytes = gzip.decode(bytes);
  }
  final xml = utf8.decode(bytes, allowMalformed: true);
  return parseXmltv(
    xml,
    wantIds: (args['ids'] as List).cast<String>().toSet(),
    wantNames: (args['names'] as List).cast<String>().toSet(),
    from: DateTime.fromMillisecondsSinceEpoch(args['from'] as int),
    to: DateTime.fromMillisecondsSinceEpoch(args['to'] as int),
  );
}

/// URL de guía de una fuente: la `epgUrl` de la configuración manda;
/// en M3U, la que declara la cabecera (`url-tvg`); en Xtream, el
/// `xmltv.php` estándar del servidor. Vacía = sin guía.
String epgUrlFor(LiveSource source, {String m3uTvgUrl = ''}) {
  if (source.epgUrl.trim().isNotEmpty) return source.epgUrl.trim();
  if (source.isM3u) return m3uTvgUrl.trim();
  if (source.isXtream) {
    final base = normServer(source.server);
    if (base.isEmpty) return '';
    final u = Uri.encodeQueryComponent(source.user);
    final p = Uri.encodeQueryComponent(source.pass);
    return '$base/xmltv.php?username=$u&password=$p';
  }
  return '';
}

/// Descarga, parsea y cachea la guía de una fuente. Nunca lanza: si
/// la guía falla, TV en vivo sigue funcionando sin programas.
class EpgService {
  EpgService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static final _memory = <String, XmltvGuide>{};
  static final _inflight = <String, Future<XmltvGuide?>>{};

  /// Cuánto dura la copia en disco antes de volver a bajar la guía.
  static const cacheTtl = Duration(hours: 6);

  Future<XmltvGuide?> guideFor(
    LiveSource source,
    List<LiveChannel> channels, {
    String m3uTvgUrl = '',
    bool force = false,
  }) {
    final url = epgUrlFor(source, m3uTvgUrl: m3uTvgUrl);
    if (url.isEmpty || channels.isEmpty) return Future.value(null);
    final key = '${source.id}|${source.fingerprint}|$url';
    if (!force) {
      final mem = _memory[key];
      if (mem != null) return Future.value(mem);
      final pending = _inflight[key];
      if (pending != null) return pending;
    }
    final future = _load(source, channels, url, force: force).then((g) {
      if (g != null) _memory[key] = g;
      _inflight.remove(key);
      return g;
    });
    _inflight[key] = future;
    return future;
  }

  Future<XmltvGuide?> _load(
    LiveSource source,
    List<LiveChannel> channels,
    String url, {
    required bool force,
  }) async {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day);
    final to = now.add(const Duration(hours: 36));
    if (!force) {
      final cached = await _loadCache(source, from, to);
      if (cached != null && !cached.isEmpty) return cached;
    }
    try {
      final r = await _client
          .get(Uri.parse(url), headers: {'User-Agent': 'ATV+ iOS'})
          .timeout(const Duration(seconds: 90));
      if (r.statusCode != 200 || r.bodyBytes.isEmpty) return null;
      final guide = await compute(parseXmltvBytes, {
        'bytes': r.bodyBytes,
        'ids': channels
            .map((c) => c.epgId)
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList(),
        'names': channels.map((c) => normKey(c.name)).toSet().toList(),
        'from': from.millisecondsSinceEpoch,
        'to': to.millisecondsSinceEpoch,
      });
      if (guide.isEmpty) return null;
      await _saveCache(source, guide);
      return guide;
    } catch (_) {
      // Guía caída o ilegible: se sigue sin programas, sin bloquear.
      return _loadCache(source, from, to, ignoreTtl: true);
    }
  }

  Future<File> _cacheFile(LiveSource source) async {
    final dir = await getApplicationSupportDirectory();
    final safe = source.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return File('${dir.path}/epg_$safe.tsv');
  }

  /// Copia compacta en el sandbox privado, mismo formato de líneas
  /// que Android (`N/K/P` separados por tabulador).
  Future<void> _saveCache(LiveSource source, XmltvGuide guide) async {
    try {
      final file = await _cacheFile(source);
      String clean(String s) => s.replaceAll('\t', ' ').replaceAll('\n', ' ');
      final b = StringBuffer()
        ..writeln(
          'H\t${source.fingerprint}\t${DateTime.now().millisecondsSinceEpoch}',
        );
      guide.names.forEach((k, id) => b.writeln('K\t${clean(id)}\t$k'));
      guide.programs.forEach((id, list) {
        for (final p in list) {
          b.writeln(
            'P\t${clean(id)}\t${p.start.millisecondsSinceEpoch}\t'
            '${p.end.millisecondsSinceEpoch}\t${clean(p.title)}\t'
            '${clean(p.desc)}',
          );
        }
      });
      await file.writeAsString(b.toString());
    } catch (_) {
      // La copia es una comodidad; sin ella se vuelve a descargar.
    }
  }

  Future<XmltvGuide?> _loadCache(
    LiveSource source,
    DateTime from,
    DateTime to, {
    bool ignoreTtl = false,
  }) async {
    try {
      final file = await _cacheFile(source);
      if (!await file.exists()) return null;
      final lines = await file.readAsLines();
      if (lines.isEmpty) return null;
      final head = lines.first.split('\t');
      if (head.length < 3 || head[0] != 'H') return null;
      if (head[1] != source.fingerprint) return null;
      final savedAt = int.tryParse(head[2]) ?? 0;
      final age = DateTime.now().millisecondsSinceEpoch - savedAt;
      if (!ignoreTtl && (age < 0 || age > cacheTtl.inMilliseconds)) {
        return null;
      }
      final programs = <String, List<ProgramInfo>>{};
      final names = <String, String>{};
      for (final line in lines.skip(1)) {
        final p = line.split('\t');
        if (p.length >= 3 && p[0] == 'K') {
          names[p[2]] = p[1];
        } else if (p.length >= 6 && p[0] == 'P') {
          final start = int.tryParse(p[2]) ?? 0;
          final end = int.tryParse(p[3]) ?? 0;
          if (end < from.millisecondsSinceEpoch ||
              start > to.millisecondsSinceEpoch) {
            continue;
          }
          programs
              .putIfAbsent(p[1], () => [])
              .add(
                ProgramInfo(
                  start: DateTime.fromMillisecondsSinceEpoch(start),
                  end: DateTime.fromMillisecondsSinceEpoch(end),
                  title: p[4],
                  desc: p[5],
                ),
              );
        }
      }
      for (final list in programs.values) {
        list.sort((a, b) => a.start.compareTo(b.start));
      }
      final guide = XmltvGuide(programs, names);
      return guide.isEmpty ? null : guide;
    } catch (_) {
      return null;
    }
  }
}

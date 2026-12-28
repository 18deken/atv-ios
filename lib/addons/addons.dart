import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Addons con el protocolo abierto de Stremio, igual que `Addons.kt`
/// en Android: un addon es un servidor con `/manifest.json` y recursos
/// `/catalog`, `/meta`, `/stream` y `/subtitles`.
///
/// En iOS se usan sobre todo las **fuentes** (`/stream`) en la ficha de
/// película/serie. Los enlaces directos se reproducen con media_kit;
/// los de torrent (infoHash/magnet) NO se descargan en el aparato
/// (sin P2P en iOS): se resuelven con TorBox si hay clave, ver
/// `torbox.dart`. La app viene vacía: los addons llegan de la cuenta
/// familiar (`cfg.addons`, solo en memoria) o se agregan a mano por
/// URL en Ajustes y viven en el almacén seguro.
class AddonResource {
  const AddonResource(this.name, this.types, this.idPrefixes);

  final String name;
  final List<String> types;
  final List<String>? idPrefixes;
}

class AddonCatalog {
  const AddonCatalog({
    required this.type,
    required this.id,
    required this.name,
    required this.required,
    required this.searchable,
  });

  final String type;
  final String id;
  final String name;
  final List<String> required;
  final bool searchable;
}

class Addon {
  const Addon({
    required this.url,
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.logo = '',
    this.types = const [],
    this.resources = const [],
    this.idPrefixes,
    this.catalogs = const [],
    this.configurationRequired = false,
    this.enabled = true,
    this.p2p = true,
    this.raw = '',
    this.fromAccount = false,
  });

  /// Dirección del manifest (`.../manifest.json`).
  final String url;
  final String id;
  final String name;
  final String version;
  final String description;
  final String logo;
  final List<String> types;
  final List<AddonResource> resources;
  final List<String>? idPrefixes;
  final List<AddonCatalog> catalogs;
  final bool configurationRequired;
  final bool enabled;

  /// El usuario permite usar sus streams por torrent (vía TorBox).
  final bool p2p;

  /// Manifest crudo, tal como lo guarda Android en `cfg.addons`.
  final String raw;

  /// true si viene de la cuenta familiar (solo lectura en iOS).
  final bool fromAccount;

  String get base => url.endsWith('/manifest.json')
      ? url.substring(0, url.length - '/manifest.json'.length)
      : url.replaceAll(RegExp(r'/+$'), '');

  bool has(String resource) => resources.any((r) => r.name == resource);

  /// ¿Responde este recurso para este tipo e id? (igual que Android)
  bool supports(String resource, String type, String id) {
    AddonResource? found;
    for (final r in resources) {
      if (r.name == resource) found = r;
    }
    if (found == null) return false;
    if (found.types.isNotEmpty && !found.types.contains(type)) return false;
    final prefixes = found.idPrefixes ?? idPrefixes;
    return prefixes == null ||
        prefixes.isEmpty ||
        prefixes.any((p) => id.startsWith(p));
  }

  String get summary {
    final parts = <String>[
      if (catalogs.isNotEmpty) 'catálogos',
      if (has('stream')) 'fuentes',
      if (has('subtitles')) 'subtítulos',
      if (has('meta')) 'fichas',
    ];
    return parts.join(', ');
  }

  Addon copyWith({bool? enabled, bool? p2p}) => Addon(
    url: url,
    id: id,
    name: name,
    version: version,
    description: description,
    logo: logo,
    types: types,
    resources: resources,
    idPrefixes: idPrefixes,
    catalogs: catalogs,
    configurationRequired: configurationRequired,
    enabled: enabled ?? this.enabled,
    p2p: p2p ?? this.p2p,
    raw: raw,
    fromAccount: fromAccount,
  );

  Map<String, dynamic> toStoredJson() => {
    'url': url,
    'manifest': raw,
    'enabled': enabled,
    'p2p': p2p,
  };
}

/// Una fuente que devolvió un addon: enlace directo o torrent.
class AddonStream {
  const AddonStream({
    required this.addonId,
    required this.addonName,
    required this.label,
    this.url = '',
    this.infoHash = '',
    this.fileIdx,
    this.filename = '',
    this.trackers = const [],
    this.headers = const {},
    this.sizeBytes = 0,
  });

  final String addonId;
  final String addonName;

  /// Nombre + título del addon, en una línea (calidad, idiomas, etc.).
  final String label;

  /// Enlace directo http(s), si lo hay.
  final String url;

  /// Hash del torrent (40 hex en minúsculas), si es fuente torrent.
  final String infoHash;
  final int? fileIdx;
  final String filename;
  final List<String> trackers;

  /// Cabeceras que pide el addon para reproducir (`proxyHeaders`).
  final Map<String, String> headers;

  /// Tamaño si el addon lo declara (`behaviorHints.videoSize`).
  final int sizeBytes;

  bool get isTorrent => infoHash.isNotEmpty;
  bool get isDirect => url.isNotEmpty;

  /// Calidad detectada en la etiqueta (4K, 1080p…), para mostrar.
  String get quality {
    final m = RegExp(
      r'\b(2160p|4K|UHD|1440p|1080p|720p|576p|480p|360p)\b',
      caseSensitive: false,
    ).firstMatch(label);
    return m?.group(1)?.toUpperCase() ?? '';
  }

  String get sizeLabel {
    if (sizeBytes >= 1 << 30) {
      return '${(sizeBytes / (1 << 30)).toStringAsFixed(1)} GB';
    }
    if (sizeBytes >= 1 << 20) return '${(sizeBytes / (1 << 20)).round()} MB';
    // Muchos addons ponen el tamaño en el título (💾 1.4 GB).
    final m = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*(GB|MB)\b',
      caseSensitive: false,
    ).firstMatch(label);
    return m == null ? '' : '${m.group(1)} ${m.group(2)!.toUpperCase()}';
  }

  String get subtitle => [
    addonName,
    if (isTorrent) 'Torrent · TorBox',
    if (quality.isNotEmpty) quality,
    if (sizeLabel.isNotEmpty) sizeLabel,
  ].join(' · ');
}

/// Qué trajo un addon, para explicarlo en la ficha (como Android).
class AddonReport {
  const AddonReport(this.addon, this.ok, this.note, {this.problem = false});

  final String addon;
  final int ok;
  final String note;
  final bool problem;
}

class AddonStreamsResult {
  const AddonStreamsResult(this.streams, this.reports);

  final List<AddonStream> streams;
  final List<AddonReport> reports;
}

class Addons {
  Addons({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Acepta `https://…/manifest.json`, `stremio://…` o sin manifest.
  static String normalize(String input) {
    var u = input.trim();
    if (u.toLowerCase().startsWith('stremio://')) {
      u = 'https://${u.substring('stremio://'.length)}';
    }
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(u)) {
      u = 'https://$u';
    }
    u = u.split('#').first;
    if (!u.split('?').first.endsWith('manifest.json')) {
      u = '${u.replaceAll(RegExp(r'/+$'), '')}/manifest.json';
    }
    return u;
  }

  static List<String> _strings(Object? raw) => raw is List
      ? raw.map((e) => e.toString()).where((s) => s.isNotEmpty).toList()
      : const [];

  /// Lee un manifest. Devuelve null si no parece un addon.
  static Addon? parseManifest(
    String url,
    String text, {
    bool enabled = true,
    bool p2p = true,
    bool fromAccount = false,
  }) {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final o = decoded;
    String s(String k) => o[k]?.toString() ?? '';
    if (s('id').isEmpty || s('name').isEmpty) return null;

    final types = _strings(o['types']);
    final resources = <AddonResource>[];
    final rawRes = o['resources'];
    if (rawRes is List) {
      for (final r in rawRes) {
        if (r is String) {
          resources.add(AddonResource(r, types, null));
        } else if (r is Map) {
          final m = r.cast<String, dynamic>();
          resources.add(
            AddonResource(
              m['name']?.toString() ?? '',
              _strings(m['types']),
              m['idPrefixes'] is List ? _strings(m['idPrefixes']) : null,
            ),
          );
        }
      }
    }

    final catalogs = <AddonCatalog>[];
    final rawCats = o['catalogs'];
    if (rawCats is List) {
      for (final c in rawCats.whereType<Map>()) {
        final m = c.cast<String, dynamic>();
        final extras = (m['extra'] is List ? m['extra'] as List : const [])
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
        final required = <String>{
          for (final e in extras)
            if (e['isRequired'] == true) e['name']?.toString() ?? '',
          ..._strings(m['extraRequired']),
        }..remove('');
        final searchable =
            extras.any((e) => e['name'] == 'search') ||
            _strings(m['extraSupported']).contains('search');
        catalogs.add(
          AddonCatalog(
            type: m['type']?.toString() ?? '',
            id: m['id']?.toString() ?? '',
            name: (m['name']?.toString() ?? '').isEmpty
                ? (m['id']?.toString() ?? '')
                : m['name'].toString(),
            required: required.toList(),
            searchable: searchable,
          ),
        );
      }
    }

    final hints = o['behaviorHints'];
    return Addon(
      url: url,
      id: s('id'),
      name: s('name'),
      version: s('version'),
      description: s('description'),
      logo: s('logo'),
      types: types,
      resources: resources,
      idPrefixes: o['idPrefixes'] is List ? _strings(o['idPrefixes']) : null,
      catalogs: catalogs,
      configurationRequired:
          hints is Map && hints['configurationRequired'] == true,
      enabled: enabled,
      p2p: p2p,
      raw: text,
      fromAccount: fromAccount,
    );
  }

  /// Addons guardados en la cuenta familiar (`cfg.addons`): cada uno
  /// trae `url`, `manifest` crudo, `enabled` y `p2p`, como Android.
  /// Solo en memoria; nunca se escriben en disco.
  static List<Addon> fromCfg(Object? rawAddons) {
    if (rawAddons is! List) return const [];
    final out = <Addon>[];
    for (final entry in rawAddons.whereType<Map>()) {
      final m = entry.cast<String, dynamic>();
      final url = m['url']?.toString() ?? '';
      final manifest = m['manifest']?.toString() ?? '';
      if (url.isEmpty || manifest.isEmpty) continue;
      final addon = parseManifest(
        url,
        manifest,
        enabled: m['enabled'] != false,
        p2p: m['p2p'] != false,
        fromAccount: true,
      );
      if (addon != null) out.add(addon);
    }
    return out;
  }

  /// Descarga y valida el manifest de un addon agregado a mano.
  Future<Addon> install(String input) async {
    final url = normalize(input);
    final r = await _client
        .get(Uri.parse(url))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) {
      throw AddonError('No se pudo descargar el addon (HTTP ${r.statusCode}).');
    }
    final addon = parseManifest(url, utf8.decode(r.bodyBytes));
    if (addon == null) {
      throw const AddonError(
        'Eso no parece un addon (no hay manifest válido).',
      );
    }
    return addon;
  }

  static String streamUrl(Addon addon, String type, String id) =>
      '${addon.base}/stream/$type/${Uri.encodeComponent(id)}.json';

  /// Ids con los que se pregunta a los addons, como Android: IMDb
  /// (`tt…`) y TMDB (`tmdb:…`); en episodios, `tt…:T:E`.
  static List<String> movieIds(int tmdbId, String? imdb) => [
    if (imdb != null && imdb.isNotEmpty) imdb,
    if (tmdbId > 0) 'tmdb:$tmdbId',
  ];

  static List<String> episodeIds(
    int tmdbId,
    String? imdb,
    int season,
    int episode,
  ) => [
    if (imdb != null && imdb.isNotEmpty) '$imdb:$season:$episode',
    if (tmdbId > 0) 'tmdb:$tmdbId:$season:$episode',
  ];

  /// InfoHash de un magnet, o '' si no es magnet válido.
  static String magnetHash(String url) {
    final m = RegExp(r'magnet:\?[^#]*xt=urn:btih:([0-9a-fA-F]{40})')
        .firstMatch(url.trim());
    return m?.group(1)?.toLowerCase() ?? '';
  }

  static bool isMagnet(String s) =>
      s.trim().toLowerCase().startsWith('magnet:?');

  /// Lee la respuesta `/stream`: enlaces directos y torrents
  /// (infoHash o magnet). Los enlaces externos se descartan, como
  /// Android. El orden es el que trae el addon.
  static List<AddonStream> parseStreams(
    Map<String, dynamic> json,
    Addon addon,
  ) {
    final raw = json['streams'];
    if (raw is! List) return const [];
    final out = <AddonStream>[];
    for (final entry in raw.whereType<Map>()) {
      final s = entry.cast<String, dynamic>();
      String str(String k) => s[k]?.toString() ?? '';
      final label =
          [
                str('name'),
                str('title').isNotEmpty ? str('title') : str('description'),
              ]
              .where((e) => e.isNotEmpty)
              .join(' · ')
              .replaceAll(RegExp(r'\s*\n\s*'), ' · ');
      final hints = s['behaviorHints'] is Map
          ? (s['behaviorHints'] as Map).cast<String, dynamic>()
          : const <String, dynamic>{};
      final filename = hints['filename']?.toString() ?? '';
      final size = hints['videoSize'] is num
          ? (hints['videoSize'] as num).toInt()
          : 0;

      var hash = str('infoHash').toLowerCase();
      if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(hash)) hash = '';
      final url = str('url');
      if (hash.isEmpty && isMagnet(url)) hash = magnetHash(url);

      if (hash.isNotEmpty && (url.isEmpty || isMagnet(url))) {
        if (!addon.p2p) continue;
        final trackers = _strings(s['sources'])
            .where((e) => e.startsWith('tracker:'))
            .map((e) => e.substring('tracker:'.length))
            .toList();
        out.add(
          AddonStream(
            addonId: addon.id,
            addonName: addon.name,
            label: label.isEmpty ? addon.name : label,
            infoHash: hash,
            fileIdx: s['fileIdx'] is num && (s['fileIdx'] as num) >= 0
                ? (s['fileIdx'] as num).toInt()
                : null,
            filename: filename,
            trackers: trackers,
            sizeBytes: size,
          ),
        );
        continue;
      }
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
        continue;
      }
      final headers = <String, String>{};
      final proxy = hints['proxyHeaders'];
      if (proxy is Map && proxy['request'] is Map) {
        (proxy['request'] as Map).forEach((k, v) {
          headers[k.toString()] = v.toString();
        });
      }
      out.add(
        AddonStream(
          addonId: addon.id,
          addonName: addon.name,
          label: label.isEmpty ? addon.name : label,
          url: url,
          filename: filename,
          headers: headers,
          sizeBytes: size,
        ),
      );
    }
    return out;
  }

  /// Consulta todos los addons activos en paralelo, cada uno con el
  /// primer id que acepta y 20 s para responder (como Android). Un
  /// addon caído no bloquea a los demás: queda en el reporte.
  Future<AddonStreamsResult> streamsFor(
    List<Addon> addons,
    String type,
    List<String> ids,
  ) async {
    final withStream = addons.where((a) => a.enabled && a.has('stream'));
    final queries = <(Addon, String)>[];
    final reports = <AddonReport>[];
    for (final addon in withStream) {
      String? chosen;
      for (final id in ids) {
        if (addon.supports('stream', type, id)) {
          chosen = id;
          break;
        }
      }
      if (chosen == null) {
        final r = addon.resources.where((e) => e.name == 'stream').firstOrNull;
        reports.add(
          AddonReport(
            addon.name,
            0,
            r != null && r.types.isNotEmpty && !r.types.contains(type)
                ? 'no maneja ${type == 'series' ? 'series' : 'películas'}'
                : 'pide ids que ATV+ no tiene',
            problem: true,
          ),
        );
      } else {
        queries.add((addon, chosen));
      }
    }

    final results = await Future.wait(
      queries.map((q) => _queryOne(q.$1, type, q.$2)),
    );
    final streams = <AddonStream>[];
    for (final (found, report) in results) {
      streams.addAll(found);
      reports.add(report);
    }
    return AddonStreamsResult(streams, reports);
  }

  Future<(List<AddonStream>, AddonReport)> _queryOne(
    Addon addon,
    String type,
    String id,
  ) async {
    try {
      final r = await _client
          .get(Uri.parse(streamUrl(addon, type, id)))
          .timeout(const Duration(seconds: 20));
      if (r.statusCode == 404) {
        return (
          const <AddonStream>[],
          AddonReport(addon.name, 0, 'no tiene este título'),
        );
      }
      if (r.statusCode != 200) {
        return (
          const <AddonStream>[],
          AddonReport(
            addon.name,
            0,
            'respondió con error ${r.statusCode}',
            problem: true,
          ),
        );
      }
      final decoded = jsonDecode(utf8.decode(r.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        return (
          const <AddonStream>[],
          AddonReport(addon.name, 0, 'respuesta no válida', problem: true),
        );
      }
      final total = decoded['streams'] is List
          ? (decoded['streams'] as List).length
          : 0;
      final found = parseStreams(decoded, addon);
      final skipped = total - found.length;
      final note = [
        if (found.isNotEmpty)
          '${found.length} ${found.length == 1 ? 'enlace' : 'enlaces'}',
        if (skipped > 0) '$skipped no utilizables en iOS',
        if (total == 0) 'no tiene este título',
      ].join(' · ');
      return (
        found,
        AddonReport(
          addon.name,
          found.length,
          note,
          problem: found.isEmpty && total > 0,
        ),
      );
    } on TimeoutException {
      return (
        const <AddonStream>[],
        AddonReport(addon.name, 0, 'no respondió en 20 s', problem: true),
      );
    } catch (_) {
      return (
        const <AddonStream>[],
        AddonReport(addon.name, 0, 'no se pudo conectar', problem: true),
      );
    }
  }
}

class AddonError implements Exception {
  const AddonError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Addons manuales y clave de TorBox pegada a mano: almacén seguro.
/// Los de la cuenta familiar no se guardan aquí (solo en memoria).
class AddonStore {
  AddonStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _addonsKey = 'atv.addons.manual';
  static const _torboxKeyKey = 'atv.addons.torboxKeyLocal';

  Future<List<Addon>> loadManualAddons() async {
    final raw = await _storage.read(key: _addonsKey);
    if (raw == null) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return Addons.fromCfg(decoded);
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveManualAddons(List<Addon> addons) {
    return _storage.write(
      key: _addonsKey,
      value: jsonEncode(addons.map((a) => a.toStoredJson()).toList()),
    );
  }

  Future<String> loadLocalTorboxKey() async =>
      (await _storage.read(key: _torboxKeyKey)) ?? '';

  Future<void> saveLocalTorboxKey(String key) {
    if (key.trim().isEmpty) return _storage.delete(key: _torboxKeyKey);
    return _storage.write(key: _torboxKeyKey, value: key.trim());
  }
}

/// Addons efectivos: los de la cuenta primero (en su orden, como
/// Android) y los manuales que no repitan id ni URL.
List<Addon> effectiveAddons(List<Addon> account, List<Addon> manual) {
  final seen = <String>{};
  final out = <Addon>[];
  for (final addon in [...account, ...manual]) {
    if (seen.add('${addon.id}|${addon.url}')) out.add(addon);
  }
  return out;
}

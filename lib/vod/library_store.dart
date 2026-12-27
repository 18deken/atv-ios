import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../live/models.dart';
import 'models.dart';

/// Biblioteca local por perfil (Fase 3): Mi lista, progreso/Seguir
/// viendo y vistos, más la copia en disco de catálogos por fuente.
///
/// Lo que ya trae la cuenta familiar (historial, Mi lista, vistos de
/// Android) se **lee** para mostrarlo, pero en esta fase todavía no se
/// escribe de vuelta al sync: el merge de documentos es delicado y un
/// error podría corromper datos de toda la familia. Lo nuevo que se
/// haga en este aparato vive en el almacén seguro local y se junta con
/// lo sincronizado al mostrar Seguir viendo. Documentado en el README.
class ProfileLibrary {
  ProfileLibrary({
    List<VodItem>? myList,
    List<ProgressEntry>? progress,
    Map<String, int>? seen,
  }) : myList = myList ?? [],
       progress = progress ?? [],
       seen = seen ?? {};

  /// Mi lista local (copias de títulos, lo más nuevo primero).
  final List<VodItem> myList;

  /// Progreso local, lo más reciente primero.
  final List<ProgressEntry> progress;

  /// Visto a mano: clave de historial → fecha (ms).
  final Map<String, int> seen;

  static const maxProgress = 100;

  bool inMyList(VodItem item) => myList.any((e) => e.favKey == item.favKey);

  /// Agrega o quita de Mi lista. Devuelve true si quedó agregada.
  bool toggleMyList(VodItem item) {
    final i = myList.indexWhere((e) => e.favKey == item.favKey);
    if (i >= 0) {
      myList.removeAt(i);
      return false;
    }
    myList.insert(0, item);
    return true;
  }

  ProgressEntry? progressFor(String histKey) {
    for (final e in progress) {
      if (e.key == histKey) return e;
    }
    return null;
  }

  void saveProgress(ProgressEntry entry) {
    progress.removeWhere((e) => e.key == entry.key);
    progress.insert(0, entry);
    if (progress.length > maxProgress) {
      progress.removeRange(maxProgress, progress.length);
    }
  }

  bool isSeen(String histKey) => (seen[histKey] ?? 0) > 0;

  void setSeen(String histKey, bool value) {
    seen[histKey] = value
        ? DateTime.now().millisecondsSinceEpoch
        : -DateTime.now().millisecondsSinceEpoch;
  }

  Map<String, dynamic> toJson() => {
    'myList': myList.map((e) => e.toJson()).toList(),
    'progress': progress.map((e) => e.toJson()).toList(),
    'seen': seen,
  };

  factory ProfileLibrary.fromJson(Map<String, dynamic> json) {
    List<T> readList<T>(String k, T Function(Map<String, dynamic>) from) {
      final raw = json[k];
      if (raw is! List) return [];
      return raw.whereType<Map<String, dynamic>>().map(from).toList();
    }

    final rawSeen = json['seen'];
    return ProfileLibrary(
      myList: readList('myList', VodItem.fromJson),
      progress: readList('progress', ProgressEntry.fromJson),
      seen: rawSeen is Map
          ? rawSeen.map(
              (k, v) => MapEntry(k.toString(), v is num ? v.toInt() : 0),
            )
          : {},
    );
  }
}

/// Datos de un perfil leídos del documento sincronizado `p.<perfil>`
/// (solo lectura, en memoria).
class SyncedLibrary {
  const SyncedLibrary({
    this.history = const [],
    this.myList = const [],
    this.seen = const {},
    this.hidden = const {},
  });

  final List<ProgressEntry> history;

  /// Mi lista de Android (`fav`): claves `movie:<tmdb>` / `tv:<tmdb>`
  /// con datos para mostrar. Se lee de forma defensiva porque el
  /// formato del valor puede variar entre versiones.
  final List<VodItem> myList;
  final Map<String, int> seen;
  final Map<String, int> hidden;

  factory SyncedLibrary.fromProfileDoc(Map<String, dynamic> doc) {
    final rawHist = doc['hist'];
    final history = rawHist is List
        ? rawHist
              .whereType<Map<String, dynamic>>()
              .map(ProgressEntry.fromSyncedHist)
              .where((e) => e.key.isNotEmpty)
              .toList()
        : <ProgressEntry>[];

    Map<String, int> readMap(String k) {
      final raw = doc[k];
      if (raw is! Map) return {};
      return raw.map(
        (key, v) => MapEntry(key.toString(), v is num ? v.toInt() : 0),
      );
    }

    final myList = <VodItem>[];
    final rawFav = doc['fav'];
    if (rawFav is Map) {
      for (final entry in rawFav.entries) {
        final favKey = entry.key.toString();
        if (!favKey.startsWith('movie:') && !favKey.startsWith('tv:')) {
          continue; // canales en vivo favoritos: otra pestaña
        }
        final value = entry.value;
        if (value is! Map) continue;
        final v = value.cast<String, dynamic>();
        String s(String k) => v[k]?.toString() ?? '';
        final title = s('title').isNotEmpty ? s('title') : s('name');
        if (title.isEmpty) continue;
        var poster = s('po');
        if (poster.isEmpty) poster = s('poster');
        if (poster.isEmpty) poster = s('logo');
        if (poster.startsWith('/')) {
          poster = 'https://image.tmdb.org/t/p/w500$poster';
        }
        final tmdbId =
            int.tryParse(favKey.split(':').last) ??
            (v['id'] is num ? (v['id'] as num).toInt() : 0);
        myList.add(
          VodItem(
            id: 'fav-$favKey',
            name: title,
            kind: favKey.startsWith('tv:') ? VodKind.series : VodKind.movie,
            sourceId: s('src'),
            url: s('url'),
            poster: poster,
            tmdbId: tmdbId,
          ),
        );
      }
    }

    return SyncedLibrary(
      history: history,
      myList: myList,
      seen: readMap('seen'),
      hidden: readMap('hide'),
    );
  }
}

/// Almacén local de la Fase 3.
class VodStore {
  VodStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static String _libKey(String profileId) => 'atv.vod.lib.$profileId';
  static const _tmdbKeyKey = 'atv.vod.tmdbKeyLocal';

  Future<ProfileLibrary> loadLibrary(String profileId) async {
    final raw = await _storage.read(key: _libKey(profileId));
    if (raw == null) return ProfileLibrary();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return ProfileLibrary.fromJson(decoded);
      }
    } catch (_) {
      // Copia dañada: se empieza de cero, sin tumbar la app.
    }
    return ProfileLibrary();
  }

  Future<void> saveLibrary(String profileId, ProfileLibrary lib) {
    return _storage.write(
      key: _libKey(profileId),
      value: jsonEncode(lib.toJson()),
    );
  }

  /// Clave TMDB pegada a mano en Ajustes (si la cuenta no trae una).
  Future<String> loadLocalTmdbKey() async =>
      (await _storage.read(key: _tmdbKeyKey)) ?? '';

  Future<void> saveLocalTmdbKey(String key) {
    if (key.trim().isEmpty) return _storage.delete(key: _tmdbKeyKey);
    return _storage.write(key: _tmdbKeyKey, value: key.trim());
  }

  // ---- copia de catálogo por fuente (sandbox privado de la app) ----

  static const cacheTtl = Duration(hours: 12);

  Future<File> _cacheFile(String sourceId, VodKind kind) async {
    final dir = await getApplicationSupportDirectory();
    final safe = sourceId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return File('${dir.path}/vod_${kind.name}_$safe.json');
  }

  Future<List<VodItem>?> loadCachedCatalog(
    LiveSource source,
    VodKind kind,
  ) async {
    try {
      final file = await _cacheFile(source.id, kind);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['fingerprint'] != source.fingerprint) return null;
      final savedAt = decoded['savedAt'];
      if (savedAt is! num) return null;
      final age = DateTime.now().millisecondsSinceEpoch - savedAt.toInt();
      if (age < 0 || age > cacheTtl.inMilliseconds) return null;
      final raw = decoded['items'];
      if (raw is! List) return null;
      final items = raw
          .whereType<Map<String, dynamic>>()
          .map(VodItem.fromJson)
          .toList();
      return items.isEmpty ? null : items;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedCatalog(
    LiveSource source,
    VodKind kind,
    List<VodItem> items,
  ) async {
    try {
      final file = await _cacheFile(source.id, kind);
      await file.writeAsString(
        jsonEncode({
          'fingerprint': source.fingerprint,
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'items': items.map((e) => e.toJson()).toList(),
        }),
      );
    } catch (_) {
      // La copia es una comodidad; si no se puede guardar, el catálogo
      // se vuelve a descargar la próxima vez.
    }
  }
}

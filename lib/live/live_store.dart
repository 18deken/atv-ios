import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Favoritos y recientes de TV en vivo, por perfil.
///
/// En esta fase viven solo en este aparato (almacén seguro del sistema):
/// todavía no se escriben de vuelta a la cuenta familiar, porque el
/// formato de favoritos sincronizado de Android usa claves de canal
/// unificado que aquí aún no se reproducen. Se documenta en el README.
class FavRecents {
  FavRecents({List<LiveChannel>? favorites, List<LiveChannel>? recents})
    : favorites = favorites ?? [],
      recents = recents ?? [];

  final List<LiveChannel> favorites;
  final List<LiveChannel> recents;

  static const maxRecents = 30;

  bool isFavorite(LiveChannel ch) => favorites.any((c) => c.key == ch.key);

  /// Agrega o quita el favorito. Devuelve true si quedó como favorito.
  bool toggleFavorite(LiveChannel ch) {
    final i = favorites.indexWhere((c) => c.key == ch.key);
    if (i >= 0) {
      favorites.removeAt(i);
      return false;
    }
    favorites.insert(0, ch);
    return true;
  }

  void addRecent(LiveChannel ch) {
    recents.removeWhere((c) => c.key == ch.key);
    recents.insert(0, ch);
    if (recents.length > maxRecents) {
      recents.removeRange(maxRecents, recents.length);
    }
  }

  Map<String, dynamic> toJson() => {
    'favorites': favorites.map((c) => c.toJson()).toList(),
    'recents': recents.map((c) => c.toJson()).toList(),
  };

  factory FavRecents.fromJson(Map<String, dynamic> json) {
    List<LiveChannel> read(String k) {
      final raw = json[k];
      if (raw is! List) return [];
      return raw
          .whereType<Map<String, dynamic>>()
          .map(LiveChannel.fromJson)
          .where((c) => c.name.isNotEmpty && c.url.isNotEmpty)
          .toList();
    }

    return FavRecents(favorites: read('favorites'), recents: read('recents'));
  }
}

/// Almacén local de la Fase 2: listas manuales (sin cuenta),
/// favoritos/recientes por perfil y copia de canales por fuente.
class LiveStore {
  LiveStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _manualKey = 'atv.live.manualSources';
  static String _favKey(String profileId) => 'atv.live.fav.$profileId';

  Future<List<LiveSource>> loadManualSources() async {
    final raw = await _storage.read(key: _manualKey);
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      return list
          .whereType<Map<String, dynamic>>()
          .map(LiveSource.fromStoredJson)
          .where((s) => s.id.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> saveManualSources(List<LiveSource> sources) {
    return _storage.write(
      key: _manualKey,
      value: jsonEncode(sources.map((s) => s.toJson()).toList()),
    );
  }

  Future<FavRecents> loadFavRecents(String profileId) async {
    final raw = await _storage.read(key: _favKey(profileId));
    if (raw == null) return FavRecents();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return FavRecents.fromJson(decoded);
      }
    } catch (_) {
      // Copia dañada: se empieza de cero, sin tumbar la app.
    }
    return FavRecents();
  }

  Future<void> saveFavRecents(String profileId, FavRecents data) {
    return _storage.write(
      key: _favKey(profileId),
      value: jsonEncode(data.toJson()),
    );
  }

  // ---- copia de canales por fuente (sandbox privado de la app) ----

  /// Cuánto dura la copia antes de volver a descargar la lista.
  static const cacheTtl = Duration(hours: 12);

  Future<File> _cacheFile(String sourceId) async {
    final dir = await getApplicationSupportDirectory();
    final safe = sourceId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return File('${dir.path}/live_$safe.json');
  }

  /// Canales guardados de una fuente (y la URL de guía M3U), o null
  /// si no hay copia vigente o la configuración de la fuente cambió.
  Future<({List<LiveChannel> channels, String tvgUrl})?> loadCachedLive(
    LiveSource source,
  ) async {
    try {
      final file = await _cacheFile(source.id);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['fingerprint'] != source.fingerprint) return null;
      final savedAt = decoded['savedAt'];
      if (savedAt is! num) return null;
      final age = DateTime.now().millisecondsSinceEpoch - savedAt.toInt();
      if (age < 0 || age > cacheTtl.inMilliseconds) return null;
      final raw = decoded['channels'];
      if (raw is! List) return null;
      final channels = raw
          .whereType<Map<String, dynamic>>()
          .map(LiveChannel.fromJson)
          .toList();
      if (channels.isEmpty) return null;
      return (channels: channels, tvgUrl: decoded['tvgUrl']?.toString() ?? '');
    } catch (_) {
      return null;
    }
  }

  Future<void> saveCachedLive(
    LiveSource source,
    List<LiveChannel> channels, {
    String tvgUrl = '',
  }) async {
    try {
      final file = await _cacheFile(source.id);
      await file.writeAsString(
        jsonEncode({
          'fingerprint': source.fingerprint,
          'savedAt': DateTime.now().millisecondsSinceEpoch,
          'tvgUrl': tvgUrl,
          'channels': channels.map((c) => c.toJson()).toList(),
        }),
      );
    } catch (_) {
      // La copia es una comodidad; si no se puede guardar, la lista
      // se vuelve a descargar la próxima vez.
    }
  }
}

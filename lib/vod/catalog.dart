import 'dart:async';

import '../live/m3u.dart';
import '../live/models.dart';
import '../live/xtream.dart';
import 'library_store.dart';
import 'models.dart';

/// Catálogo de películas o series de una fuente, con copia en memoria
/// (compartida entre Inicio, Películas y Series) y en disco por 12 h,
/// igual que los canales de la Fase 2.
class VodCatalog {
  VodCatalog._();

  static final _memory = <String, List<VodItem>>{};
  static final _inflight = <String, Future<List<VodItem>>>{};

  static String _key(LiveSource source, VodKind kind) =>
      '${source.id}|${kind.name}|${source.fingerprint}';

  /// ¿El catálogo viene de la copia guardada? (para avisar en pantalla)
  static bool isCached(LiveSource source, VodKind kind) =>
      _memory.containsKey(_key(source, kind));

  static Future<List<VodItem>> load(
    LiveSource source,
    VodKind kind, {
    bool force = false,
    VodStore? store,
  }) {
    final key = _key(source, kind);
    if (!force) {
      final mem = _memory[key];
      if (mem != null) return Future.value(mem);
      final pending = _inflight[key];
      if (pending != null) return pending;
    }
    final future = _load(source, kind, force: force, store: store ?? VodStore())
        .then((items) {
          _memory[key] = items;
          _inflight.remove(key);
          return items;
        })
        .catchError((Object e) {
          _inflight.remove(key);
          throw e;
        });
    _inflight[key] = future;
    return future;
  }

  static Future<List<VodItem>> _load(
    LiveSource source,
    VodKind kind, {
    required bool force,
    required VodStore store,
  }) async {
    if (!force) {
      final cached = await store.loadCachedCatalog(source, kind);
      if (cached != null) return cached;
    }
    final List<VodItem> items;
    if (source.isXtream) {
      final client = XtreamClient(source);
      items = kind == VodKind.movie
          ? await client.movies()
          : await client.seriesList();
    } else {
      final catalog = parseM3uCatalog(
        await fetchM3uText(source.url),
        source.id,
      );
      items = kind == VodKind.movie ? catalog.movies : catalog.series;
    }
    unawaited(store.saveCachedCatalog(source, kind, items));
    return items;
  }

  /// Recientes de un catálogo: por fecha agregada si la lista la trae;
  /// si no, el orden de la lista (muchas ponen lo nuevo al final, así
  /// que se invierte).
  static List<VodItem> recent(List<VodItem> items, {int limit = 20}) {
    final withDate = items.where((e) => e.added > 0).toList();
    if (withDate.length >= limit ~/ 2) {
      withDate.sort((a, b) => b.added.compareTo(a.added));
      return withDate.take(limit).toList();
    }
    return items.reversed.take(limit).toList();
  }
}

import 'dart:async';

import 'live_store.dart';
import 'm3u.dart';
import 'models.dart';
import 'xtream.dart';

/// Canales en vivo de una fuente, con copia en memoria (compartida
/// entre En vivo y Deportes) y en disco por 12 h. Trae también la
/// URL de guía que declara la lista M3U (`url-tvg`), que la copia de
/// canales guarda para no perderla entre arranques.
class LiveCatalog {
  LiveCatalog._();

  static final _memory =
      <String, ({List<LiveChannel> channels, String tvgUrl, bool fromCache})>{};
  static final _inflight =
      <
        String,
        Future<({List<LiveChannel> channels, String tvgUrl, bool fromCache})>
      >{};

  static String _key(LiveSource source) => '${source.id}|${source.fingerprint}';

  static Future<({List<LiveChannel> channels, String tvgUrl, bool fromCache})>
  load(LiveSource source, {bool force = false, LiveStore? store}) {
    final key = _key(source);
    if (!force) {
      final mem = _memory[key];
      if (mem != null) return Future.value(mem);
      final pending = _inflight[key];
      if (pending != null) return pending;
    }
    final future = _load(source, force: force, store: store ?? LiveStore())
        .then((r) {
          _memory[key] = r;
          _inflight.remove(key);
          return r;
        })
        .catchError((Object e) {
          _inflight.remove(key);
          throw e;
        });
    _inflight[key] = future;
    return future;
  }

  static Future<({List<LiveChannel> channels, String tvgUrl, bool fromCache})>
  _load(
    LiveSource source, {
    required bool force,
    required LiveStore store,
  }) async {
    if (!force) {
      final cached = await store.loadCachedLive(source);
      if (cached != null) {
        return (
          channels: cached.channels,
          tvgUrl: cached.tvgUrl,
          fromCache: true,
        );
      }
    }
    final List<LiveChannel> channels;
    var tvgUrl = '';
    if (source.isXtream) {
      channels = await XtreamClient(source).liveChannels();
    } else {
      final result = parseM3u(await fetchM3uText(source.url), source.id);
      channels = result.channels;
      tvgUrl = result.tvgUrl;
    }
    unawaited(store.saveCachedLive(source, channels, tvgUrl: tvgUrl));
    return (channels: channels, tvgUrl: tvgUrl, fromCache: false);
  }
}

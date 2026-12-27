import '../vod/models.dart';
import 'models.dart';

/// Resultado de leer una lista M3U: canales en vivo y la URL de guía
/// XMLTV que declare la cabecera (`url-tvg` / `x-tvg-url`), si trae.
class M3uResult {
  const M3uResult(this.channels, this.tvgUrl);

  final List<LiveChannel> channels;
  final String tvgUrl;
}

/// Lista M3U completa: en vivo, películas y series (episodios ya
/// agrupados por título, como hace Android con su biblioteca).
class M3uCatalog {
  const M3uCatalog({
    required this.channels,
    required this.movies,
    required this.series,
    required this.tvgUrl,
  });

  final List<LiveChannel> channels;
  final List<VodItem> movies;
  final List<VodItem> series;
  final String tvgUrl;
}

final _attrRx = RegExp(r'([A-Za-z0-9_-]+)="([^"]*)"');
final _tvgRx = RegExp(r'(?:url-tvg|x-tvg-url)="([^"]+)"', caseSensitive: false);

/// Lee una lista M3U igual que ATV+ para Android (`parseM3uLines`):
/// atributos `tvg-logo`, `group-title`, `tvg-id`, `tvg-name`; el nombre
/// va tras la primera coma fuera de comillas; sin grupo queda en
/// «Sin categoría». Cada elemento se clasifica con [guessKind]
/// (equivalente a `guessType`): en vivo, película o serie.
M3uCatalog parseM3uCatalog(String text, String sourceId) {
  final channels = <LiveChannel>[];
  final movies = <VodItem>[];
  final episodeItems = <VodItem>[];
  var n = 0;
  String? info;
  var tvg = '';
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final lower = line.toLowerCase();
    if (lower.startsWith('#extm3u')) {
      final m = _tvgRx.firstMatch(line);
      if (m != null) tvg = m.group(1)!.split(',').first.trim();
      continue;
    }
    if (lower.startsWith('#extinf')) {
      info = line;
      continue;
    }
    if (line.startsWith('#')) continue;

    final attrs = <String, String>{};
    var name = '';
    if (info != null) {
      for (final m in _attrRx.allMatches(info)) {
        attrs[m.group(1)!.toLowerCase()] = m.group(2)!;
      }
      var inQuotes = false;
      for (var j = 0; j < info.length; j++) {
        final ch = info[j];
        if (ch == '"') {
          inQuotes = !inQuotes;
        } else if (ch == ',' && !inQuotes) {
          name = info.substring(j + 1).trim();
          break;
        }
      }
    }
    if (name.isEmpty) {
      name = attrs['tvg-name'] ?? line.split('/').last.split('?').first;
    }
    final rawGroup = attrs['group-title']?.trim() ?? '';
    final group = rawGroup.isEmpty ? 'Sin categoría' : rawGroup;
    final id = 'c$n';
    n++;
    info = null;
    final kind = guessKind(group, line, attrs['tvg-type'] ?? '');
    switch (kind) {
      case M3uKind.live:
        channels.add(
          LiveChannel(
            id: id,
            name: name,
            url: line,
            logo: attrs['tvg-logo'] ?? '',
            group: group,
            sourceId: sourceId,
            epgId: attrs['tvg-id'] ?? '',
          ),
        );
      case M3uKind.movie:
        movies.add(
          VodItem(
            id: id,
            name: name,
            kind: VodKind.movie,
            sourceId: sourceId,
            url: line,
            poster: attrs['tvg-logo'] ?? '',
            group: group,
          ),
        );
      case M3uKind.series:
        episodeItems.add(
          VodItem(
            id: id,
            name: name,
            kind: VodKind.series,
            sourceId: sourceId,
            url: line,
            poster: attrs['tvg-logo'] ?? '',
            group: group,
          ),
        );
    }
  }
  return M3uCatalog(
    channels: channels,
    movies: movies,
    series: groupSeriesEpisodes(episodeItems),
    tvgUrl: tvg,
  );
}

/// Agrupa episodios M3U en series por clave de título (como la
/// biblioteca de Android: una tarjeta por serie). Sin SxxExx en el
/// nombre, el episodio queda como T1 con número según su orden.
List<VodItem> groupSeriesEpisodes(List<VodItem> episodeItems) {
  final byKey = <String, List<VodItem>>{};
  final order = <String>[];
  for (final item in episodeItems) {
    final key = item.parsed.key.isEmpty ? item.id : item.parsed.key;
    if (!byKey.containsKey(key)) order.add(key);
    byKey.putIfAbsent(key, () => []).add(item);
  }
  final out = <VodItem>[];
  for (final key in order) {
    final items = byKey[key]!;
    final first = items.first;
    final episodes = <Episode>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final parsed = item.parsed;
      episodes.add(
        Episode(
          id: item.id,
          title: item.name,
          url: item.url,
          season: parsed.season ?? 1,
          number: parsed.episode ?? (i + 1),
          poster: item.poster,
        ),
      );
    }
    episodes.sort((a, b) {
      final bySeason = a.season.compareTo(b.season);
      return bySeason != 0 ? bySeason : a.number.compareTo(b.number);
    });
    out.add(
      VodItem(
        id: first.id,
        name: first.parsed.title.isEmpty ? first.name : first.parsed.title,
        kind: VodKind.series,
        sourceId: first.sourceId,
        poster: items
            .map((e) => e.poster)
            .firstWhere((p) => p.isNotEmpty, orElse: () => ''),
        group: first.group,
        episodes: episodes,
      ),
    );
  }
  return out;
}

/// Solo los canales en vivo (Fase 2).
M3uResult parseM3u(String text, String sourceId) {
  final catalog = parseM3uCatalog(text, sourceId);
  return M3uResult(catalog.channels, catalog.tvgUrl);
}

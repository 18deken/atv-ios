/// Modelos de películas y series (Fase 3).
///
/// Sigue las convenciones de ATV+ para Android: ids `m<stream_id>` para
/// películas Xtream, `s<series_id>` para series Xtream, `e<id>` para
/// episodios y `c<n>` para elementos M3U; clave de historial
/// `movie:<clave>` / `series:<clave>[:<temporada>x<episodio>]`, igual que
/// `Library.histKey` en Android, para poder leer el historial ya
/// sincronizado de la cuenta familiar.
enum VodKind { movie, series }

extension VodKindX on VodKind {
  String get label => this == VodKind.movie ? 'Películas' : 'Series';
  String get tmdbKind => this == VodKind.movie ? 'movie' : 'tv';
}

/// Título interpretado a partir del nombre que trae la lista
/// (equivalente a `parseTitle` de Android).
class ParsedTitle {
  const ParsedTitle({
    required this.title,
    this.year,
    this.season,
    this.episode,
    required this.key,
  });

  final String title;
  final int? year;
  final int? season;
  final int? episode;

  /// Clave normalizada para agrupar/comparar (sin acentos ni signos).
  final String key;
}

const _diacritics = {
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
  'ú': 'u',
  'ù': 'u',
  'ü': 'u',
  'û': 'u',
  'ñ': 'n',
  'ç': 'c',
  'ý': 'y',
  'ÿ': 'y',
};

/// Minúsculas, sin acentos ni signos (equivalente a `normKey`).
String normKey(String? s) {
  if (s == null || s.isEmpty) return '';
  final buf = StringBuffer();
  for (final ch in s.toLowerCase().split('')) {
    final plain = _diacritics[ch] ?? ch;
    if (RegExp(r'[a-z0-9]').hasMatch(plain)) buf.write(plain);
  }
  return buf.toString();
}

/// Como [normKey], pero si el título no tiene letras latinas usa sus
/// propias letras con «~» adelante, para no confundir títulos entre sí
/// (equivalente a `titleKey` de Android).
String titleKey(String? s) {
  final k = normKey(s);
  if (k.isNotEmpty || s == null || s.trim().isEmpty) return k;
  final u = s.toLowerCase().replaceAll(
    RegExp(r'[^\p{L}\p{N}]', unicode: true),
    '',
  );
  return u.isEmpty ? '' : '~$u';
}

final _rxEp = RegExp(r'\bS(\d{1,2})\s*E(\d{1,3})\b', caseSensitive: false);
final _rxEp2 = RegExp(r'\b(\d{1,2})x(\d{1,3})\b');
final _rxYear = RegExp(r'(^|[^\d])(19\d{2}|20\d{2})(?!\d)');
final _rxPre = RegExp(r'^\s*[A-Z]{2,4}\s*[|:]\s*');
final _rxBr = RegExp(r'[\[({][^\])}]*[\])}]');
final _rxQ = RegExp(
  r'\b(4K|UHD|FHD|HD|SD|HEVC|H\.?26[45]|1080p|720p|480p|LAT|LATINO|CAST|SUB|SUBT|DUAL|VOSE|MULTI)\b',
  caseSensitive: false,
);
final _rxSea = RegExp(
  r'\b(T|Temp\.?|Temporada|Season)\s*\d{1,2}\b',
  caseSensitive: false,
);

ParsedTitle parseTitle(String raw) {
  var s = raw;
  int? season;
  int? episode;
  final m = _rxEp.firstMatch(s) ?? _rxEp2.firstMatch(s);
  if (m != null) {
    season = int.parse(m.group(1)!);
    episode = int.parse(m.group(2)!);
    if (m.start > 0) s = s.substring(0, m.start);
  }
  final years = _rxYear.allMatches(s).toList();
  final year = years.isEmpty ? null : int.parse(years.last.group(2)!);
  s = s.replaceFirst(_rxPre, '').replaceAll(_rxBr, ' ');
  if (year != null) s = s.split(year.toString()).join(' ');
  s = s
      .replaceAll(_rxQ, ' ')
      .replaceAll(_rxSea, ' ')
      .replaceAll(RegExp(r'[|_.]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^[:\-\s]+|[:\-\s]+$'), '');
  if (s.isEmpty) s = raw.trim();
  return ParsedTitle(
    title: s,
    year: year,
    season: season,
    episode: episode,
    key: titleKey(s),
  );
}

/// ¿Qué es este elemento de una lista M3U? Misma idea que `guessType`
/// en Android, más el atributo `tvg-type` que traen algunas listas.
enum M3uKind { live, movie, series }

M3uKind guessKind(String group, String url, [String tvgType = '']) {
  final t = tvgType.toLowerCase();
  if (t.contains('movie') || t.contains('vod') || t.contains('film')) {
    return M3uKind.movie;
  }
  if (t.contains('series') || t.contains('serie') || t.contains('show')) {
    return M3uKind.series;
  }
  if (t.contains('live') || t.contains('channel') || t.contains('tv')) {
    return M3uKind.live;
  }
  final u = url.toLowerCase();
  final g = group.toLowerCase();
  if (u.contains('/series/')) return M3uKind.series;
  if (u.contains('/movie/')) return M3uKind.movie;
  if (u.contains('/live/')) return M3uKind.live;
  if (RegExp(r'serie|tv show|temporada|novela').hasMatch(g)) {
    return M3uKind.series;
  }
  if (RegExp(r'pel[ií]cula|movie|vod').hasMatch(g)) return M3uKind.movie;
  if (RegExp(r'\.(mp4|mkv|avi|webm)(\?|$)').hasMatch(u)) {
    return M3uKind.movie;
  }
  return M3uKind.live;
}

/// Un episodio listo para reproducir.
class Episode {
  const Episode({
    required this.id,
    required this.title,
    required this.url,
    required this.season,
    required this.number,
    this.poster = '',
    this.plot = '',
    this.durationSec = 0,
  });

  final String id;
  final String title;
  final String url;
  final int season;
  final int number;
  final String poster;
  final String plot;
  final int durationSec;

  String get label => 'T$season · E$number';

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'season': season,
    'number': number,
    'poster': poster,
    'plot': plot,
    'durationSec': durationSec,
  };

  factory Episode.fromJson(Map<String, dynamic> json) {
    String s(String k) => json[k]?.toString() ?? '';
    int n(String k) => json[k] is num ? (json[k] as num).toInt() : 0;
    return Episode(
      id: s('id'),
      title: s('title'),
      url: s('url'),
      season: n('season'),
      number: n('number'),
      poster: s('poster'),
      plot: s('plot'),
      durationSec: n('durationSec'),
    );
  }
}

/// Una película o una serie de una fuente.
///
/// En series Xtream [url] viene vacía y los episodios se piden al abrir
/// la ficha (`get_series_info`); en series M3U los episodios ya vienen
/// agrupados en [episodes].
class VodItem {
  const VodItem({
    required this.id,
    required this.name,
    required this.kind,
    required this.sourceId,
    this.url = '',
    this.poster = '',
    this.group = 'Sin categoría',
    this.tmdbId = 0,
    this.xtId = 0,
    this.added = 0,
    this.rating = 0,
    this.episodes = const [],
  });

  final String id;

  /// Nombre tal como lo trae la lista.
  final String name;
  final VodKind kind;
  final String sourceId;

  /// URL de reproducción (películas). Vacía en series Xtream.
  final String url;
  final String poster;
  final String group;
  final int tmdbId;

  /// stream_id / series_id de Xtream; 0 si no es Xtream.
  final int xtId;

  /// Fecha en que la lista lo agregó (segundos), si la trae.
  final int added;
  final double rating;

  /// Episodios ya conocidos (series M3U).
  final List<Episode> episodes;

  ParsedTitle get parsed => parseTitle(name);
  String get displayTitle => parsed.title.isEmpty ? name : parsed.title;
  int? get year => parsed.year;

  /// Clave estable local (fuente + id).
  String get key => '$sourceId|$id';

  /// Clave de historial compatible con Android (`Library.histKey`).
  String histKey({int? season, int? episode}) {
    final base = '${kind == VodKind.series ? 'series' : 'movie'}:${parsed.key}';
    if (season != null && episode != null) return '$base:${season}x$episode';
    return base;
  }

  /// Clave de Mi lista compatible con Android (`movie:<tmdb>` / `tv:<tmdb>`,
  /// o por título si no hay id de TMDB).
  String get favKey => tmdbId != 0
      ? '${kind.tmdbKind}:$tmdbId'
      : '${kind.tmdbKind}:${parsed.key}';

  VodItem copyWith({List<Episode>? episodes, String? poster}) => VodItem(
    id: id,
    name: name,
    kind: kind,
    sourceId: sourceId,
    url: url,
    poster: poster ?? this.poster,
    group: group,
    tmdbId: tmdbId,
    xtId: xtId,
    added: added,
    rating: rating,
    episodes: episodes ?? this.episodes,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'sourceId': sourceId,
    'url': url,
    'poster': poster,
    'group': group,
    'tmdbId': tmdbId,
    'xtId': xtId,
    'added': added,
    'rating': rating,
    'episodes': episodes.map((e) => e.toJson()).toList(),
  };

  factory VodItem.fromJson(Map<String, dynamic> json) {
    String s(String k) => json[k]?.toString() ?? '';
    int n(String k) => json[k] is num ? (json[k] as num).toInt() : 0;
    final rawEps = json['episodes'];
    return VodItem(
      id: s('id'),
      name: s('name'),
      kind: s('kind') == 'series' ? VodKind.series : VodKind.movie,
      sourceId: s('sourceId'),
      url: s('url'),
      poster: s('poster'),
      group: s('group').isEmpty ? 'Sin categoría' : s('group'),
      tmdbId: n('tmdbId'),
      xtId: n('xtId'),
      added: n('added'),
      rating: json['rating'] is num ? (json['rating'] as num).toDouble() : 0,
      episodes: rawEps is List
          ? rawEps
                .whereType<Map<String, dynamic>>()
                .map(Episode.fromJson)
                .toList()
          : const [],
    );
  }
}

/// Ficha enriquecida (del proveedor Xtream o de TMDB).
class VodInfo {
  const VodInfo({
    this.plot = '',
    this.cast = '',
    this.director = '',
    this.genre = '',
    this.duration = '',
    this.releaseDate = '',
    this.backdrop = '',
    this.poster = '',
    this.rating = 0,
    this.trailerKey = '',
    this.tmdbId = 0,
    this.imdbId = '',
  });

  final String plot;
  final String cast;
  final String director;
  final String genre;
  final String duration;
  final String releaseDate;
  final String backdrop;
  final String poster;
  final double rating;

  /// Clave de YouTube del tráiler, si TMDB la da.
  final String trailerKey;

  /// Ids para preguntar a los addons (Fase 5): TMDB e IMDb.
  final int tmdbId;
  final String imdbId;

  bool get isEmpty =>
      plot.isEmpty &&
      cast.isEmpty &&
      director.isEmpty &&
      genre.isEmpty &&
      backdrop.isEmpty;

  /// Combina dos fichas: [other] rellena lo que a esta le falta.
  VodInfo merge(VodInfo other) => VodInfo(
    plot: plot.isNotEmpty ? plot : other.plot,
    cast: cast.isNotEmpty ? cast : other.cast,
    director: director.isNotEmpty ? director : other.director,
    genre: genre.isNotEmpty ? genre : other.genre,
    duration: duration.isNotEmpty ? duration : other.duration,
    releaseDate: releaseDate.isNotEmpty ? releaseDate : other.releaseDate,
    backdrop: backdrop.isNotEmpty ? backdrop : other.backdrop,
    poster: poster.isNotEmpty ? poster : other.poster,
    rating: rating != 0 ? rating : other.rating,
    trailerKey: trailerKey.isNotEmpty ? trailerKey : other.trailerKey,
    tmdbId: tmdbId != 0 ? tmdbId : other.tmdbId,
    imdbId: imdbId.isNotEmpty ? imdbId : other.imdbId,
  );
}

/// Entrada de progreso / Seguir viendo.
class ProgressEntry {
  const ProgressEntry({
    required this.key,
    required this.kind,
    required this.title,
    this.poster = '',
    this.posMs = 0,
    this.durMs = 0,
    this.at = 0,
    this.tmdbId = 0,
    this.season,
    this.episode,
    this.item,
    this.episodeId = '',
  });

  /// Clave de historial estilo Android.
  final String key;
  final VodKind kind;
  final String title;
  final String poster;
  final int posMs;
  final int durMs;

  /// Cuándo se vio (ms desde epoch).
  final int at;
  final int tmdbId;
  final int? season;
  final int? episode;

  /// Copia del título para poder reabrirlo (si se conoce).
  final VodItem? item;
  final String episodeId;

  double get percent => durMs > 0 ? posMs * 100.0 / durMs : 0;

  /// Igual que Android: en progreso entre 1% y 95%.
  bool get inProgress => percent >= 1 && percent < 95;

  /// Agrupa por título (una tarjeta por película o serie).
  String get group => tmdbId != 0
      ? '${kind.tmdbKind}:$tmdbId'
      : key.split(':').take(2).join(':');

  Map<String, dynamic> toJson() => {
    'key': key,
    'kind': kind.name,
    'title': title,
    'poster': poster,
    'posMs': posMs,
    'durMs': durMs,
    'at': at,
    'tmdbId': tmdbId,
    'season': season,
    'episode': episode,
    'episodeId': episodeId,
    'item': item?.toJson(),
  };

  factory ProgressEntry.fromJson(Map<String, dynamic> json) {
    String s(String k) => json[k]?.toString() ?? '';
    int n(String k) => json[k] is num ? (json[k] as num).toInt() : 0;
    final rawItem = json['item'];
    return ProgressEntry(
      key: s('key'),
      kind: s('kind') == 'series' ? VodKind.series : VodKind.movie,
      title: s('title'),
      poster: s('poster'),
      posMs: n('posMs'),
      durMs: n('durMs'),
      at: n('at'),
      tmdbId: n('tmdbId'),
      season: json['season'] is num ? (json['season'] as num).toInt() : null,
      episode: json['episode'] is num ? (json['episode'] as num).toInt() : null,
      episodeId: s('episodeId'),
      item: rawItem is Map<String, dynamic> ? VodItem.fromJson(rawItem) : null,
    );
  }

  /// Lee una entrada del historial sincronizado de Android
  /// (`hist` del documento `p.<perfil>`, formato de `Store.histTo`).
  factory ProgressEntry.fromSyncedHist(Map<String, dynamic> json) {
    String s(String k) => json[k]?.toString() ?? '';
    int n(String k) => json[k] is num ? (json[k] as num).toInt() : 0;
    VodItem? item;
    final copy = json['c'];
    if (copy is Map<String, dynamic>) {
      final kindName = copy['kind']?.toString() ?? '';
      item = VodItem(
        id: copy['id']?.toString() ?? '',
        name: copy['name']?.toString() ?? s('title'),
        kind: kindName == 'SERIES' ? VodKind.series : VodKind.movie,
        sourceId: copy['src']?.toString() ?? '',
        url: copy['url']?.toString() ?? '',
        poster: copy['logo']?.toString() ?? '',
        group: copy['group']?.toString() ?? 'Sin categoría',
        tmdbId: copy['tmdbId'] is num ? (copy['tmdbId'] as num).toInt() : 0,
      );
    }
    return ProgressEntry(
      key: s('key'),
      kind: s('kind') == 'SERIES' ? VodKind.series : VodKind.movie,
      title: s('title'),
      poster: s('bd'),
      posMs: n('pos'),
      durMs: n('dur'),
      at: n('at'),
      tmdbId: n('tmdb'),
      season: json['s'] is num ? (json['s'] as num).toInt() : null,
      episode: json['e'] is num ? (json['e'] as num).toInt() : null,
      item: item,
    );
  }
}

/// Junta el progreso local con el sincronizado: por grupo gana el más
/// reciente, se quitan los ocultos y quedan solo los en progreso,
/// del más reciente al más viejo (idea de Seguir viendo en Android).
List<ProgressEntry> mergeContinueWatching(
  List<ProgressEntry> local,
  List<ProgressEntry> synced,
  Map<String, int> hidden,
) {
  final byGroup = <String, ProgressEntry>{};
  for (final e in [...synced, ...local]) {
    if (!e.inProgress) continue;
    final current = byGroup[e.group];
    if (current == null || e.at >= current.at) byGroup[e.group] = e;
  }
  final out = byGroup.values.where((e) {
    final hiddenAt = hidden[e.group] ?? hidden[e.key] ?? 0;
    return e.at > hiddenAt;
  }).toList();
  out.sort((a, b) => b.at.compareTo(a.at));
  return out;
}

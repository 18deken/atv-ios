import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models.dart';

/// Cliente TMDB mínimo para enriquecer fichas, igual que `Tmdb.kt` en
/// Android: búsqueda por título/año y detalles con reparto y tráiler.
///
/// La clave NO va en el código: llega de la configuración sincronizada
/// de la cuenta familiar (`cfg.tmdbKey`, solo en memoria) o de un ajuste
/// local guardado en el almacén seguro. Sin clave, las fichas usan los
/// datos del proveedor Xtream y todo sigue funcionando.
class TmdbClient {
  TmdbClient(this.key, {this.lang = 'es-MX', http.Client? client})
    : _client = client ?? http.Client();

  final String key;
  final String lang;
  final http.Client _client;

  bool get enabled => key.isNotEmpty;

  static String image(String size, String? path) =>
      (path == null || path.isEmpty)
      ? ''
      : 'https://image.tmdb.org/t/p/$size$path';

  Future<Map<String, dynamic>?> _get(
    String path, [
    Map<String, String?> params = const {},
  ]) async {
    if (!enabled) return null;
    final qs = <String>['language=${Uri.encodeQueryComponent(lang)}'];
    params.forEach((k, v) {
      if (v != null && v.isNotEmpty) {
        qs.add('$k=${Uri.encodeQueryComponent(v)}');
      }
    });
    final headers = <String, String>{};
    // Igual que Android: token largo = Bearer, clave corta = api_key.
    if (key.length > 40) {
      headers['Authorization'] = 'Bearer $key';
    } else {
      qs.add('api_key=${Uri.encodeQueryComponent(key)}');
    }
    try {
      final r = await _client
          .get(
            Uri.parse('https://api.themoviedb.org/3/$path?${qs.join('&')}'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return null;
      final decoded = jsonDecode(utf8.decode(r.bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  /// Busca un título (con año si se conoce; si no hay resultado,
  /// reintenta sin año, como Android).
  Future<int?> searchId(VodKind kind, String title, int? year) async {
    final kindName = kind.tmdbKind;
    final yearParam = kind == VodKind.movie ? 'year' : 'first_air_date_year';
    var data = await _get('search/$kindName', {
      'query': title,
      yearParam: year?.toString(),
    });
    var results = data?['results'];
    if ((results is! List || results.isEmpty) && year != null) {
      data = await _get('search/$kindName', {'query': title});
      results = data?['results'];
    }
    if (results is List && results.isNotEmpty && results.first is Map) {
      final id = (results.first as Map)['id'];
      return id is num ? id.toInt() : null;
    }
    return null;
  }

  /// Ficha completa de TMDB para un título de la lista: usa el id que
  /// ya trae Xtream o lo busca por título/año.
  Future<VodInfo?> infoFor(VodItem item) async {
    if (!enabled) return null;
    var id = item.tmdbId;
    if (id == 0) {
      id = await searchId(item.kind, item.displayTitle, item.year) ?? 0;
    }
    if (id == 0) return null;
    final data = await _get('${item.kind.tmdbKind}/$id', {
      'append_to_response': 'credits,videos,external_ids',
      'include_video_language': '${lang.split('-').first},en,null',
    });
    if (data == null) return null;
    return parseDetails(data, item.kind, lang);
  }

  static VodInfo parseDetails(
    Map<String, dynamic> data,
    VodKind kind,
    String lang,
  ) {
    String s(String k) => data[k]?.toString() ?? '';

    var duration = '';
    if (kind == VodKind.movie) {
      final runtime = data['runtime'];
      if (runtime is num && runtime > 0) duration = '${runtime.toInt()} min';
    } else {
      final runtimes = data['episode_run_time'];
      if (runtimes is List && runtimes.isNotEmpty && runtimes.first is num) {
        duration = '${(runtimes.first as num).toInt()} min por episodio';
      }
    }

    final genres = data['genres'];
    final genre = genres is List
        ? genres
              .whereType<Map>()
              .map((g) => g['name']?.toString() ?? '')
              .where((g) => g.isNotEmpty)
              .join(' · ')
        : '';

    var cast = '';
    var director = '';
    final credits = data['credits'];
    if (credits is Map) {
      final castList = credits['cast'];
      if (castList is List) {
        cast = castList
            .whereType<Map>()
            .take(8)
            .map((c) => c['name']?.toString() ?? '')
            .where((c) => c.isNotEmpty)
            .join(', ');
      }
      final crew = credits['crew'];
      if (crew is List) {
        director = crew
            .whereType<Map>()
            .where((c) => c['job'] == 'Director')
            .map((c) => c['name']?.toString() ?? '')
            .where((c) => c.isNotEmpty)
            .join(', ');
      }
    }
    if (director.isEmpty) {
      final creators = data['created_by'];
      if (creators is List) {
        director = creators
            .whereType<Map>()
            .map((c) => c['name']?.toString() ?? '')
            .where((c) => c.isNotEmpty)
            .join(', ');
      }
    }

    var trailer = '';
    final videos = data['videos'];
    if (videos is Map && videos['results'] is List) {
      final list = (videos['results'] as List)
          .whereType<Map>()
          .where(
            (v) =>
                v['site'] == 'YouTube' &&
                (v['key']?.toString() ?? '').isNotEmpty,
          )
          .toList();
      final lc = lang.split('-').first;
      Map? pick(bool Function(Map) test) {
        for (final v in list) {
          if (test(v)) return v;
        }
        return null;
      }

      final chosen =
          pick((v) => v['type'] == 'Trailer' && v['iso_639_1'] == lc) ??
          pick((v) => v['type'] == 'Trailer') ??
          pick((v) => v['type'] == 'Teaser') ??
          (list.isEmpty ? null : list.first);
      trailer = chosen?['key']?.toString() ?? '';
    }

    final external = data['external_ids'];
    return VodInfo(
      tmdbId: data['id'] is num ? (data['id'] as num).toInt() : 0,
      imdbId: (s('imdb_id').isNotEmpty
          ? s('imdb_id')
          : external is Map
          ? external['imdb_id']?.toString() ?? ''
          : ''),
      plot: s('overview'),
      cast: cast,
      director: director,
      genre: genre,
      duration: duration,
      releaseDate: s('release_date').isNotEmpty
          ? s('release_date')
          : s('first_air_date'),
      backdrop: image('w780', s('backdrop_path')),
      poster: image('w500', s('poster_path')),
      rating: data['vote_average'] is num
          ? (data['vote_average'] as num).toDouble()
          : 0,
      trailerKey: trailer,
    );
  }
}

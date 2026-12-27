import 'dart:convert';

import 'package:atv_plus/live/m3u.dart';
import 'package:atv_plus/live/models.dart';
import 'package:atv_plus/live/xtream.dart';
import 'package:atv_plus/vod/library_store.dart';
import 'package:atv_plus/vod/models.dart';
import 'package:atv_plus/vod/tmdb.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseTitle y claves', () {
    test('extrae título, año, temporada y episodio', () {
      final ep = parseTitle('MX | Mi Serie (2023) S02E05 1080p LAT');
      expect(ep.title, 'Mi Serie');
      expect(ep.year, 2023);
      expect(ep.season, 2);
      expect(ep.episode, 5);
      expect(ep.key, 'miserie');

      final movie = parseTitle('Una Película [4K] 2024');
      expect(movie.title, 'Una Película');
      expect(movie.year, 2024);
      expect(movie.key, 'unapelicula');
    });

    test('normKey quita acentos y signos', () {
      expect(normKey('¡Acción & Aventura!'), 'accionaventura');
      expect(titleKey('선재 업고 튀어'), startsWith('~'));
    });
  });

  group('clasificación M3U', () {
    test('guessKind distingue en vivo, película y serie', () {
      expect(
        guessKind('Nacionales', 'http://e.com/live/u/p/1.m3u8'),
        M3uKind.live,
      );
      expect(guessKind('Cine', 'http://e.com/movie/u/p/2.mkv'), M3uKind.movie);
      expect(
        guessKind('Cine', 'http://e.com/series/u/p/3.mkv'),
        M3uKind.series,
      );
      expect(guessKind('Películas', 'http://e.com/x.ts'), M3uKind.movie);
      expect(guessKind('Series', 'http://e.com/x.ts'), M3uKind.series);
      expect(guessKind('Varios', 'http://e.com/x.mp4'), M3uKind.movie);
      expect(guessKind('Varios', 'http://e.com/x.m3u8'), M3uKind.live);
      expect(
        guessKind('Varios', 'http://e.com/x.m3u8', 'movie'),
        M3uKind.movie,
      );
      expect(
        guessKind('Varios', 'http://e.com/x.m3u8', 'series'),
        M3uKind.series,
      );
    });

    const playlist = '''
#EXTM3U
#EXTINF:-1 tvg-logo="https://ejemplo.com/uno.png" group-title="Nacionales",Canal Uno
https://ejemplo.com/uno.m3u8
#EXTINF:-1 tvg-logo="https://ejemplo.com/peli.jpg" group-title="Películas",Una Película (2024)
https://ejemplo.com/movie/u/p/10.mkv
#EXTINF:-1 tvg-logo="https://ejemplo.com/serie.jpg" group-title="Series",Mi Serie S01E02
https://ejemplo.com/series/u/p/22.mkv
#EXTINF:-1 group-title="Series",Mi Serie S01E01
https://ejemplo.com/series/u/p/21.mkv
#EXTINF:-1 group-title="Series",Mi Serie S02E01
https://ejemplo.com/series/u/p/31.mkv
#EXTINF:-1 group-title="Series",Otra Serie
https://ejemplo.com/series/u/p/41.mkv
''';

    test('catálogo completo separa y agrupa episodios por serie', () {
      final catalog = parseM3uCatalog(playlist, 'f1');
      expect(catalog.channels, hasLength(1));
      expect(catalog.movies, hasLength(1));
      expect(catalog.movies.single.name, 'Una Película (2024)');
      expect(catalog.movies.single.poster, 'https://ejemplo.com/peli.jpg');

      expect(catalog.series, hasLength(2));
      final serie = catalog.series.first;
      expect(serie.name, 'Mi Serie');
      expect(serie.episodes, hasLength(3));
      // Ordenados por temporada y episodio, aunque la lista los traiga mal.
      expect(serie.episodes.map((e) => '${e.season}x${e.number}'), [
        '1x1',
        '1x2',
        '2x1',
      ]);
      expect(serie.poster, 'https://ejemplo.com/serie.jpg');
      // Serie sin SxxExx: un episodio T1.
      expect(catalog.series.last.episodes.single.season, 1);
    });
  });

  group('Xtream VOD', () {
    const source = LiveSource(
      id: 'x1',
      name: 'Mi lista',
      type: 'xtream',
      server: 'ejemplo.com:8080',
      user: 'usuario',
      pass: 'clave&especial',
    );

    test('URLs movie/series con extensión y credenciales codificadas', () {
      final client = XtreamClient(source);
      expect(
        client.movieUrl(10, 'mkv'),
        'http://ejemplo.com:8080/movie/usuario/clave%26especial/10.mkv',
      );
      expect(
        client.movieUrl(10, ''),
        'http://ejemplo.com:8080/movie/usuario/clave%26especial/10.mp4',
      );
      expect(
        client.episodeUrl('99', 'mp4'),
        'http://ejemplo.com:8080/series/usuario/clave%26especial/99.mp4',
      );
    });

    test('películas y series se parsean con categoría, tmdb y fecha', () {
      final cats = {'3': 'Acción'};
      final movies = XtreamClient.parseMovies(
        [
          {
            'stream_id': 10,
            'name': 'Una Película (2024)',
            'stream_icon': 'https://ejemplo.com/p.jpg',
            'category_id': '3',
            'container_extension': 'mkv',
            'tmdb': '603',
            'added': '1700000000',
            'rating': '7.5',
          },
          {'stream_id': 0, 'name': 'Inválida'},
        ],
        cats,
        'x1',
        (id, ext) => 'http://ejemplo.com/movie/u/p/$id.$ext',
      );
      expect(movies, hasLength(1));
      expect(movies.single.id, 'm10');
      expect(movies.single.group, 'Acción');
      expect(movies.single.tmdbId, 603);
      expect(movies.single.added, 1700000000);
      expect(movies.single.rating, 7.5);
      expect(movies.single.url, endsWith('/10.mkv'));

      final series = XtreamClient.parseSeries(
        [
          {
            'series_id': '7',
            'name': 'Mi Serie',
            'cover': 'https://ejemplo.com/s.jpg',
            'category_id': '9',
            'tmdb_id': 1399,
          },
        ],
        cats,
        'x1',
      );
      expect(series.single.id, 's7');
      expect(series.single.group, 'Sin categoría');
      expect(series.single.tmdbId, 1399);
      expect(series.single.url, isEmpty);
    });

    test('info de película del proveedor', () {
      final info = XtreamClient.parseVodInfo({
        'info': {
          'plot': 'Sinopsis de ejemplo',
          'cast': 'Actriz Uno, Actor Dos',
          'director': 'Directora Ejemplo',
          'genre': 'Acción',
          'duration': '01:45:00',
          'releasedate': '2024-05-01',
          'backdrop_path': ['https://ejemplo.com/fondo.jpg'],
          'movie_image': 'https://ejemplo.com/p.jpg',
          'rating': '8.1',
        },
      });
      expect(info.plot, 'Sinopsis de ejemplo');
      expect(info.director, 'Directora Ejemplo');
      expect(info.backdrop, 'https://ejemplo.com/fondo.jpg');
      expect(info.rating, 8.1);
      expect(XtreamClient.parseVodInfo(null).isEmpty, isTrue);
    });

    test('episodios de serie: objeto por temporada y orden', () {
      const series = VodItem(
        id: 's7',
        name: 'Mi Serie',
        kind: VodKind.series,
        sourceId: 'x1',
        poster: 'https://ejemplo.com/s.jpg',
        xtId: 7,
      );
      final result = XtreamClient.parseSeriesInfo(
        {
          'info': {'plot': 'De qué trata', 'cast': 'Reparto'},
          'episodes': {
            '2': [
              {
                'id': '31',
                'episode_num': 1,
                'title': '',
                'container_extension': 'mkv',
                'info': {'duration_secs': 2400},
              },
            ],
            '1': [
              {'id': '22', 'episode_num': 2, 'title': 'Segundo'},
              {
                'id': '21',
                'episode_num': 1,
                'title': 'Primero',
                'season': 1,
                'info': {'movie_image': 'https://ejemplo.com/e1.jpg'},
              },
            ],
          },
        },
        series,
        (id, ext) =>
            'http://ejemplo.com/series/u/p/$id.${ext.isEmpty ? 'mp4' : ext}',
      );
      expect(result.info.plot, 'De qué trata');
      expect(result.episodes.map((e) => e.id), ['e21', 'e22', 'e31']);
      expect(result.episodes.first.poster, 'https://ejemplo.com/e1.jpg');
      expect(result.episodes.last.title, 'Mi Serie S02E01');
      expect(result.episodes.last.url, endsWith('/31.mkv'));
      expect(result.episodes.last.durationSec, 2400);
    });

    test('episodios de serie: lista por temporada', () {
      const series = VodItem(
        id: 's7',
        name: 'Mi Serie',
        kind: VodKind.series,
        sourceId: 'x1',
        xtId: 7,
      );
      final result = XtreamClient.parseSeriesInfo(
        {
          'episodes': [
            [
              {'id': '1', 'episode_num': 1, 'title': 'Uno'},
            ],
            [
              {'id': '2', 'episode_num': 1, 'title': 'Dos'},
            ],
          ],
        },
        series,
        (id, ext) => 'http://ejemplo.com/series/u/p/$id.mp4',
      );
      expect(result.episodes.map((e) => e.season), [1, 2]);
    });
  });

  group('TMDB', () {
    test('detalles: sinopsis, reparto, dirección, tráiler', () {
      final info = TmdbClient.parseDetails(
        {
          'overview': 'Sinopsis TMDB',
          'runtime': 105,
          'release_date': '2024-05-01',
          'backdrop_path': '/fondo.jpg',
          'poster_path': '/poster.jpg',
          'vote_average': 8.2,
          'genres': [
            {'name': 'Acción'},
            {'name': 'Drama'},
          ],
          'credits': {
            'cast': [
              {'name': 'Actriz Uno'},
              {'name': 'Actor Dos'},
            ],
            'crew': [
              {'name': 'Directora Ejemplo', 'job': 'Director'},
              {'name': 'Productor Ejemplo', 'job': 'Producer'},
            ],
          },
          'videos': {
            'results': [
              {'site': 'YouTube', 'type': 'Teaser', 'key': 'teaser1'},
              {
                'site': 'YouTube',
                'type': 'Trailer',
                'key': 'trailerEs',
                'iso_639_1': 'es',
              },
            ],
          },
        },
        VodKind.movie,
        'es-MX',
      );
      expect(info.plot, 'Sinopsis TMDB');
      expect(info.duration, '105 min');
      expect(info.genre, 'Acción · Drama');
      expect(info.cast, 'Actriz Uno, Actor Dos');
      expect(info.director, 'Directora Ejemplo');
      expect(info.backdrop, 'https://image.tmdb.org/t/p/w780/fondo.jpg');
      expect(info.poster, 'https://image.tmdb.org/t/p/w500/poster.jpg');
      expect(info.trailerKey, 'trailerEs');
    });
  });

  group('biblioteca por perfil', () {
    const movie = VodItem(
      id: 'm10',
      name: 'Una Película (2024)',
      kind: VodKind.movie,
      sourceId: 'x1',
      url: 'http://ejemplo.com/movie/u/p/10.mkv',
      tmdbId: 603,
    );

    test('Mi lista se agrega y quita por clave compatible', () {
      final lib = ProfileLibrary();
      expect(movie.favKey, 'movie:603');
      expect(lib.toggleMyList(movie), isTrue);
      expect(lib.inMyList(movie), isTrue);
      expect(lib.toggleMyList(movie), isFalse);
      expect(lib.myList, isEmpty);
    });

    test('progreso, vistos e ida y vuelta por JSON', () {
      final lib = ProfileLibrary()
        ..toggleMyList(movie)
        ..saveProgress(
          ProgressEntry(
            key: movie.histKey(),
            kind: VodKind.movie,
            title: movie.displayTitle,
            posMs: 1800000,
            durMs: 3600000,
            at: 1700000000000,
            tmdbId: 603,
            item: movie,
          ),
        )
        ..setSeen('series:miserie:1x1', true);
      final restored = ProfileLibrary.fromJson(
        jsonDecode(jsonEncode(lib.toJson())) as Map<String, dynamic>,
      );
      expect(restored.myList.single.id, 'm10');
      expect(restored.progress.single.percent, 50);
      expect(restored.progress.single.inProgress, isTrue);
      expect(restored.progress.single.item?.url, movie.url);
      expect(restored.isSeen('series:miserie:1x1'), isTrue);
    });

    test('historial sincronizado de Android se lee', () {
      final entry = ProgressEntry.fromSyncedHist({
        'key': 'series:miserie:1x2',
        'kind': 'SERIES',
        'title': 'Mi Serie',
        'bd': 'https://ejemplo.com/fondo.jpg',
        'pos': 900000,
        'dur': 2700000,
        'at': 1700000000000,
        'tmdb': 1399,
        's': 1,
        'e': 2,
        'c': {
          'id': 'e22',
          'name': 'Mi Serie S01E02',
          'url': 'http://ejemplo.com/series/u/p/22.mkv',
          'logo': '',
          'group': 'Series',
          'kind': 'SERIES',
          'tmdbId': 1399,
          'src': 'mia',
        },
      });
      expect(entry.kind, VodKind.series);
      expect(entry.season, 1);
      expect(entry.episode, 2);
      expect(entry.percent, closeTo(33.3, 0.1));
      expect(entry.group, 'tv:1399');
      expect(entry.item?.url, contains('/series/'));
    });

    test('Seguir viendo junta local y sincronizado, respeta ocultos', () {
      ProgressEntry entry(String key, int at, int pos, {int tmdb = 0}) =>
          ProgressEntry(
            key: key,
            kind: key.startsWith('series') ? VodKind.series : VodKind.movie,
            title: key,
            posMs: pos,
            durMs: 100,
            at: at,
            tmdbId: tmdb,
          );
      final merged = mergeContinueWatching(
        [entry('movie:una', 300, 50, tmdb: 1)],
        [
          entry('movie:una', 100, 20, tmdb: 1), // viejo: gana el local
          entry('series:otra:1x1', 200, 40, tmdb: 2),
          entry('movie:terminada', 400, 99, tmdb: 3), // >=95: fuera
          entry('movie:oculta', 150, 30, tmdb: 4),
        ],
        {'movie:4': 200}, // oculta después de verse
      );
      expect(merged.map((e) => e.key), ['movie:una', 'series:otra:1x1']);
      expect(merged.first.posMs, 50);
    });

    test('Mi lista sincronizada se lee de forma defensiva', () {
      final synced = SyncedLibrary.fromProfileDoc({
        'fav': {
          'movie:603': {
            'id': 603,
            'kind': 'movie',
            'title': 'Una Película',
            'po': '/poster.jpg',
          },
          'tv:1399': {'title': 'Mi Serie', 'poster': 'https://e.com/s.jpg'},
          'live:canal': {'title': 'Canal favorito'},
        },
        'hist': [],
        'seen': {'series:miserie:1x1': 1700000000000},
        'hide': {},
      });
      expect(synced.myList, hasLength(2));
      expect(
        synced.myList.first.poster,
        'https://image.tmdb.org/t/p/w500/poster.jpg',
      );
      expect(synced.myList.first.tmdbId, 603);
      expect(synced.myList.last.kind, VodKind.series);
      expect(synced.seen['series:miserie:1x1'], 1700000000000);
    });
  });
}

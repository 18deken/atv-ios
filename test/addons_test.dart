import 'dart:convert';

import 'package:atv_plus/addons/addons.dart';
import 'package:atv_plus/addons/torbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const manifest = '''
{
  "id": "com.ejemplo.addon",
  "name": "Addon Ejemplo",
  "version": "1.0.0",
  "description": "Fuentes de ejemplo",
  "types": ["movie", "series"],
  "resources": [
    {"name": "stream", "types": ["movie", "series"], "idPrefixes": ["tt", "tmdb:"]},
    "catalog"
  ],
  "catalogs": [
    {"type": "movie", "id": "top", "name": "Top", "extra": [{"name": "search"}]},
    {"type": "series", "id": "busca", "extra": [{"name": "search", "isRequired": true}]}
  ]
}
''';

Addon ejemplo({bool p2p = true}) => Addons.parseManifest(
  'https://ejemplo.com/manifest.json',
  manifest,
  p2p: p2p,
)!;

void main() {
  group('manifest de addon', () {
    test('parsea recursos, tipos, prefijos y catálogos', () {
      final a = ejemplo();
      expect(a.id, 'com.ejemplo.addon');
      expect(a.base, 'https://ejemplo.com');
      expect(a.has('stream'), isTrue);
      expect(a.supports('stream', 'movie', 'tt1234567'), isTrue);
      expect(a.supports('stream', 'series', 'tmdb:42:1:2'), isTrue);
      expect(a.supports('stream', 'movie', 'otro:1'), isFalse);
      expect(a.catalogs.length, 2);
      expect(a.catalogs.first.searchable, isTrue);
      expect(a.catalogs.last.required, ['search']);
      expect(a.summary, contains('fuentes'));
    });

    test('manifest inválido devuelve null', () {
      expect(Addons.parseManifest('https://x/manifest.json', 'no json'), isNull);
      expect(
        Addons.parseManifest('https://x/manifest.json', '{"id":"a"}'),
        isNull,
      );
    });

    test('normalize acepta stremio:// y sin manifest', () {
      expect(
        Addons.normalize('stremio://ejemplo.com/manifest.json'),
        'https://ejemplo.com/manifest.json',
      );
      expect(
        Addons.normalize('ejemplo.com/addon'),
        'https://ejemplo.com/addon/manifest.json',
      );
      expect(
        Addons.normalize('https://ejemplo.com/manifest.json#x'),
        'https://ejemplo.com/manifest.json',
      );
    });

    test('cfg.addons se lee sin exponer nada y respeta enabled/p2p', () {
      final addons = Addons.fromCfg([
        {
          'url': 'https://ejemplo.com/manifest.json',
          'manifest': manifest,
          'enabled': false,
          'p2p': false,
        },
        {'url': '', 'manifest': manifest},
        'basura',
      ]);
      expect(addons.length, 1);
      expect(addons.single.enabled, isFalse);
      expect(addons.single.p2p, isFalse);
      expect(addons.single.fromAccount, isTrue);
    });
  });

  group('fuentes de addon', () {
    test('URLs de stream e ids como Android', () {
      expect(
        Addons.streamUrl(ejemplo(), 'movie', 'tt1234567'),
        'https://ejemplo.com/stream/movie/tt1234567.json',
      );
      expect(Addons.movieIds(42, 'tt1'), ['tt1', 'tmdb:42']);
      expect(Addons.movieIds(0, null), isEmpty);
      expect(Addons.episodeIds(42, 'tt1', 2, 3), ['tt1:2:3', 'tmdb:42:2:3']);
    });

    test('parsea directos, torrent, magnet y descarta externos', () {
      final hash = 'a' * 40;
      final streams = Addons.parseStreams({
        'streams': [
          {
            'name': 'Ejemplo 1080p',
            'title': 'Película 1080p Latino\n💾 1.4 GB',
            'url': 'https://cdn.ejemplo.com/peli.mkv',
            'behaviorHints': {
              'filename': 'peli.mkv',
              'videoSize': 1503238553,
              'proxyHeaders': {
                'request': {'Referer': 'https://ejemplo.com/'},
              },
            },
          },
          {
            'name': 'Ejemplo 4K',
            'title': 'Película 2160p',
            'infoHash': hash.toUpperCase(),
            'fileIdx': 2,
            'sources': ['tracker:udp://tracker.ejemplo.com:80', 'dht:$hash'],
            'behaviorHints': {'filename': 'peli-4k.mkv'},
          },
          {
            'name': 'Magnet',
            'url': 'magnet:?xt=urn:btih:${'b' * 40}&dn=Peli',
          },
          {'name': 'Externo', 'externalUrl': 'https://youtube.com/watch?v=x'},
          {'name': 'Sin enlace'},
        ],
      }, ejemplo());
      expect(streams.length, 3);
      expect(streams[0].isDirect, isTrue);
      expect(streams[0].quality, '1080P');
      expect(streams[0].sizeLabel, '1.4 GB');
      expect(streams[0].headers['Referer'], 'https://ejemplo.com/');
      expect(streams[1].isTorrent, isTrue);
      expect(streams[1].infoHash, hash);
      expect(streams[1].fileIdx, 2);
      expect(streams[1].trackers, ['udp://tracker.ejemplo.com:80']);
      expect(streams[2].infoHash, 'b' * 40);
      // Orden: el que trae el addon, como Android.
      expect(streams.map((s) => s.addonName).toSet(), {'Addon Ejemplo'});
    });

    test('con p2p apagado se descartan los torrent', () {
      final streams = Addons.parseStreams({
        'streams': [
          {'name': 'T', 'infoHash': 'c' * 40},
          {'name': 'D', 'url': 'https://cdn.ejemplo.com/a.mp4'},
        ],
      }, ejemplo(p2p: false));
      expect(streams.length, 1);
      expect(streams.single.isDirect, isTrue);
    });

    test('magnetHash e isMagnet', () {
      expect(Addons.isMagnet('magnet:?xt=urn:btih:abc'), isTrue);
      expect(Addons.magnetHash('magnet:?xt=urn:btih:${'D' * 40}'), 'd' * 40);
      expect(Addons.magnetHash('https://ejemplo.com'), '');
    });

    test('un addon caído no bloquea a los demás', () async {
      final bueno = ejemplo();
      final malo = Addons.parseManifest(
        'https://malo.example/manifest.json',
        manifest.replaceAll('com.ejemplo.addon', 'com.malo.addon'),
      )!;
      final client = MockClient((request) async {
        if (request.url.host == 'malo.example') {
          return http.Response('error', 500);
        }
        return http.Response(
          jsonEncode({
            'streams': [
              {'name': 'OK', 'url': 'https://cdn.ejemplo.com/a.mp4'},
            ],
          }),
          200,
        );
      });
      final result = await Addons(
        client: client,
      ).streamsFor([malo, bueno], 'movie', ['tt1234567']);
      expect(result.streams.length, 1);
      expect(result.reports.any((r) => r.problem), isTrue);
      expect(result.reports.any((r) => r.ok == 1), isTrue);
    });

    test('effectiveAddons: cuenta primero, sin duplicados', () {
      final cuenta = ejemplo();
      final manual = ejemplo();
      final otro = Addons.parseManifest(
        'https://otro.example/manifest.json',
        manifest.replaceAll('com.ejemplo.addon', 'com.otro.addon'),
      )!;
      final all = effectiveAddons([cuenta], [manual, otro]);
      expect(all.map((a) => a.id), ['com.ejemplo.addon', 'com.otro.addon']);
    });
  });

  group('TorBox', () {
    test('parsea lista, listo, progreso y archivos', () {
      final list = TorBox.parseList({
        'success': true,
        'data': [
          {
            'id': 7,
            'hash': 'A' * 40,
            'name': 'Peli',
            'size': 100,
            'download_state': 'cached',
            'download_present': true,
            'progress': 1,
            'seeds': 10,
            'files': [
              {
                'id': 0,
                'name': 'Peli/peli.mkv',
                'short_name': 'peli.mkv',
                'size': 90,
                'mimetype': 'video/x-matroska',
              },
              {
                'id': 1,
                'name': 'Peli/subs.srt',
                'short_name': 'subs.srt',
                'size': 1,
                'mimetype': 'text/plain',
              },
            ],
          },
          {
            'id': 8,
            'hash': 'b' * 40,
            'name': 'Otra',
            'download_state': 'downloading',
            'progress': 0.42,
            'files': [],
          },
        ],
      });
      expect(list.first.ready, isTrue);
      expect(list.first.media.single.shortName, 'peli.mkv');
      expect(TorBox.stateLabel(list.first), 'Listo');
      expect(TorBox.stateLabel(list.last), 'Descargando 42 %');
    });

    test('pickFile por nombre, índice o el más grande', () {
      final t = TorBox.parseTorrent({
        'id': 1,
        'hash': 'a' * 40,
        'name': 'Serie',
        'download_state': 'cached',
        'download_present': true,
        'files': [
          {'id': 0, 'name': 'Serie/Ep 2.mkv', 'size': 10, 'mimetype': ''},
          {'id': 1, 'name': 'Serie/Ep 10.mkv', 'size': 50, 'mimetype': ''},
        ],
      });
      expect(TorBox.pickFile(t, 'Ep 2.mkv', null)?.id, 0);
      expect(TorBox.pickFile(t, '', 0)?.id, 0);
      expect(TorBox.pickFile(t, '', null)?.id, 1);
      expect(t.media.map((f) => f.shortName), ['Ep 2.mkv', 'Ep 10.mkv']);
    });

    test('magnetFor y permalink', () {
      expect(
        TorBox.magnetFor('a' * 40, ['udp://t.example:80']),
        'magnet:?xt=urn:btih:${'a' * 40}&tr=udp%3A%2F%2Ft.example%3A80',
      );
      final link = TorBox.permalink('clave de prueba', 7, 0);
      expect(link, contains('torrent_id=7'));
      expect(link, contains('file_id=0'));
      expect(link, contains('redirect=true'));
    });

    test('mensaje de límite de descargas activas', () {
      expect(
        TorBox.message({'detail': 'ACTIVE_LIMIT reached'}),
        contains('límite de descargas activas'),
      );
      expect(TorBox.message({}, 503), 'TorBox respondió 503.');
    });

    test('resolve sin clave da error claro, sin P2P local', () async {
      final stream = AddonStream(
        addonId: 'x',
        addonName: 'X',
        label: 'T',
        infoHash: 'a' * 40,
      );
      await expectLater(
        TorBox().resolve(stream, ''),
        throwsA(
          isA<TorBoxError>().having(
            (e) => e.message,
            'message',
            contains('clave de TorBox'),
          ),
        ),
      );
    });

    test('resolve encuentra listo y devuelve enlace directo', () async {
      final hash = 'a' * 40;
      final client = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer clave');
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {
                'id': 7,
                'hash': hash,
                'name': 'Peli',
                'download_state': 'cached',
                'download_present': true,
                'progress': 1,
                'files': [
                  {
                    'id': 3,
                    'name': 'peli.mkv',
                    'short_name': 'peli.mkv',
                    'size': 10,
                    'mimetype': 'video/mp4',
                  },
                ],
              },
            ],
          }),
          200,
        );
      });
      final url = await TorBox(client: client).resolve(
        AddonStream(
          addonId: 'x',
          addonName: 'X',
          label: 'T',
          infoHash: hash,
          filename: 'peli.mkv',
        ),
        'clave',
      );
      expect(url, contains('torrent_id=7'));
      expect(url, contains('file_id=3'));
    });
  });
}

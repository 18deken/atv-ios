import 'dart:convert';

import 'package:atv_plus/live/live_store.dart';
import 'package:atv_plus/live/m3u.dart';
import 'package:atv_plus/live/models.dart';
import 'package:atv_plus/live/xtream.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseM3u', () {
    const playlist = '''
#EXTM3U url-tvg="https://ejemplo.com/guia.xml.gz"
#EXTINF:-1 tvg-id="CanalUno.mx" tvg-logo="https://ejemplo.com/uno.png" group-title="Nacionales",Canal Uno HD
https://ejemplo.com/uno.m3u8
#EXTINF:-1 group-title="Deportes, en vivo",Fútbol Total
https://ejemplo.com/futbol.ts
#EXTINF:-1,Sin Grupo TV
https://ejemplo.com/singrupo.m3u8
#EXTINF:-1 tvg-name="Nombre TVG" group-title="Nacionales",
https://ejemplo.com/dos.m3u8
#EXTINF:-1 group-title="Películas",Una Película (2024)
https://ejemplo.com/pelicula.mp4
#EXTINF:-1 group-title="Series",Serie S01E01
https://ejemplo.com/series/usuario/clave/123.mkv
''';

    test('lee atributos, grupos y guía declarada', () {
      final result = parseM3u(playlist, 'fuente1');
      expect(result.tvgUrl, 'https://ejemplo.com/guia.xml.gz');
      expect(result.channels, hasLength(4));

      final uno = result.channels[0];
      expect(uno.id, 'c0');
      expect(uno.name, 'Canal Uno HD');
      expect(uno.logo, 'https://ejemplo.com/uno.png');
      expect(uno.group, 'Nacionales');
      expect(uno.epgId, 'CanalUno.mx');
      expect(uno.sourceId, 'fuente1');

      // La coma dentro de comillas no corta el nombre.
      expect(result.channels[1].group, 'Deportes, en vivo');
      expect(result.channels[1].name, 'Fútbol Total');
    });

    test('sin grupo queda en Sin categoría y usa tvg-name', () {
      final result = parseM3u(playlist, 'f');
      expect(result.channels[2].group, 'Sin categoría');
      expect(result.channels[3].name, 'Nombre TVG');
    });

    test('películas y series de la lista no entran a En vivo', () {
      final result = parseM3u(playlist, 'f');
      expect(
        result.channels.map((c) => c.name),
        isNot(contains('Una Película (2024)')),
      );
      expect(
        result.channels.map((c) => c.name),
        isNot(contains('Serie S01E01')),
      );
    });
  });

  group('Xtream', () {
    const source = LiveSource(
      id: 'x1',
      name: 'Mi lista',
      type: 'xtream',
      server: 'ejemplo.com:8080/',
      user: 'usuario con espacios',
      pass: 'clave&especial',
    );

    test('normServer agrega esquema y quita barra final', () {
      expect(normServer('ejemplo.com:8080/'), 'http://ejemplo.com:8080');
      expect(normServer('https://ejemplo.com/'), 'https://ejemplo.com');
      expect(normServer('  http://ejemplo.com  '), 'http://ejemplo.com');
    });

    test('URLs de API y reproducción codifican credenciales', () {
      final client = XtreamClient(source);
      expect(client.base, 'http://ejemplo.com:8080');
      expect(
        client.apiUrl('get_live_categories'),
        'http://ejemplo.com:8080/player_api.php'
        '?username=usuario+con+espacios&password=clave%26especial'
        '&action=get_live_categories',
      );
      expect(
        client.liveStreamUrl(42),
        'http://ejemplo.com:8080/live/usuario+con+espacios/'
        'clave%26especial/42.m3u8',
      );
    });

    test('categorías y canales se parsean con su grupo', () {
      final cats = XtreamClient.parseCategories([
        {'category_id': '5', 'category_name': 'Deportes'},
        {'category_id': 6, 'category_name': 'Noticias'},
        {'category_name': 'Sin id'},
      ]);
      expect(cats, {'5': 'Deportes', '6': 'Noticias'});

      final channels = XtreamClient.parseLiveStreams(
        [
          {
            'stream_id': 101,
            'name': 'Canal Deportes',
            'stream_icon': 'https://ejemplo.com/logo.png',
            'category_id': '5',
            'epg_channel_id': 'Deportes.mx',
          },
          {'stream_id': '102', 'name': 'Otro', 'category_id': '99'},
          {'stream_id': 0, 'name': 'Inválido'},
        ],
        cats,
        'x1',
        (id) => 'http://ejemplo.com/live/u/p/$id.m3u8',
      );
      expect(channels, hasLength(2));
      expect(channels[0].id, 'l101');
      expect(channels[0].group, 'Deportes');
      expect(channels[0].xtStream, 101);
      expect(channels[0].epgId, 'Deportes.mx');
      expect(channels[1].group, 'Sin categoría');
    });

    test('guía corta decodifica base64 y ordena por hora', () {
      String b64(String s) => base64.encode(utf8.encode(s));
      final epg = XtreamClient.parseShortEpg({
        'epg_listings': [
          {
            'start_timestamp': '1700003600',
            'stop_timestamp': '1700007200',
            'title': b64('Después'),
            'description': b64(''),
          },
          {
            'start_timestamp': '1700000000',
            'stop_timestamp': '1700003600',
            'title': b64('Ahora mismo'),
            'description': b64('Descripción'),
          },
          {'start_timestamp': '0', 'title': b64('Sin hora')},
        ],
      });
      expect(epg, hasLength(2));
      expect(epg[0].title, 'Ahora mismo');
      expect(epg[0].desc, 'Descripción');
      expect(epg[1].title, 'Después');
      expect(
        epg[0].isOnAt(DateTime.fromMillisecondsSinceEpoch(1700001000 * 1000)),
        isTrue,
      );
    });
  });

  group('FavRecents', () {
    LiveChannel ch(String id) => LiveChannel(
      id: id,
      name: 'Canal $id',
      url: 'https://ejemplo.com/$id.m3u8',
      logo: '',
      group: 'Grupo',
      sourceId: 'f1',
    );

    test('favoritos se agregan y quitan por clave', () {
      final fav = FavRecents();
      expect(fav.toggleFavorite(ch('a')), isTrue);
      expect(fav.isFavorite(ch('a')), isTrue);
      expect(fav.toggleFavorite(ch('a')), isFalse);
      expect(fav.favorites, isEmpty);
    });

    test('recientes deduplican, van primero y tienen tope', () {
      final fav = FavRecents();
      fav.addRecent(ch('a'));
      fav.addRecent(ch('b'));
      fav.addRecent(ch('a'));
      expect(fav.recents.map((c) => c.id), ['a', 'b']);
      for (var i = 0; i < 40; i++) {
        fav.addRecent(ch('c$i'));
      }
      expect(fav.recents, hasLength(FavRecents.maxRecents));
      expect(fav.recents.first.id, 'c39');
    });

    test('ida y vuelta por JSON', () {
      final fav = FavRecents()
        ..toggleFavorite(ch('a'))
        ..addRecent(ch('b'));
      final restored = FavRecents.fromJson(
        jsonDecode(jsonEncode(fav.toJson())) as Map<String, dynamic>,
      );
      expect(restored.favorites.single.id, 'a');
      expect(restored.recents.single.id, 'b');
    });
  });

  group('LiveSource desde cfg', () {
    test('lee la estructura de la cuenta familiar', () {
      final s = LiveSource.fromCfgJson({
        'id': 'mia',
        'name': 'Mi lista',
        'type': 'xtream',
        'server': 'http://ejemplo.com:8080',
        'user': 'u',
        'pass': 'p',
        'url': '',
        'epgUrl': '',
        'enabled': true,
      });
      expect(s.isXtream, isTrue);
      expect(s.manual, isFalse);
      expect(s.fingerprint, contains('xtream'));
    });
  });
}

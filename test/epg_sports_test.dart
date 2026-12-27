import 'dart:convert';
import 'dart:io';

import 'package:atv_plus/live/epg.dart';
import 'package:atv_plus/live/models.dart';
import 'package:atv_plus/sports/sports.dart';
import 'package:flutter_test/flutter_test.dart';

LiveChannel ch(String name, {String group = '', String epgId = ''}) =>
    LiveChannel(
      id: 'c$name',
      name: name,
      url: 'http://ejemplo/$name',
      logo: '',
      group: group,
      sourceId: 's1',
      epgId: epgId,
    );

void main() {
  group('XMLTV', () {
    final from = DateTime(2026, 12, 27);
    final to = DateTime(2026, 12, 28, 12);
    const xml = '''
<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="espn2.mx"><display-name>ESPN 2</display-name></channel>
  <channel id="canal5.mx"><display-name>Canal 5</display-name><display-name>XHGC</display-name></channel>
  <channel id="otro.mx"><display-name>Otro Canal</display-name></channel>
  <programme start="20261227180000 -0600" stop="20261227200000 -0600" channel="espn2.mx">
    <title>Futbol &amp; más</title><desc>Partido de la jornada</desc>
  </programme>
  <programme start="20261227200000 -0600" stop="20261227220000 -0600" channel="espn2.mx">
    <title>Noticias deportivas</title>
  </programme>
  <programme start="20261227233000 -0600" stop="20261228013000 -0600" channel="canal5.mx">
    <title>Película de medianoche</title>
  </programme>
  <programme start="20261227180000 -0600" stop="20261227200000 -0600" channel="otro.mx">
    <title>No debe guardarse</title>
  </programme>
  <programme start="20261220180000 -0600" stop="20261220200000 -0600" channel="espn2.mx">
    <title>Fuera de ventana</title>
  </programme>
</tv>''';

    XmltvGuide parse() => parseXmltv(
      xml,
      wantIds: {'espn2.mx'},
      wantNames: {normKey('Canal 5')},
      from: from,
      to: to,
    );

    test('solo guarda canales pedidos y la ventana útil', () {
      final g = parse();
      expect(g.programs.keys, containsAll(['espn2.mx', 'canal5.mx']));
      expect(g.programs.containsKey('otro.mx'), isFalse);
      expect(g.programs['espn2.mx']!.length, 2);
    });

    test('empareja por tvg-id y por nombre normalizado', () {
      final g = parse();
      expect(g.forChannel(ch('ESPN2 HD', epgId: 'espn2.mx'))!.length, 2);
      expect(g.forChannel(ch('canal 5'))!.single.title, contains('medianoche'));
      expect(g.forChannel(ch('XHGC'))!.length, 1);
      expect(g.forChannel(ch('Desconocido')), isNull);
    });

    test('fechas con zona horaria y programa que cruza medianoche', () {
      final g = parse();
      final p = g.programs['canal5.mx']!.single;
      // 23:30 -0600 del 27 = 05:30 UTC del 28; dura 2 horas.
      expect(p.start.toUtc(), DateTime.utc(2026, 12, 28, 5, 30));
      expect(p.end.difference(p.start), const Duration(hours: 2));
      final espn = g.programs['espn2.mx']!.first;
      expect(espn.title, 'Futbol & más');
      expect(espn.start.toUtc(), DateTime.utc(2026, 12, 28, 0, 0));
    });

    test('ahora y siguiente, y progreso', () {
      final g = parse();
      final list = g.programs['espn2.mx']!;
      final at = list.first.start.add(const Duration(hours: 1));
      final nn = nowNext(list, at);
      expect(nn.now!.title, 'Futbol & más');
      expect(nn.next!.title, 'Noticias deportivas');
      expect(programProgress(nn.now!, at), closeTo(0.5, 0.01));
      final before = nowNext(
        list,
        list.first.start.subtract(const Duration(hours: 1)),
      );
      expect(before.now, isNull);
      expect(before.next!.title, 'Futbol & más');
    });

    test('bytes gzip se detectan y parsean', () {
      final guide = parseXmltvBytes({
        'bytes': gzip.encode(utf8.encode(xml)),
        'ids': ['espn2.mx'],
        'names': <String>[],
        'from': from.millisecondsSinceEpoch,
        'to': to.millisecondsSinceEpoch,
      });
      expect(guide.programs['espn2.mx']!.length, 2);
    });

    test('url de guía por tipo de fuente', () {
      const xt = LiveSource(
        id: 'x',
        name: 'X',
        type: 'xtream',
        server: 'ejemplo.com:8080/',
        user: 'u u',
        pass: 'p&p',
      );
      expect(
        epgUrlFor(xt),
        'http://ejemplo.com:8080/xmltv.php?username=u+u&password=p%26p',
      );
      const m3u = LiveSource(
        id: 'm',
        name: 'M',
        type: 'm3u',
        url: 'http://x/l.m3u',
      );
      expect(
        epgUrlFor(m3u, m3uTvgUrl: 'http://x/guia.xml.gz'),
        'http://x/guia.xml.gz',
      );
      expect(epgUrlFor(m3u), '');
      const withEpg = LiveSource(
        id: 'm2',
        name: 'M2',
        type: 'm3u',
        url: 'http://x/l.m3u',
        epgUrl: 'http://x/mi-guia.xml',
      );
      expect(
        epgUrlFor(withEpg, m3uTvgUrl: 'http://x/otra.xml'),
        'http://x/mi-guia.xml',
      );
    });
  });

  group('Deportes ESPN', () {
    final data = {
      'leagues': [
        {'name': 'Liga MX'},
      ],
      'events': [
        {
          'id': '123',
          'name': 'América vs Chivas',
          'date': '2026-12-28T01:00Z',
          'competitions': [
            {
              'competitors': [
                {
                  'homeAway': 'home',
                  'score': '2',
                  'team': {
                    'displayName': 'Club América',
                    'shortDisplayName': 'América',
                    'abbreviation': 'AME',
                    'logo': 'http://ejemplo/ame.png',
                  },
                },
                {
                  'homeAway': 'away',
                  'score': '1',
                  'team': {
                    'displayName': 'Chivas',
                    'shortDisplayName': 'Chivas',
                    'abbreviation': 'GDL',
                  },
                },
              ],
              'status': {
                'type': {'state': 'in', 'shortDetail': "67'"},
              },
              'broadcasts': [
                {
                  'names': ['TUDN', 'ViX'],
                },
              ],
            },
          ],
        },
        {
          'id': '124',
          'name': 'Pelea estelar',
          'date': '2026-12-28T04:00:00Z',
          'competitions': [
            {
              'competitors': [
                {
                  'athlete': {'displayName': 'Peleador Uno'},
                },
                {
                  'athlete': {'displayName': 'Peleador Dos'},
                },
              ],
              'status': {
                'type': {'state': 'pre', 'shortDetail': '27/12'},
              },
            },
          ],
        },
      ],
    };

    test('parsea partidos, marcador, estado y televisoras', () {
      final events = SportsClient.parseScoreboard(data, 'soccer/mex.1');
      expect(events.length, 2);
      final ev = events.first;
      expect(ev.league, 'Liga MX');
      expect(ev.live, isTrue);
      expect(ev.home.name, 'Club América');
      expect(ev.home.score, '2');
      expect(ev.away.name, 'Chivas');
      expect(ev.broadcasts, containsAll(['TUDN', 'ViX']));
      expect(ev.start.toUtc(), DateTime.utc(2026, 12, 28, 1, 0));
      // UFC sin local/visitante también se lee.
      expect(events.last.home.name, 'Peleador Uno');
      expect(events.last.state, 'pre');
    });

    test('empareja partido con canal dedicado, guía y televisora', () {
      final ev = SportsClient.parseScoreboard(data, 'soccer/mex.1').first;
      final channels = [
        ch('TUDN HD', group: 'Deportes'),
        ch('América vs Chivas', group: 'Eventos'),
        ch('ESPN 2', group: 'Deportes'),
        ch('Canal 5', group: 'Nacional'),
      ];
      final guide = {
        'ESPN 2': [
          ProgramInfo(
            start: ev.start.subtract(const Duration(minutes: 30)),
            end: ev.start.add(const Duration(hours: 2)),
            title: 'América contra Chivas en vivo',
          ),
        ],
      };
      final matches = channelsFor(ev, channels, guide: (c) => guide[c.name]);
      expect(matches.map((m) => m.channel.name), [
        'América vs Chivas',
        'ESPN 2',
        'TUDN HD',
      ]);
      expect(matches.first.reason, 'Canal del evento');
      expect(matches[1].reason, contains('En la guía'));
      expect(matches.last.reason, 'Lo transmite TUDN');
    });

    test('palabras de equipo sin ruido', () {
      expect(teamWords(const Team(name: 'Club América', short: 'América')), {
        'america',
      });
      expect(teamWords(const Team(name: 'Pumas UNAM', short: 'Pumas')), {
        'pumas',
      });
    });

    test('lucha libre por etiqueta', () {
      expect(promoOfLive('WWE Raw en vivo', 'Deportes'), Promo.wwe);
      expect(promoOfLive('AEW Dynamite', ''), Promo.aew);
      expect(promoOfLive('Canal 5', 'WWE'), Promo.wwe);
      expect(promoOfLive('ESPN', 'Deportes'), isNull);
    });
  });
}

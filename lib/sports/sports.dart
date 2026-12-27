import 'dart:convert';

import 'package:http/http.dart' as http;

import '../live/epg.dart';
import '../live/models.dart';

/// Deportes (Fase 4), como `Sports.kt` en Android: eventos desde la
/// API pública de ESPN (sin clave; no es oficial, puede cambiar),
/// incluyendo qué canales transmiten cada partido. La lucha libre
/// (WWE/AEW) se detecta por etiqueta en tus listas, como
/// `Wrestling.kt`; el catálogo TMDB de funciones y las repeticiones
/// de addons quedan para cuando lleguen los addons.

class League {
  const League(this.path, this.name);
  final String path;
  final String name;
}

/// Ligas de ESPN que se consultan, las mismas de Android. Cuáles se
/// piden sale de `cfg.leagues` de la cuenta familiar; sin cuenta (o
/// sin ajuste) se usan las de fábrica.
const allLeagues = [
  League('soccer/mex.1', 'Liga MX'),
  League('soccer/mex.2', 'Liga de Expansión MX'),
  League('soccer/uefa.champions', 'Champions League'),
  League('soccer/uefa.europa', 'Europa League'),
  League('soccer/concacaf.champions', 'Concacaf Champions'),
  League('soccer/eng.1', 'Premier League'),
  League('soccer/esp.1', 'LaLiga'),
  League('soccer/ita.1', 'Serie A'),
  League('soccer/ger.1', 'Bundesliga'),
  League('soccer/fra.1', 'Ligue 1'),
  League('soccer/usa.1', 'MLS'),
  League('soccer/fifa.friendly', 'Amistosos internacionales'),
  League('football/nfl', 'NFL'),
  League('football/college-football', 'Futbol americano colegial'),
  League('basketball/nba', 'NBA'),
  League('baseball/mlb', 'MLB'),
  League('hockey/nhl', 'NHL'),
  League('mma/ufc', 'UFC'),
];

const defaultLeagues = {
  'soccer/mex.1',
  'soccer/uefa.champions',
  'soccer/uefa.europa',
  'soccer/eng.1',
  'soccer/esp.1',
  'soccer/ita.1',
  'soccer/ger.1',
  'soccer/usa.1',
  'soccer/fifa.friendly',
  'football/nfl',
  'basketball/nba',
  'baseball/mlb',
  'mma/ufc',
};

class Team {
  const Team({
    required this.name,
    this.short = '',
    this.abbr = '',
    this.logo = '',
    this.score = '',
  });

  final String name;
  final String short;
  final String abbr;
  final String logo;
  final String score;
}

class SportEvent {
  const SportEvent({
    required this.id,
    required this.league,
    required this.sport,
    required this.name,
    required this.home,
    required this.away,
    required this.start,
    required this.state,
    this.detail = '',
    this.broadcasts = const [],
  });

  final String id;
  final String league;
  final String sport;
  final String name;
  final Team home;
  final Team away;
  final DateTime start;

  /// `pre` por jugar, `in` en vivo, `post` terminado.
  final String state;
  final String detail;
  final List<String> broadcasts;

  bool get live => state == 'in';
}

/// Un canal que probablemente pasa el evento, y por qué.
class EventChannel {
  const EventChannel(this.channel, this.reason, this.score);
  final LiveChannel channel;
  final String reason;
  final double score;
}

class SportsClient {
  SportsClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const _base = 'https://site.api.espn.com/apis/site/v2/sports';

  /// Partidos de hoy y próximos de las ligas pedidas: en vivo primero,
  /// luego lo que empieza de hace 1 h a dentro de 36 h y lo que
  /// terminó hace menos de 3 h, igual que Android. Una liga que
  /// falla no tumba a las demás.
  Future<List<SportEvent>> events(
    Iterable<String> leagues, {
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    // ESPN agrupa por día del Este de EUA; se piden tres días y se
    // filtra por hora real, como en Android.
    String ymd(DateTime t) {
      final e = t.toUtc().subtract(const Duration(hours: 5));
      return '${e.year}${e.month.toString().padLeft(2, '0')}'
          '${e.day.toString().padLeft(2, '0')}';
    }

    final days = {
      ymd(at.subtract(const Duration(hours: 6))),
      ymd(at),
      ymd(at.add(const Duration(hours: 24))),
    };
    final jobs = <Future<List<SportEvent>>>[
      for (final lg in leagues)
        for (final d in days) _leagueDay(lg, d),
    ];
    final all = (await Future.wait(jobs)).expand((e) => e).toList();
    final seen = <String>{};
    final out = all.where((e) => seen.add(e.id)).where((e) {
      if (e.live) return true;
      if (e.state == 'pre') {
        return !e.start.isBefore(at.subtract(const Duration(hours: 1))) &&
            !e.start.isAfter(at.add(const Duration(hours: 36)));
      }
      return at.difference(e.start) < const Duration(hours: 3);
    }).toList();
    out.sort((a, b) {
      int rank(SportEvent e) => e.live ? 0 : (e.state == 'pre' ? 1 : 2);
      final byRank = rank(a).compareTo(rank(b));
      return byRank != 0 ? byRank : a.start.compareTo(b.start);
    });
    return out;
  }

  Future<List<SportEvent>> _leagueDay(String league, String day) async {
    try {
      final r = await _client
          .get(
            Uri.parse('$_base/$league/scoreboard?dates=$day&lang=es&region=mx'),
            headers: {'User-Agent': 'ATV+ iOS'},
          )
          .timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return const [];
      final data = jsonDecode(utf8.decode(r.bodyBytes, allowMalformed: true));
      return parseScoreboard(data, league);
    } catch (_) {
      return const [];
    }
  }

  /// Lee la respuesta de ESPN. Pura y probada.
  static List<SportEvent> parseScoreboard(dynamic data, String path) {
    if (data is! Map) return const [];
    String s(Map<dynamic, dynamic> o, String k) => o[k]?.toString() ?? '';
    List<Map<dynamic, dynamic>> objs(dynamic v) =>
        v is List ? v.whereType<Map<dynamic, dynamic>>().toList() : const [];

    var leagueName = '';
    final leagues = objs(data['leagues']);
    if (leagues.isNotEmpty) leagueName = s(leagues.first, 'name');
    if (leagueName.isEmpty) {
      leagueName =
          allLeagues
              .where((l) => l.path == path)
              .map((l) => l.name)
              .firstOrNull ??
          '';
    }
    final sport = path.split('/').first;
    final out = <SportEvent>[];
    for (final ev in objs(data['events'])) {
      final comps = objs(ev['competitions']);
      if (comps.isEmpty) continue;
      final comp = comps.first;
      final cs = objs(comp['competitors']);

      Team? teamOf(Map<dynamic, dynamic> c) {
        final t = c['team'] is Map
            ? c['team'] as Map<dynamic, dynamic>
            : c['athlete'] is Map
            ? c['athlete'] as Map<dynamic, dynamic>
            : null;
        if (t == null) return null;
        var logo = s(t, 'logo');
        if (logo.isEmpty) {
          final logos = objs(t['logos']);
          if (logos.isNotEmpty) logo = s(logos.first, 'href');
        }
        if (logo.isEmpty && t['flag'] is Map) {
          logo = s(t['flag'] as Map<dynamic, dynamic>, 'href');
        }
        final name = s(t, 'displayName').isNotEmpty
            ? s(t, 'displayName')
            : s(t, 'fullName');
        if (name.isEmpty) return null;
        return Team(
          name: name,
          short: s(t, 'shortDisplayName').isNotEmpty
              ? s(t, 'shortDisplayName')
              : s(t, 'shortName'),
          abbr: s(t, 'abbreviation'),
          logo: logo,
          score: s(c, 'score'),
        );
      }

      Team? side(String homeAway, int fallback) {
        for (final c in cs) {
          if (s(c, 'homeAway') == homeAway) return teamOf(c);
        }
        // Peleas (UFC) y otros: competidores sin local/visitante.
        return cs.length > fallback ? teamOf(cs[fallback]) : null;
      }

      final home = side('home', 0);
      final away = side('away', 1);
      if (home == null || away == null) continue;
      final start = parseEspnDate(s(ev, 'date'));
      if (start == null) continue;

      final status = comp['status'] is Map
          ? comp['status'] as Map<dynamic, dynamic>
          : ev['status'] is Map
          ? ev['status'] as Map<dynamic, dynamic>
          : null;
      final type = status?['type'] is Map
          ? status!['type'] as Map<dynamic, dynamic>
          : null;
      final broadcasts = <String>{};
      for (final b in objs(comp['broadcasts'])) {
        final names = b['names'];
        if (names is List) {
          broadcasts.addAll(names.map((n) => n.toString()));
        }
      }
      for (final g in objs(comp['geoBroadcasts'])) {
        final media = g['media'];
        if (media is Map) {
          final short = s(media, 'shortName');
          if (short.isNotEmpty) broadcasts.add(short);
        }
      }
      out.add(
        SportEvent(
          id: s(ev, 'id'),
          league: leagueName,
          sport: sport,
          name: s(ev, 'name'),
          home: home,
          away: away,
          start: start,
          state: type == null || s(type, 'state').isEmpty
              ? 'pre'
              : s(type, 'state'),
          detail: type == null
              ? ''
              : s(type, 'shortDetail').isNotEmpty
              ? s(type, 'shortDetail')
              : s(type, 'detail'),
          broadcasts: broadcasts.toList(),
        ),
      );
    }
    return out;
  }

  /// Fecha de ESPN: a veces viene sin segundos («2026-12-27T01:00Z»).
  static DateTime? parseEspnDate(String raw) {
    if (raw.isEmpty) return null;
    var v = raw;
    if (v.length == 17 && v.endsWith('Z')) {
      v = '${v.substring(0, 16)}:00Z';
    }
    return DateTime.tryParse(v)?.toLocal();
  }
}

// ---------------- emparejar partido con canales ----------------

const _teamStop = {
  'club',
  'fc',
  'cf',
  'cd',
  'sc',
  'ac',
  'afc',
  'deportivo',
  'de',
  'del',
  'la',
  'el',
  'los',
  'las',
  'real',
  'atletico',
  'united',
  'city',
  'the',
  'vs',
  'sad',
  'unam',
  'us',
  'fk',
  'sk',
  'cp',
  'rc',
  'ca',
};

final _sportsRx = RegExp(
  r'deport|sport|espn|fox ?sports|tudn|dazn|bein|sky ?sports|tnt ?sports|'
  r'claro ?sports|afizzionados|gol|futbol|fútbol|nfl|nba|mlb|nhl|ufc|ppv|'
  r'event|liga|champions|tyc|win ?sports|directv ?sports|vix|paramount|'
  r'star\+|movistar|eurosport|dsports|apple ?tv',
  caseSensitive: false,
);

/// Palabras que identifican a un equipo: «Club América» → {america},
/// «Pumas UNAM» → {pumas}. Igual que Android.
Set<String> teamWords(Team t) {
  final out = <String>{};
  for (final n in [t.name, t.short]) {
    out.addAll(
      normWords(n).where((w) => w.length >= 3 && !_teamStop.contains(w)),
    );
  }
  if (t.abbr.length >= 3) out.add(t.abbr.toLowerCase());
  return out;
}

bool _hasTeam(List<String> words, Set<String> team) => team.any(
  (tw) => words.any(
    (w) => w == tw || (tw.length >= 5 && w.startsWith(tw.substring(0, 5))),
  ),
);

/// Clave de canal en vivo para comparar con la televisora que anuncia
/// ESPN: nombre normalizado sin marcas de calidad ni país.
String liveKey(String name) {
  var k = normKey(name);
  for (final suffix in ['fhd', 'uhd', 'hd', 'sd', '4k', 'mx', 'us', 'es']) {
    if (k.length > suffix.length + 2 && k.endsWith(suffix)) {
      k = k.substring(0, k.length - suffix.length);
    }
  }
  return k;
}

/// ¿Este canal corresponde al partido? Motivo y puntuación, como
/// `scoreFor` en Android: canal dedicado (los dos equipos, o uno con
/// «vs»/evento) vale más que el canal que lo transmite según ESPN.
({String reason, double score})? scoreFor(
  SportEvent ev,
  String name,
  String group,
) {
  final h = teamWords(ev.home);
  final a = teamWords(ev.away);
  final w = normWords(name);
  final hh = _hasTeam(w, h);
  final aa = _hasTeam(w, a);
  if (hh && aa) return (reason: 'Canal del evento', score: 3.0);
  if ((hh || aa) &&
      (_sportsRx.hasMatch(group) ||
          RegExp(
            r'\bvs\b|\bx\b|@|event|ppv',
            caseSensitive: false,
          ).hasMatch(name))) {
    return (reason: 'Canal del evento', score: 2.5);
  }
  final k = liveKey(name);
  for (final b in ev.broadcasts) {
    final bk = normKey(b);
    if (bk.length < 2) continue;
    if (k == bk ||
        (bk.length >= 3 && k.startsWith(bk) && k.length - bk.length <= 3)) {
      return (reason: 'Lo transmite $b', score: 1.0);
    }
  }
  return null;
}

/// Canales de tus listas que probablemente pasan el evento, en orden:
/// canal dedicado, canal que lo trae en la guía a esa hora, y canal
/// que lo transmite según ESPN. [guide] da los programas de un canal
/// si hay guía cargada.
List<EventChannel> channelsFor(
  SportEvent ev,
  List<LiveChannel> channels, {
  List<ProgramInfo>? Function(LiveChannel ch)? guide,
}) {
  final h = teamWords(ev.home);
  final a = teamWords(ev.away);
  final out = <EventChannel>[];
  for (final ch in channels) {
    final sc = scoreFor(ev, ch.name, ch.group);
    if (sc != null && sc.score >= 2.5) {
      out.add(EventChannel(ch, sc.reason, sc.score));
      continue;
    }
    final programs = guide?.call(ch);
    if (programs != null) {
      ProgramInfo? hit;
      for (final p in programs) {
        if (!p.start.isAfter(ev.start.add(const Duration(minutes: 30))) &&
            !p.end.isBefore(ev.start) &&
            (_hasTeam(normWords(p.title), h) ||
                _hasTeam(normWords(p.title), a))) {
          hit = p;
          break;
        }
      }
      if (hit != null) {
        out.add(EventChannel(ch, 'En la guía: ${hit.title}', 2.0));
        continue;
      }
    }
    if (sc != null) out.add(EventChannel(ch, sc.reason, sc.score));
  }
  out.sort((x, y) => y.score.compareTo(x.score));
  return out;
}

// ---------------- lucha libre en vivo ----------------

enum Promo { wwe, aew }

final _wweLive = RegExp(
  r'\bWWE\b|\bWWF\b|smack ?down|monday night raw|\bNXT\b|wrestlemania|'
  r'summerslam|royal rumble',
  caseSensitive: false,
);
final _aewLive = RegExp(r'\bAEW\b|\bROH\b|ring of honor', caseSensitive: false);

/// ¿De qué empresa es este canal en vivo? Como `promoOfLive` en
/// Android (AEW primero en el nombre, luego WWE, luego el grupo).
Promo? promoOfLive(String name, String group) {
  if (_aewLive.hasMatch(name)) return Promo.aew;
  if (_wweLive.hasMatch(name)) return Promo.wwe;
  if (_aewLive.hasMatch(group)) return Promo.aew;
  if (_wweLive.hasMatch(group)) return Promo.wwe;
  return null;
}

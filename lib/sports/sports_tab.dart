import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../live/epg.dart';
import '../live/live_catalog.dart';
import '../live/live_store.dart';
import '../live/live_tab.dart';
import '../live/models.dart';
import 'sports.dart';

/// Pestaña «Deportes» (Fase 4): partidos de hoy y próximos desde la
/// API pública de ESPN (sin clave), agrupados por liga, con canales
/// de tus listas que probablemente los pasan. Abajo, lucha libre
/// (WWE/AEW) detectada en tus canales en vivo.
class SportsTab extends StatefulWidget {
  const SportsTab({super.key, required this.state});

  final AppState state;

  @override
  State<SportsTab> createState() => _SportsTabState();
}

class _SportsTabState extends State<SportsTab> {
  final _client = SportsClient();
  final _store = LiveStore();
  final _epg = EpgService();

  List<SportEvent> _events = const [];
  List<LiveChannel> _channels = const [];
  Map<String, LiveSource> _sourceById = const {};
  Map<String, String> _tvgBySource = const {};
  bool _loading = true;
  bool _channelsLoading = false;
  String? _error;

  String get _profileId => widget.state.profile?.id ?? 'sin-cuenta';

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onAppState);
    _load();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onAppState);
    super.dispose();
  }

  void _onAppState() {
    // Llegaron las listas de la cuenta: se cargan los canales para
    // emparejar partidos y lucha libre.
    if (_channels.isEmpty && !_channelsLoading) {
      unawaited(_loadChannels());
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final leagues = widget.state.leagues.isEmpty
          ? defaultLeagues
          : widget.state.leagues;
      final events = await _client.events(leagues);
      if (!mounted) return;
      setState(() {
        _events = events;
        _loading = false;
        _error = events.isEmpty
            ? 'No hay partidos hoy en tus ligas, o ESPN no respondió. '
                  'Toca ↻ para intentar otra vez.'
            : null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'No se pudieron cargar los partidos. Revisa tu conexión.';
      });
    }
    unawaited(_loadChannels());
  }

  Future<void> _loadChannels() async {
    if (_channelsLoading) return;
    _channelsLoading = true;
    try {
      final manual = await _store.loadManualSources();
      final sources = [...widget.state.sources, ...manual];
      final channels = <LiveChannel>[];
      final byId = <String, LiveSource>{};
      final tvg = <String, String>{};
      for (final source in sources) {
        byId[source.id] = source;
        try {
          final r = await LiveCatalog.load(source);
          channels.addAll(r.channels);
          tvg[source.id] = r.tvgUrl;
        } catch (_) {
          // Una lista caída no bloquea Deportes ni a las demás.
        }
      }
      if (!mounted) return;
      setState(() {
        _channels = channels;
        _sourceById = byId;
        _tvgBySource = tvg;
      });
    } finally {
      _channelsLoading = false;
    }
  }

  Future<void> _openEvent(SportEvent ev) async {
    if (_channels.isEmpty) {
      await _loadChannels();
      if (!mounted) return;
    }
    // Guías de las fuentes con canales, para emparejar por programa.
    final guides = <String, XmltvGuide?>{};
    final bySource = <String, List<LiveChannel>>{};
    for (final ch in _channels) {
      bySource.putIfAbsent(ch.sourceId, () => []).add(ch);
    }
    await Future.wait([
      for (final entry in bySource.entries)
        if (_sourceById[entry.key] != null)
          _epg
              .guideFor(
                _sourceById[entry.key]!,
                entry.value,
                m3uTvgUrl: _tvgBySource[entry.key] ?? '',
              )
              .then((g) => guides[entry.key] = g),
    ]);
    if (!mounted) return;
    final matches = channelsFor(
      ev,
      _channels,
      guide: (ch) => guides[ch.sourceId]?.forChannel(ch),
    );
    if (matches.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ningún canal de tus listas parece pasar este partido.',
          ),
        ),
      );
      return;
    }
    final chosen = await showModalBottomSheet<EventChannel>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                '${ev.home.name} vs ${ev.away.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                ev.live
                    ? 'En vivo · ${ev.detail}'
                    : '${ev.league} · ${_when(ev.start)}',
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: matches.length,
                itemBuilder: (context, i) {
                  final m = matches[i];
                  return ListTile(
                    leading: const Icon(Icons.live_tv_outlined),
                    title: Text(
                      m.channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      m.reason,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.of(context).pop(m),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    final list = matches.map((m) => m.channel).toList();
    await _play(list, list.indexOf(chosen.channel));
  }

  Future<void> _play(List<LiveChannel> list, int index) async {
    final ch = list[index];
    final fav = await _store.loadFavRecents(_profileId);
    fav.addRecent(ch);
    await _store.saveFavRecents(_profileId, fav);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LivePlayerScreen(
          channels: list,
          index: index,
          source: _sourceById[ch.sourceId],
          onChannelPlayed: (played) async {
            final f = await _store.loadFavRecents(_profileId);
            f.addRecent(played);
            await _store.saveFavRecents(_profileId, f);
          },
        ),
      ),
    );
  }

  String _when(DateTime t) {
    final now = DateTime.now();
    final hh =
        '${t.hour.toString().padLeft(2, '0')}:'
        '${t.minute.toString().padLeft(2, '0')}';
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(t.year, t.month, t.day);
    if (day == today) return 'Hoy $hh';
    if (day == today.add(const Duration(days: 1))) return 'Mañana $hh';
    return '${t.day}/${t.month} $hh';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Cargando partidos…'),
          ],
        ),
      );
    }
    final wrestling = _channels
        .where((c) => promoOfLive(c.name, c.group) != null)
        .toList();
    // Agrupados por liga, en vivo primero dentro de cada grupo (el
    // orden general ya viene de SportsClient).
    final byLeague = <String, List<SportEvent>>{};
    for (final ev in _events) {
      byLeague.putIfAbsent(ev.league, () => []).add(ev);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Partidos de hoy',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'Actualizar partidos',
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.white70),
              ),
            ),
          for (final entry in byLeague.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                entry.key,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: Colors.white70,
                ),
              ),
            ),
            for (final ev in entry.value) _eventTile(ev),
          ],
          if (wrestling.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 24, 16, 4),
              child: Text(
                'Lucha libre en tus listas',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: Colors.white70,
                ),
              ),
            ),
            for (final ch in wrestling.take(30))
              ListTile(
                leading: Chip(
                  label: Text(
                    promoOfLive(ch.name, ch.group) == Promo.wwe ? 'WWE' : 'AEW',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                title: Text(
                  ch.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  ch.group,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.play_arrow),
                onTap: () => _play(wrestling, wrestling.indexOf(ch)),
              ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _eventTile(SportEvent ev) {
    final showScore = ev.live || ev.state == 'post' || ev.home.score.isNotEmpty;
    return ListTile(
      leading: SizedBox(
        width: 64,
        child: ev.live
            ? const Chip(
                label: Text('EN VIVO'),
                visualDensity: VisualDensity.compact,
                backgroundColor: Colors.red,
              )
            : Text(
                ev.state == 'post' ? 'Final' : _when(ev.start),
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
      ),
      title: Row(
        children: [
          _TeamLogo(url: ev.home.logo),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              ev.home.short.isEmpty ? ev.home.name : ev.home.short,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (showScore)
            Text(
              '${ev.home.score} – ${ev.away.score}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            )
          else
            const Text('vs', style: TextStyle(color: Colors.white54)),
          Expanded(
            child: Text(
              ev.away.short.isEmpty ? ev.away.name : ev.away.short,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
            ),
          ),
          const SizedBox(width: 6),
          _TeamLogo(url: ev.away.logo),
        ],
      ),
      subtitle: Text(
        [
          if (ev.detail.isNotEmpty) ev.detail,
          if (ev.broadcasts.isNotEmpty) ev.broadcasts.join(' · '),
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _openEvent(ev),
    );
  }
}

class _TeamLogo extends StatelessWidget {
  const _TeamLogo({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return const SizedBox(width: 24, height: 24);
    return Image.network(
      url,
      width: 24,
      height: 24,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => const SizedBox(width: 24, height: 24),
    );
  }
}

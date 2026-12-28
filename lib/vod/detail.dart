import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../addons/addons.dart';
import '../addons/sources.dart';
import '../app_state.dart';
import '../live/live_store.dart';
import '../live/models.dart';
import '../live/xtream.dart';
import 'library_store.dart';
import 'models.dart';
import 'tmdb.dart';

String profileIdOf(AppState state) => state.profile?.id ?? 'sin-cuenta';

/// Busca la fuente de un título entre las de la cuenta y las manuales.
Future<LiveSource?> resolveSource(AppState state, VodItem item) async {
  for (final s in state.sources) {
    if (s.id == item.sourceId) return s;
  }
  final manual = await LiveStore().loadManualSources();
  for (final s in manual) {
    if (s.id == item.sourceId) return s;
  }
  return null;
}

Future<TmdbClient> tmdbFor(AppState state) async {
  var key = state.tmdbKey;
  if (key.isEmpty) key = await VodStore().loadLocalTmdbKey();
  return TmdbClient(key, lang: state.lang);
}

/// Póster con respaldo (inicial del título) si no hay imagen o falla.
class Poster extends StatelessWidget {
  const Poster({super.key, required this.url, required this.title});

  final String url;
  final String title;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: const Color(0xFF23232E),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
      ),
    );
    if (url.isEmpty) return fallback;
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallback,
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : fallback,
    );
  }
}

/// Ficha de película o serie: datos del proveedor y de TMDB (si hay
/// clave), reproducir/reanudar, Mi lista, temporadas y episodios.
class VodDetailScreen extends StatefulWidget {
  const VodDetailScreen({
    super.key,
    required this.state,
    required this.item,
    this.source,
    this.resumeEntry,
  });

  final AppState state;
  final VodItem item;
  final LiveSource? source;

  /// Entrada de Seguir viendo desde la que se abrió, si aplica.
  final ProgressEntry? resumeEntry;

  @override
  State<VodDetailScreen> createState() => _VodDetailScreenState();
}

class _VodDetailScreenState extends State<VodDetailScreen> {
  final _store = VodStore();
  ProfileLibrary _lib = ProfileLibrary();
  VodInfo _info = const VodInfo();
  List<Episode> _episodes = const [];
  bool _loadingEpisodes = false;
  String? _episodesError;
  int? _season;

  VodItem get item => widget.item;
  bool get _isSeries => item.kind == VodKind.series;

  @override
  void initState() {
    super.initState();
    _episodes = item.episodes;
    _init();
  }

  Future<void> _init() async {
    _lib = await _store.loadLibrary(profileIdOf(widget.state));
    if (mounted) setState(() {});
    final source = widget.source ?? await resolveSource(widget.state, item);
    // Datos del proveedor Xtream.
    if (source != null && source.isXtream && item.xtId != 0) {
      final client = XtreamClient(source);
      if (_isSeries) {
        if (_episodes.isEmpty) {
          setState(() => _loadingEpisodes = true);
          try {
            final result = await client.seriesInfo(item);
            if (!mounted) return;
            setState(() {
              _info = result.info.merge(_info);
              _episodes = result.episodes;
              _loadingEpisodes = false;
              if (_episodes.isEmpty) {
                _episodesError = 'Esta serie no trae episodios en la lista.';
              }
            });
          } catch (_) {
            if (!mounted) return;
            setState(() {
              _loadingEpisodes = false;
              _episodesError =
                  'No se pudieron cargar los episodios. Revisa tu conexión '
                  'o la lista.';
            });
          }
        }
      } else {
        final info = await client.vodInfo(item.xtId);
        if (mounted) setState(() => _info = info.merge(_info));
      }
    }
    // Enriquecer con TMDB si hay clave (cuenta o ajuste local).
    final tmdb = await tmdbFor(widget.state);
    final tmdbInfo = await tmdb.infoFor(item);
    if (tmdbInfo != null && mounted) {
      setState(() => _info = _info.merge(tmdbInfo));
    }
  }

  List<int> get _seasons {
    final seen = <int>{};
    for (final e in _episodes) {
      seen.add(e.season);
    }
    return seen.toList()..sort();
  }

  ProgressEntry? get _resume {
    final entry = widget.resumeEntry;
    if (entry != null && entry.inProgress) return entry;
    final local = _lib.progressFor(item.histKey());
    if (local != null && local.inProgress) return local;
    // Serie: el episodio en progreso más reciente de esta serie.
    ProgressEntry? best;
    for (final e in _lib.progress) {
      if (e.group == item.favKey || e.key.startsWith('${item.histKey()}:')) {
        if (e.inProgress && (best == null || e.at > best.at)) best = e;
      }
    }
    return best;
  }

  Future<void> _toggleMyList() async {
    setState(() => _lib.toggleMyList(item));
    await _store.saveLibrary(profileIdOf(widget.state), _lib);
  }

  Future<void> _playMovie({int resumeMs = 0}) async {
    if (item.url.isEmpty) {
      _snack('Este título no trae dirección para reproducir en tu lista.');
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodPlayerScreen(
          state: widget.state,
          item: item,
          title: item.displayTitle,
          url: item.url,
          histKey: item.histKey(),
          resumeMs: resumeMs,
        ),
      ),
    );
    await _reloadLib();
  }

  Future<void> _playAddonUrl(
    String url,
    Map<String, String> headers, {
    int resumeMs = 0,
    Episode? episode,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodPlayerScreen(
          state: widget.state,
          item: item,
          title: episode == null
              ? item.displayTitle
              : '${item.displayTitle} · ${episode.label}',
          url: url,
          headers: headers,
          histKey: episode == null
              ? item.histKey()
              : item.histKey(season: episode.season, episode: episode.number),
          resumeMs: resumeMs,
          season: episode?.season,
          episode: episode?.number,
          episodeId: episode?.id ?? '',
        ),
      ),
    );
    await _reloadLib();
  }

  List<String> get _movieAddonIds => Addons.movieIds(
    _info.tmdbId != 0 ? _info.tmdbId : item.tmdbId,
    _info.imdbId,
  );

  Future<void> _playEpisode(Episode episode, {int resumeMs = 0}) async {
    final index = _episodes.indexWhere((e) => e.id == episode.id);
    final next = index >= 0 && index + 1 < _episodes.length
        ? _episodes[index + 1]
        : null;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodPlayerScreen(
          state: widget.state,
          item: item,
          title: '${item.displayTitle} · ${episode.label}',
          url: episode.url,
          histKey: item.histKey(
            season: episode.season,
            episode: episode.number,
          ),
          resumeMs: resumeMs,
          season: episode.season,
          episode: episode.number,
          episodeId: episode.id,
          onNext: next == null
              ? null
              : (context) {
                  Navigator.of(context).pop();
                  _playEpisode(next);
                },
        ),
      ),
    );
    await _reloadLib();
  }

  Future<void> _reloadLib() async {
    _lib = await _store.loadLibrary(profileIdOf(widget.state));
    if (mounted) setState(() {});
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final backdrop = _info.backdrop.isNotEmpty ? _info.backdrop : item.poster;
    final poster = _info.poster.isNotEmpty ? _info.poster : item.poster;
    final resume = _resume;
    final meta = <String>[
      if (item.year != null) '${item.year}',
      if (_info.duration.isNotEmpty) _info.duration,
      if (_info.genre.isNotEmpty) _info.genre,
      if (_info.rating > 0) '★ ${_info.rating.toStringAsFixed(1)}',
      item.group,
    ].join(' · ');
    final season = _season ?? (_seasons.isEmpty ? null : _seasons.first);
    final visibleEpisodes = season == null
        ? _episodes
        : _episodes.where((e) => e.season == season).toList();

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 240,
            pinned: true,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  Poster(url: backdrop, title: item.displayTitle),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xFF0B0B0F)],
                        stops: [0.4, 1],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 96,
                          height: 144,
                          child: Poster(url: poster, title: item.displayTitle),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.displayTitle,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              meta,
                              style: const TextStyle(color: Colors.white70),
                            ),
                            if (_info.director.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                _isSeries
                                    ? 'Creada por: ${_info.director}'
                                    : 'Dirección: ${_info.director}',
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _isSeries
                              ? (_episodes.isEmpty
                                    ? null
                                    : () => _playFromResume(resume))
                              : () => _playMovie(resumeMs: resume?.posMs ?? 0),
                          icon: const Icon(Icons.play_arrow),
                          label: Text(
                            resume != null
                                ? 'Seguir viendo (${resume.percent.round()}%)'
                                : 'Reproducir',
                          ),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        onPressed: _toggleMyList,
                        icon: Icon(
                          _lib.inMyList(item) ? Icons.check : Icons.add,
                        ),
                        label: const Text('Mi lista'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ],
                  ),
                  if (resume != null && !_isSeries)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: () => _playMovie(),
                        child: const Text('Ver desde el principio'),
                      ),
                    ),
                  if (_info.plot.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(
                      _info.plot,
                      style: const TextStyle(
                        color: Colors.white70,
                        height: 1.4,
                      ),
                    ),
                  ],
                  if (_info.cast.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Text(
                      'Reparto: ${_info.cast}',
                      style: const TextStyle(color: Colors.white60),
                    ),
                  ],
                  if (!_isSeries)
                    AddonSourcesSection(
                      state: widget.state,
                      type: 'movie',
                      ids: _movieAddonIds,
                      onPlay: (url, headers) => _playAddonUrl(
                        url,
                        headers,
                        resumeMs: resume?.posMs ?? 0,
                      ),
                    ),
                  if (_isSeries) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'Episodios',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_loadingEpisodes)
                      const Center(child: CircularProgressIndicator())
                    else if (_episodesError != null)
                      Text(
                        _episodesError!,
                        style: const TextStyle(color: Colors.white70),
                      )
                    else ...[
                      if (_seasons.length > 1)
                        SizedBox(
                          height: 44,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: [
                              for (final s in _seasons)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text('Temporada $s'),
                                    selected: season == s,
                                    onSelected: (_) =>
                                        setState(() => _season = s),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      for (final episode in visibleEpisodes)
                        _episodeTile(episode),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _playFromResume(ProgressEntry? resume) {
    if (resume?.season != null && resume?.episode != null) {
      for (final e in _episodes) {
        if (e.season == resume!.season && e.number == resume.episode) {
          _playEpisode(e, resumeMs: resume.posMs);
          return;
        }
      }
    }
    if (_episodes.isNotEmpty) _playEpisode(_episodes.first);
  }

  Widget _episodeTile(Episode episode) {
    final histKey = item.histKey(
      season: episode.season,
      episode: episode.number,
    );
    final progress = _lib.progressFor(histKey);
    final seen =
        _lib.isSeen(histKey) ||
        (progress != null && progress.percent >= 95) ||
        (widget
                    .state
                    .syncedLibraries[profileIdOf(widget.state)]
                    ?.seen[histKey] ??
                0) >
            0;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 72,
          height: 44,
          child: Poster(url: episode.poster, title: episode.label),
        ),
      ),
      title: Text(
        '${episode.number}. ${episode.title}',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          episode.label,
          if (episode.durationSec > 0)
            '${(episode.durationSec / 60).round()} min',
          if (progress != null && progress.inProgress)
            'Visto ${progress.percent.round()}%',
          if (seen) 'Visto ✓',
        ].join(' · '),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Fuentes de addons',
            icon: const Icon(Icons.extension_outlined),
            onPressed: () => showEpisodeAddonSources(
              context,
              state: widget.state,
              title: '${item.displayTitle} · ${episode.label}',
              ids: Addons.episodeIds(
                _info.tmdbId != 0 ? _info.tmdbId : item.tmdbId,
                _info.imdbId,
                episode.season,
                episode.number,
              ),
              onPlay: (url, headers) => _playAddonUrl(
                url,
                headers,
                episode: episode,
                resumeMs: progress != null && progress.inProgress
                    ? progress.posMs
                    : 0,
              ),
            ),
          ),
          IconButton(
            tooltip: seen ? 'Marcar como no visto' : 'Marcar como visto',
            icon: Icon(
              seen ? Icons.check_circle : Icons.check_circle_outline,
              color: seen ? Colors.greenAccent : null,
            ),
            onPressed: () async {
              setState(() => _lib.setSeen(histKey, !seen));
              await _store.saveLibrary(profileIdOf(widget.state), _lib);
            },
          ),
        ],
      ),
      onTap: () => _playEpisode(
        episode,
        resumeMs: progress != null && progress.inProgress ? progress.posMs : 0,
      ),
    );
  }
}

/// Reproductor VOD con media_kit: reanuda posición, guarda progreso
/// por perfil y ofrece siguiente episodio.
class VodPlayerScreen extends StatefulWidget {
  const VodPlayerScreen({
    super.key,
    required this.state,
    required this.item,
    required this.title,
    required this.url,
    required this.histKey,
    this.headers = const {},
    this.resumeMs = 0,
    this.season,
    this.episode,
    this.episodeId = '',
    this.onNext,
  });

  final AppState state;
  final VodItem item;
  final String title;
  final String url;
  final Map<String, String> headers;
  final String histKey;
  final int resumeMs;
  final int? season;
  final int? episode;
  final String episodeId;
  final void Function(BuildContext context)? onNext;

  @override
  State<VodPlayerScreen> createState() => _VodPlayerScreenState();
}

class _VodPlayerScreenState extends State<VodPlayerScreen> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  bool _fullscreen = false;
  bool _showControls = true;
  bool _seeked = false;
  String? _playError;
  Timer? _hideTimer;
  Timer? _saveTimer;
  StreamSubscription<Duration>? _durationSub;

  @override
  void initState() {
    super.initState();
    _player.stream.error.listen((e) {
      if (mounted && e.isNotEmpty) {
        setState(
          () => _playError =
              'No se pudo reproducir este título. Puede estar caído o '
              'tu lista llegó al límite de conexiones.',
        );
      }
    });
    _durationSub = _player.stream.duration.listen((duration) async {
      if (!_seeked && widget.resumeMs > 0 && duration.inMilliseconds > 0) {
        _seeked = true;
        await _player.seek(Duration(milliseconds: widget.resumeMs));
      }
    });
    _player.open(Media(widget.url, httpHeaders: widget.headers));
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      _saveProgress();
    });
    _armHideTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _saveTimer?.cancel();
    _durationSub?.cancel();
    _saveProgress();
    _player.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _saveProgress() async {
    final pos = _player.state.position.inMilliseconds;
    final dur = _player.state.duration.inMilliseconds;
    if (pos <= 0 || dur <= 0) return;
    final store = VodStore();
    final profileId = profileIdOf(widget.state);
    final lib = await store.loadLibrary(profileId);
    lib.saveProgress(
      ProgressEntry(
        key: widget.histKey,
        kind: widget.item.kind,
        title: widget.item.displayTitle,
        poster: widget.item.poster,
        posMs: pos,
        durMs: dur,
        at: DateTime.now().millisecondsSinceEpoch,
        tmdbId: widget.item.tmdbId,
        season: widget.season,
        episode: widget.episode,
        item: widget.item,
        episodeId: widget.episodeId,
      ),
    );
    if (pos * 100.0 / dur >= 95) lib.setSeen(widget.histKey, true);
    await store.saveLibrary(profileId, lib);
  }

  void _armHideTimer() {
    _hideTimer?.cancel();
    setState(() => _showControls = true);
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showControls = false);
    });
  }

  Future<void> _toggleFullscreen() async {
    setState(() => _fullscreen = !_fullscreen);
    if (_fullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _armHideTimer,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Video(controller: _controller, controls: NoVideoControls),
            StreamBuilder<bool>(
              stream: _player.stream.buffering,
              builder: (context, snap) => snap.data == true
                  ? const Center(child: CircularProgressIndicator())
                  : const SizedBox.shrink(),
            ),
            if (_playError != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.movie_outlined, size: 52),
                      const SizedBox(height: 14),
                      Text(_playError!, textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () {
                          setState(() => _playError = null);
                          _player.open(
                            Media(widget.url, httpHeaders: widget.headers),
                          );
                        },
                        icon: const Icon(Icons.refresh),
                        label: const Text('Intentar otra vez'),
                      ),
                    ],
                  ),
                ),
              ),
            AnimatedOpacity(
              opacity: _showControls ? 1 : 0,
              duration: const Duration(milliseconds: 250),
              child: IgnorePointer(
                ignoring: !_showControls,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black54,
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black54,
                      ],
                      stops: [0, 0.25, 0.75, 1],
                    ),
                  ),
                  child: SafeArea(
                    child: Column(
                      children: [
                        Row(
                          children: [
                            IconButton(
                              tooltip: 'Volver',
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(Icons.arrow_back),
                            ),
                            Expanded(
                              child: Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            if (widget.onNext != null)
                              TextButton.icon(
                                onPressed: () => widget.onNext!(context),
                                icon: const Icon(Icons.skip_next),
                                label: const Text('Siguiente'),
                              ),
                          ],
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Retroceder 10 segundos',
                              iconSize: 36,
                              onPressed: () {
                                _player.seek(
                                  _player.state.position -
                                      const Duration(seconds: 10),
                                );
                                _armHideTimer();
                              },
                              icon: const Icon(Icons.replay_10),
                            ),
                            const SizedBox(width: 12),
                            StreamBuilder<bool>(
                              stream: _player.stream.playing,
                              builder: (context, snap) => IconButton(
                                tooltip: snap.data == true
                                    ? 'Pausa'
                                    : 'Reproducir',
                                iconSize: 52,
                                onPressed: () {
                                  _player.playOrPause();
                                  _armHideTimer();
                                },
                                icon: Icon(
                                  snap.data == true
                                      ? Icons.pause_circle_filled
                                      : Icons.play_circle_filled,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            IconButton(
                              tooltip: 'Adelantar 10 segundos',
                              iconSize: 36,
                              onPressed: () {
                                _player.seek(
                                  _player.state.position +
                                      const Duration(seconds: 10),
                                );
                                _armHideTimer();
                              },
                              icon: const Icon(Icons.forward_10),
                            ),
                          ],
                        ),
                        StreamBuilder<Duration>(
                          stream: _player.stream.position,
                          builder: (context, snap) {
                            final pos = snap.data ?? Duration.zero;
                            final dur = _player.state.duration;
                            final maxMs = dur.inMilliseconds > 0
                                ? dur.inMilliseconds.toDouble()
                                : 1.0;
                            return Row(
                              children: [
                                const SizedBox(width: 16),
                                Text(_fmt(pos)),
                                Expanded(
                                  child: Slider(
                                    value: pos.inMilliseconds.toDouble().clamp(
                                      0,
                                      maxMs,
                                    ),
                                    max: maxMs,
                                    onChanged: (v) {
                                      _player.seek(
                                        Duration(milliseconds: v.round()),
                                      );
                                      _armHideTimer();
                                    },
                                  ),
                                ),
                                Text(_fmt(dur)),
                                IconButton(
                                  tooltip: _fullscreen
                                      ? 'Salir de pantalla completa'
                                      : 'Pantalla completa',
                                  onPressed: _toggleFullscreen,
                                  icon: Icon(
                                    _fullscreen
                                        ? Icons.fullscreen_exit
                                        : Icons.fullscreen,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

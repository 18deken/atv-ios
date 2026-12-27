import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../live/live_store.dart';
import '../live/models.dart';
import 'catalog.dart';
import 'detail.dart';
import 'library_store.dart';
import 'models.dart';

/// Inicio (Fase 3): Seguir viendo y Mi lista del perfil (juntando lo
/// local con lo ya sincronizado de Android) y recientes de la lista
/// activa. Si no hay listas, lo dice sin simular contenido.
class VodHomeTab extends StatefulWidget {
  const VodHomeTab({super.key, required this.state, required this.syncCard});

  final AppState state;

  /// Tarjeta de estado de la cuenta (la arma el shell).
  final Widget syncCard;

  @override
  State<VodHomeTab> createState() => _VodHomeTabState();
}

class _VodHomeTabState extends State<VodHomeTab> {
  ProfileLibrary _lib = ProfileLibrary();
  List<LiveSource> _manual = const [];
  List<VodItem> _recentMovies = const [];
  List<VodItem> _recentSeries = const [];
  bool _loadingRecent = false;
  String? _recentError;

  String get _profileId => profileIdOf(widget.state);
  List<LiveSource> get _sources => [...widget.state.sources, ..._manual];
  SyncedLibrary get _synced =>
      widget.state.syncedLibraries[_profileId] ?? const SyncedLibrary();

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onAppState);
    _init();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onAppState);
    super.dispose();
  }

  void _onAppState() {
    _loadLib();
    if (_recentMovies.isEmpty && _recentSeries.isEmpty) _loadRecent();
  }

  Future<void> _init() async {
    _manual = await LiveStore().loadManualSources();
    await _loadLib();
    await _loadRecent();
  }

  Future<void> _loadLib() async {
    final lib = await VodStore().loadLibrary(_profileId);
    if (mounted) setState(() => _lib = lib);
  }

  Future<void> _loadRecent() async {
    final sources = _sources;
    if (sources.isEmpty || _loadingRecent) return;
    setState(() {
      _loadingRecent = true;
      _recentError = null;
    });
    try {
      final source = sources.first;
      final movies = await VodCatalog.load(source, VodKind.movie);
      final series = await VodCatalog.load(source, VodKind.series);
      if (!mounted) return;
      setState(() {
        _recentMovies = VodCatalog.recent(movies);
        _recentSeries = VodCatalog.recent(series);
        _loadingRecent = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingRecent = false;
        _recentError =
            'No se pudieron cargar los recientes de tu lista. '
            'Revisa tu conexión o entra a Películas para reintentar.';
      });
    }
  }

  Future<void> _openItem(VodItem item, {ProgressEntry? resume}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodDetailScreen(
          state: widget.state,
          item: item,
          resumeEntry: resume,
        ),
      ),
    );
    await _loadLib();
  }

  Future<void> _openProgress(ProgressEntry entry) async {
    final item = entry.item;
    if (item != null &&
        (item.url.isNotEmpty || item.xtId != 0 || item.episodes.isNotEmpty)) {
      await _openItem(item, resume: entry);
      return;
    }
    // Sin copia reproducible: buscar el título en el catálogo activo.
    final sources = _sources;
    if (sources.isNotEmpty) {
      try {
        final catalog = await VodCatalog.load(sources.first, entry.kind);
        VodItem? match;
        for (final candidate in catalog) {
          if (entry.tmdbId != 0 && candidate.tmdbId == entry.tmdbId) {
            match = candidate;
            break;
          }
          if (candidate.histKey() == entry.key ||
              candidate.parsed.key == parseTitle(entry.title).key) {
            match = candidate;
          }
        }
        if (match != null && mounted) {
          await _openItem(match, resume: entry);
          return;
        }
      } catch (_) {
        // Se avisa abajo.
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Este título viene de tu historial, pero no se encontró en '
            'la lista activa para reproducirlo.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final greeting = widget.state.profile != null
        ? 'Hola, ${widget.state.profile!.name}'
        : 'Hola';
    final continueWatching = mergeContinueWatching(
      _lib.progress,
      _synced.history,
      _synced.hidden,
    );
    final myListByKey = <String, VodItem>{};
    for (final item in _synced.myList) {
      myListByKey[item.favKey] = item;
    }
    for (final item in _lib.myList) {
      myListByKey[item.favKey] = item;
    }
    final myList = myListByKey.values.toList();

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 20),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                greeting,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Películas, series y TV en vivo con tus listas y tu '
                'cuenta familiar.',
                style: TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 20),
              widget.syncCard,
            ],
          ),
        ),
        if (continueWatching.isNotEmpty)
          _row(
            'Seguir viendo',
            continueWatching
                .map(
                  (e) => _Card(
                    title: e.title,
                    subtitle: [
                      if (e.season != null && e.episode != null)
                        'T${e.season} · E${e.episode}',
                      '${e.percent.round()}%',
                    ].join(' · '),
                    poster: e.poster.isNotEmpty
                        ? e.poster
                        : (e.item?.poster ?? ''),
                    progress: e.percent / 100,
                    onTap: () => _openProgress(e),
                  ),
                )
                .toList(),
          ),
        if (myList.isNotEmpty)
          _row(
            'Mi lista',
            myList
                .map(
                  (item) => _Card(
                    title: item.displayTitle,
                    subtitle: item.year?.toString() ?? '',
                    poster: item.poster,
                    onTap: () => _openItem(item),
                  ),
                )
                .toList(),
          ),
        if (_loadingRecent)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_recentError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
            child: Text(
              _recentError!,
              style: const TextStyle(color: Colors.white70),
            ),
          )
        else if (_sources.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 24, 20, 0),
            child: Text(
              'Todavía no hay listas. Agrega una en la pestaña En vivo o '
              'inicia sesión con la cuenta familiar para ver aquí tus '
              'películas y series recientes.',
              style: TextStyle(color: Colors.white70),
            ),
          ),
        if (_recentMovies.isNotEmpty)
          _row(
            'Películas recientes',
            _recentMovies
                .map(
                  (item) => _Card(
                    title: item.displayTitle,
                    subtitle: item.year?.toString() ?? '',
                    poster: item.poster,
                    onTap: () => _openItem(item),
                  ),
                )
                .toList(),
          ),
        if (_recentSeries.isNotEmpty)
          _row(
            'Series recientes',
            _recentSeries
                .map(
                  (item) => _Card(
                    title: item.displayTitle,
                    subtitle: item.year?.toString() ?? '',
                    poster: item.poster,
                    onTap: () => _openItem(item),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }

  Widget _row(String title, List<_Card> cards) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 12),
          child: Text(
            title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
        ),
        SizedBox(
          height: 218,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: cards.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) => cards[i],
          ),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.title,
    required this.subtitle,
    required this.poster,
    required this.onTap,
    this.progress,
  });

  final String title;
  final String subtitle;
  final String poster;
  final VoidCallback onTap;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: SizedBox(
        width: 116,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 116,
                height: 164,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Poster(url: poster, title: title),
                    if (progress != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress!.clamp(0, 1),
                          minHeight: 4,
                          color: const Color(0xFFE50914),
                          backgroundColor: Colors.white24,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                style: const TextStyle(color: Colors.white54, fontSize: 12),
              ),
          ],
        ),
      ),
    );
  }
}

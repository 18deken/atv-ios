import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../live/live_store.dart';
import '../live/models.dart';
import '../live/xtream.dart';
import 'catalog.dart';
import 'detail.dart';
import 'models.dart';

enum _Sort { recent, az }

/// Pestaña Películas / Series (Fase 3): catálogo de la lista activa con
/// categorías, buscador, orden y cuadrícula de pósters virtualizada.
class VodTab extends StatefulWidget {
  const VodTab({super.key, required this.state, required this.kind});

  final AppState state;
  final VodKind kind;

  @override
  State<VodTab> createState() => _VodTabState();
}

class _VodTabState extends State<VodTab> {
  final _search = TextEditingController();
  List<LiveSource> _manual = const [];
  LiveSource? _source;
  List<VodItem> _items = const [];
  String _category = 'Todos';
  _Sort _sort = _Sort.recent;
  bool _loading = true;
  bool _fromCache = false;
  String? _error;

  List<LiveSource> get _sources => [...widget.state.sources, ..._manual];

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onAppState);
    _init();
  }

  @override
  void dispose() {
    widget.state.removeListener(_onAppState);
    _search.dispose();
    super.dispose();
  }

  void _onAppState() {
    final sources = _sources;
    if (_source == null && sources.isNotEmpty) {
      _select(sources.first);
    } else if (_source != null && !sources.any((s) => s.id == _source!.id)) {
      _select(sources.firstOrNull);
    }
  }

  Future<void> _init() async {
    _manual = await LiveStore().loadManualSources();
    final sources = _sources;
    if (sources.isNotEmpty) {
      await _select(sources.first);
    } else if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _select(LiveSource? source, {bool force = false}) async {
    setState(() {
      _source = source;
      _category = 'Todos';
      _error = null;
      _fromCache = false;
      _loading = source != null;
      if (source == null) _items = const [];
    });
    if (source == null) return;
    try {
      final items = await VodCatalog.load(source, widget.kind, force: force);
      if (!mounted || _source?.id != source.id) return;
      setState(() {
        _items = items;
        _loading = false;
        _fromCache = !force;
        _error = items.isEmpty
            ? 'Esta lista no trae ${widget.kind == VodKind.movie ? 'películas' : 'series'}.'
            : null;
      });
    } on LiveSourceError catch (e) {
      if (!mounted || _source?.id != source.id) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted || _source?.id != source.id) return;
      setState(() {
        _loading = false;
        _error = 'No se pudo cargar el catálogo. Revisa tu conexión.';
      });
    }
  }

  List<String> get _categories {
    final seen = <String>{};
    final out = <String>['Todos'];
    for (final item in _items) {
      if (seen.add(item.group)) out.add(item.group);
    }
    return out;
  }

  List<VodItem> get _visible {
    final q = normKey(_search.text.trim());
    var base = _category == 'Todos'
        ? _items
        : _items.where((e) => e.group == _category).toList();
    if (q.isNotEmpty) {
      base = base.where((e) => normKey(e.name).contains(q)).toList();
    } else if (_sort == _Sort.az) {
      base = [...base]
        ..sort(
          (a, b) => a.displayTitle.toLowerCase().compareTo(
            b.displayTitle.toLowerCase(),
          ),
        );
    } else {
      // Recientes: por fecha agregada si existe; si no, orden de lista
      // invertido solo en «Todos» (en categoría se respeta la lista).
      final withDate = base.where((e) => e.added > 0).length;
      if (withDate > base.length ~/ 2) {
        base = [...base]..sort((a, b) => b.added.compareTo(a.added));
      } else if (_category == 'Todos') {
        base = base.reversed.toList();
      }
    }
    return base;
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    if (sources.isEmpty && !_loading) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                widget.kind == VodKind.movie
                    ? Icons.movie_outlined
                    : Icons.video_library_outlined,
                size: 64,
                color: Colors.white38,
              ),
              const SizedBox(height: 20),
              Text(
                widget.kind.label,
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                widget.state.signedIn
                    ? 'Tu cuenta familiar todavía no trae listas, o no se '
                          'pudieron leer. Agrega una lista en la pestaña '
                          'En vivo.'
                    : 'Agrega tu lista Xtream o M3U en la pestaña En vivo, '
                          'o inicia sesión con la cuenta familiar en Ajustes.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
      );
    }
    final visible = _visible;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _source?.id,
                  decoration: const InputDecoration(
                    labelText: 'Lista',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    for (final s in sources)
                      DropdownMenuItem(
                        value: s.id,
                        child: Text(
                          s.name.isEmpty ? 'Sin nombre' : s.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) {
                    final s = sources.where((x) => x.id == id).firstOrNull;
                    if (s != null) _select(s);
                  },
                ),
              ),
              IconButton(
                tooltip: _sort == _Sort.recent
                    ? 'Orden: recientes (toca para A–Z)'
                    : 'Orden: A–Z (toca para recientes)',
                onPressed: () => setState(
                  () => _sort = _sort == _Sort.recent ? _Sort.az : _Sort.recent,
                ),
                icon: Icon(
                  _sort == _Sort.recent ? Icons.schedule : Icons.sort_by_alpha,
                ),
              ),
              IconButton(
                tooltip: 'Actualizar catálogo',
                onPressed: _source == null || _loading
                    ? null
                    : () => _select(_source, force: true),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText:
                  'Buscar ${widget.kind == VodKind.movie ? 'película' : 'serie'}…',
              prefixIcon: const Icon(Icons.search),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        SizedBox(
          height: 52,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            children: [
              for (final cat in _categories)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(cat),
                    selected: _category == cat,
                    onSelected: (_) => setState(() => _category = cat),
                  ),
                ),
            ],
          ),
        ),
        if (_fromCache && _items.isNotEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 4),
            child: Text(
              'Catálogo de la copia guardada · toca ↻ para actualizar',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        Expanded(child: _body(visible)),
      ],
    );
  }

  Widget _body(List<VodItem> visible) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text('Cargando ${widget.kind.label.toLowerCase()}…'),
          ],
        ),
      );
    }
    if (_error != null && _items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_outlined, size: 56),
              const SizedBox(height: 16),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _select(_source, force: true),
                icon: const Icon(Icons.refresh),
                label: const Text('Intentar otra vez'),
              ),
            ],
          ),
        ),
      );
    }
    if (visible.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'Nada coincide con la búsqueda.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 160,
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        childAspectRatio: 0.52,
      ),
      itemCount: visible.length,
      itemBuilder: (context, i) {
        final item = visible[i];
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => VodDetailScreen(
                state: widget.state,
                item: item,
                source: _source,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox.expand(
                    child: Poster(url: item.poster, title: item.displayTitle),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                item.displayTitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
              if (item.year != null)
                Text(
                  '${item.year}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
            ],
          ),
        );
      },
    );
  }
}

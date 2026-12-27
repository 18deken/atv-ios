import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app_state.dart';
import 'epg.dart';
import 'guide_screen.dart';
import 'live_catalog.dart';
import 'live_store.dart';
import 'models.dart';
import 'xtream.dart';

/// Pestaña «En vivo» (Fase 2): canales de las listas de la cuenta
/// familiar o de una lista agregada a mano, con categorías, buscador,
/// favoritos, recientes y reproductor con zapping.
class LiveTab extends StatefulWidget {
  const LiveTab({super.key, required this.state});

  final AppState state;

  @override
  State<LiveTab> createState() => _LiveTabState();
}

class _LiveTabState extends State<LiveTab> {
  final _store = LiveStore();
  final _epg = EpgService();
  final _search = TextEditingController();

  List<LiveSource> _manual = const [];
  LiveSource? _source;
  List<LiveChannel> _channels = const [];
  XmltvGuide? _guide;
  FavRecents _fav = FavRecents();
  String _category = 'Todos';
  bool _loading = true;
  bool _fromCache = false;
  String? _error;

  String get _profileId => widget.state.profile?.id ?? 'sin-cuenta';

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
    // Llegaron las listas de la cuenta (o cambió el perfil): si la
    // fuente elegida ya no existe, se elige la primera disponible.
    final sources = _sources;
    if (_source == null && sources.isNotEmpty) {
      _select(sources.first);
    } else if (_source != null && !sources.any((s) => s.id == _source!.id)) {
      _select(sources.firstOrNull);
    }
    _loadFav();
  }

  Future<void> _init() async {
    _manual = await _store.loadManualSources();
    await _loadFav();
    final sources = _sources;
    if (sources.isNotEmpty) {
      await _select(sources.first);
    } else if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _loadFav() async {
    final fav = await _store.loadFavRecents(_profileId);
    if (mounted) setState(() => _fav = fav);
  }

  Future<void> _select(LiveSource? source, {bool force = false}) async {
    setState(() {
      _source = source;
      _category = 'Todos';
      _error = null;
      _fromCache = false;
      _guide = null;
      _loading = source != null;
      if (source == null) _channels = const [];
    });
    if (source == null) return;
    try {
      final r = await LiveCatalog.load(source, force: force);
      if (!mounted || _source?.id != source.id) return;
      setState(() {
        _channels = r.channels;
        _loading = false;
        _fromCache = r.fromCache;
        _error = r.channels.isEmpty
            ? 'Esta lista no trae canales en vivo.'
            : null;
      });
      // La guía llega después, sin bloquear los canales: si falla,
      // la lista se queda sin programas y ya.
      unawaited(
        _epg
            .guideFor(source, r.channels, m3uTvgUrl: r.tvgUrl, force: force)
            .then((g) {
              if (mounted && _source?.id == source.id && g != null) {
                setState(() => _guide = g);
              }
            }),
      );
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
        _error = 'No se pudo cargar la lista. Revisa tu conexión.';
      });
    }
  }

  List<String> get _categories {
    final seen = <String>{};
    final out = <String>['Todos', 'Favoritos', 'Recientes'];
    for (final ch in _channels) {
      if (seen.add(ch.group)) out.add(ch.group);
    }
    return out;
  }

  List<LiveChannel> get _visible {
    final q = _search.text.trim().toLowerCase();
    Iterable<LiveChannel> base = switch (_category) {
      'Favoritos' => _fav.favorites,
      'Recientes' => _fav.recents,
      'Todos' => _channels,
      _ => _channels.where((c) => c.group == _category),
    };
    if (q.isNotEmpty) {
      base = base.where(
        (c) =>
            c.name.toLowerCase().contains(q) ||
            c.group.toLowerCase().contains(q),
      );
    }
    return base.toList();
  }

  Future<void> _toggleFav(LiveChannel ch) async {
    setState(() => _fav.toggleFavorite(ch));
    await _store.saveFavRecents(_profileId, _fav);
  }

  Future<void> _openChannel(LiveChannel ch, List<LiveChannel> list) async {
    _fav.addRecent(ch);
    await _store.saveFavRecents(_profileId, _fav);
    if (!mounted) return;
    final source = _sources.where((s) => s.id == ch.sourceId).firstOrNull;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LivePlayerScreen(
          channels: list,
          index: list.indexWhere((c) => c.key == ch.key),
          source: source,
          guide: _guide,
          onChannelPlayed: (played) async {
            _fav.addRecent(played);
            await _store.saveFavRecents(_profileId, _fav);
            if (mounted) setState(() {});
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  void _openGuide(LiveChannel ch, List<LiveChannel> list) {
    final programs = _guide?.forChannel(ch) ?? const <ProgramInfo>[];
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (guideContext) => GuideScreen(
          channel: ch,
          programs: programs,
          onPlay: () {
            Navigator.of(guideContext).pop();
            _openChannel(ch, list);
          },
        ),
      ),
    );
  }

  Future<void> _addSource() async {
    final created = await showDialog<LiveSource>(
      context: context,
      builder: (_) => const _AddSourceDialog(),
    );
    if (created == null) return;
    _manual = [..._manual, created];
    await _store.saveManualSources(_manual);
    await _select(created, force: true);
  }

  Future<void> _deleteManual(LiveSource source) async {
    _manual = _manual.where((s) => s.id != source.id).toList();
    await _store.saveManualSources(_manual);
    await _select(_sources.firstOrNull, force: true);
  }

  @override
  Widget build(BuildContext context) {
    final sources = _sources;
    if (sources.isEmpty && !_loading) {
      return _EmptySources(signedIn: widget.state.signedIn, onAdd: _addSource);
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
                tooltip: 'Agregar lista',
                onPressed: _addSource,
                icon: const Icon(Icons.add),
              ),
              if (_source?.manual == true)
                IconButton(
                  tooltip: 'Quitar esta lista',
                  onPressed: () => _deleteManual(_source!),
                  icon: const Icon(Icons.delete_outline),
                ),
              IconButton(
                tooltip: 'Actualizar canales',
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
            decoration: const InputDecoration(
              hintText: 'Buscar canal…',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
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
        if (_fromCache)
          const Padding(
            padding: EdgeInsets.only(bottom: 4),
            child: Text(
              'Canales de la copia guardada · toca ↻ para actualizar',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        Expanded(child: _body(visible)),
      ],
    );
  }

  Widget _body(List<LiveChannel> visible) {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Cargando canales…'),
          ],
        ),
      );
    }
    if (_error != null && _channels.isEmpty) {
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
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            switch (_category) {
              'Favoritos' =>
                'Todavía no tienes favoritos. Toca la estrella de un '
                    'canal para agregarlo.',
              'Recientes' => 'Todavía no has visto ningún canal.',
              _ => 'Ningún canal coincide con la búsqueda.',
            },
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    return ListView.builder(
      itemCount: visible.length,
      itemBuilder: (context, i) {
        final ch = visible[i];
        final fav = _fav.isFavorite(ch);
        final nn = nowNext(_guide?.forChannel(ch));
        return ListTile(
          leading: _ChannelLogo(url: ch.logo, name: ch.name),
          title: Text(ch.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                nn.now != null
                    ? 'Ahora: ${nn.now!.title}'
                          '${nn.next != null ? ' · Sigue: ${nn.next!.title}' : ''}'
                    : nn.next != null
                    ? 'Sigue: ${nn.next!.title} (${hhmm(nn.next!.start)})'
                    : ch.group,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (nn.now != null) ...[
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: programProgress(nn.now!),
                  minHeight: 2,
                ),
              ],
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Guía del canal',
                onPressed: () => _openGuide(ch, visible),
                icon: const Icon(Icons.list_alt_outlined),
              ),
              IconButton(
                tooltip: fav ? 'Quitar de favoritos' : 'Agregar a favoritos',
                onPressed: () => _toggleFav(ch),
                icon: Icon(
                  fav ? Icons.star : Icons.star_border,
                  color: fav ? Colors.amber : null,
                ),
              ),
            ],
          ),
          onTap: () => _openChannel(ch, visible),
          onLongPress: () => _openGuide(ch, visible),
        );
      },
    );
  }
}

class _ChannelLogo extends StatelessWidget {
  const _ChannelLogo({required this.url, required this.name});

  final String url;
  final String name;

  @override
  Widget build(BuildContext context) {
    final fallback = CircleAvatar(
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase()),
    );
    if (url.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        url,
        width: 48,
        height: 48,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _EmptySources extends StatelessWidget {
  const _EmptySources({required this.signedIn, required this.onAdd});

  final bool signedIn;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.live_tv_outlined, size: 64, color: Colors.white38),
            const SizedBox(height: 20),
            const Text(
              'TV en vivo',
              style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Text(
              signedIn
                  ? 'Tu cuenta familiar todavía no trae listas, o no se '
                        'pudieron leer. Puedes agregar una lista a mano '
                        'en este aparato.'
                  : 'Agrega tu lista Xtream o M3U para ver TV en vivo, o '
                        'inicia sesión con la cuenta familiar en Ajustes '
                        'para traer tus listas.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: const Text('Agregar lista'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Diálogo para agregar una lista manual (Xtream o M3U). Se guarda solo
/// en este aparato, en el almacén seguro.
class _AddSourceDialog extends StatefulWidget {
  const _AddSourceDialog();

  @override
  State<_AddSourceDialog> createState() => _AddSourceDialogState();
}

class _AddSourceDialogState extends State<_AddSourceDialog> {
  bool _xtream = true;
  final _name = TextEditingController();
  final _server = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  final _url = TextEditingController();
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _server, _user, _pass, _url]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final id = 'manual-${DateTime.now().millisecondsSinceEpoch}';
    final name = _name.text.trim().isEmpty ? 'Mi lista' : _name.text.trim();
    if (_xtream) {
      if (_server.text.trim().isEmpty ||
          _user.text.trim().isEmpty ||
          _pass.text.isEmpty) {
        setState(
          () => _error = 'Escribe el servidor, tu usuario y tu contraseña.',
        );
        return;
      }
      Navigator.of(context).pop(
        LiveSource(
          id: id,
          name: name,
          type: 'xtream',
          server: _server.text.trim(),
          user: _user.text.trim(),
          pass: _pass.text,
          manual: true,
        ),
      );
    } else {
      if (_url.text.trim().isEmpty) {
        setState(() => _error = 'Escribe la dirección de la lista M3U.');
        return;
      }
      Navigator.of(context).pop(
        LiveSource(
          id: id,
          name: name,
          type: 'm3u',
          url: _url.text.trim(),
          manual: true,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Agregar lista'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('Xtream')),
                ButtonSegment(value: false, label: Text('M3U')),
              ],
              selected: {_xtream},
              onSelectionChanged: (s) => setState(() => _xtream = s.first),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Nombre (opcional)'),
            ),
            if (_xtream) ...[
              TextField(
                controller: _server,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Servidor',
                  hintText: 'http://ejemplo.com:8080',
                ),
              ),
              TextField(
                controller: _user,
                autocorrect: false,
                decoration: const InputDecoration(labelText: 'Usuario'),
              ),
              TextField(
                controller: _pass,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Contraseña'),
              ),
            ] else
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: const InputDecoration(
                  labelText: 'Dirección de la lista M3U',
                ),
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(onPressed: _save, child: const Text('Guardar')),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Reproductor
// ---------------------------------------------------------------------------

/// Reproductor de TV en vivo con media_kit (libmpv): soporta HLS y
/// formatos TS/MKV en iOS y Android, que el reproductor de Apple no.
class LivePlayerScreen extends StatefulWidget {
  const LivePlayerScreen({
    super.key,
    required this.channels,
    required this.index,
    required this.source,
    required this.onChannelPlayed,
    this.guide,
  });

  /// Lista para zapping (la categoría/búsqueda actual).
  final List<LiveChannel> channels;
  final int index;
  final LiveSource? source;
  final ValueChanged<LiveChannel> onChannelPlayed;

  /// Guía XMLTV ya cargada, si la hay; si no, en Xtream se pide la
  /// guía corta del canal.
  final XmltvGuide? guide;

  @override
  State<LivePlayerScreen> createState() => _LivePlayerScreenState();
}

class _LivePlayerScreenState extends State<LivePlayerScreen> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  late int _index = widget.index < 0 ? 0 : widget.index;
  bool _fullscreen = false;
  bool _showControls = true;
  Timer? _hideTimer;
  List<ProgramInfo> _epg = const [];
  String? _playError;

  LiveChannel get _channel => widget.channels[_index];

  @override
  void initState() {
    super.initState();
    _player.stream.error.listen((e) {
      if (mounted && e.isNotEmpty) {
        setState(
          () => _playError =
              'No se pudo reproducir este canal. Puede estar caído o '
              'tu lista llegó al límite de conexiones.',
        );
      }
    });
    _play(_index);
    _armHideTimer();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _player.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _play(int index) async {
    setState(() {
      _index = index;
      _playError = null;
      _epg = const [];
    });
    widget.onChannelPlayed(_channel);
    await _player.open(Media(_channel.url));
    final fromGuide = widget.guide?.forChannel(_channel);
    if (fromGuide != null && fromGuide.isNotEmpty) {
      if (mounted) setState(() => _epg = fromGuide);
      return;
    }
    final source = widget.source;
    if (source != null && source.isXtream && _channel.xtStream != 0) {
      final epg = await XtreamClient(source).shortEpg(_channel.xtStream);
      if (mounted && _channel.xtStream != 0) {
        setState(() => _epg = epg);
      }
    }
  }

  void _zap(int delta) {
    final next = (_index + delta) % widget.channels.length;
    _play(next < 0 ? next + widget.channels.length : next);
    _armHideTimer();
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

  ProgramInfo? get _nowProgram {
    final now = DateTime.now();
    for (final p in _epg) {
      if (p.isOnAt(now)) return p;
    }
    return null;
  }

  ProgramInfo? get _nextProgram {
    final now = DateTime.now();
    for (final p in _epg) {
      if (p.start.isAfter(now)) return p;
    }
    return null;
  }

  String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final now = _nowProgram;
    final next = _nextProgram;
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
                      const Icon(Icons.tv_off_outlined, size: 52),
                      const SizedBox(height: 14),
                      Text(_playError!, textAlign: TextAlign.center),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () => _play(_index),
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
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _channel.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 18,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  if (now != null)
                                    Text(
                                      'Ahora: ${now.title} '
                                      '(${_hhmm(now.start)}–${_hhmm(now.end)})'
                                      '${next != null ? ' · Sigue: ${next.title}' : ''}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 13,
                                      ),
                                    )
                                  else
                                    Text(
                                      _channel.group,
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 13,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const Spacer(),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Canal anterior',
                              iconSize: 36,
                              onPressed: () => _zap(-1),
                              icon: const Icon(Icons.skip_previous),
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
                              tooltip: 'Canal siguiente',
                              iconSize: 36,
                              onPressed: () => _zap(1),
                              icon: const Icon(Icons.skip_next),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Icon(Icons.volume_down, size: 20),
                            Expanded(
                              child: StreamBuilder<double>(
                                stream: _player.stream.volume,
                                builder: (context, snap) => Slider(
                                  value: (snap.data ?? 100).clamp(0, 100),
                                  max: 100,
                                  onChanged: (v) {
                                    _player.setVolume(v);
                                    _armHideTimer();
                                  },
                                ),
                              ),
                            ),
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

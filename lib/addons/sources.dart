import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import 'addons.dart';
import 'torbox.dart';

/// Reproduce una fuente ya resuelta a enlace directo.
typedef PlayAddonUrl = Future<void> Function(
  String url,
  Map<String, String> headers,
);

/// Clave de TorBox efectiva: la de la cuenta o la pegada en Ajustes.
Future<String> torboxKeyFor(AppState state) async {
  if (state.torboxKey.isNotEmpty) return state.torboxKey;
  return AddonStore().loadLocalTorboxKey();
}

/// Addons efectivos: cuenta familiar + manuales del aparato.
Future<List<Addon>> addonsFor(AppState state) async {
  final manual = await AddonStore().loadManualAddons();
  return effectiveAddons(state.addons, manual);
}

/// Toca una fuente: directa se reproduce; torrent se prepara en
/// TorBox con progreso y cancelación (sin P2P en el aparato).
Future<void> playAddonStream(
  BuildContext context,
  AppState state,
  AddonStream stream,
  PlayAddonUrl onPlay,
) async {
  if (stream.isDirect) {
    await onPlay(stream.url, stream.headers);
    return;
  }
  final key = await torboxKeyFor(state);
  if (!context.mounted) return;
  if (key.isEmpty) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Falta tu clave de TorBox'),
        content: const Text(
          'Esta fuente es un torrent y en iPhone no se descarga en el '
          'aparato. Pega tu clave en Ajustes → TorBox (o inicia sesión '
          'con la cuenta familiar si ya la trae) y vuelve a tocarla. '
          'Mientras tanto, las fuentes de enlace directo sí funcionan.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
    return;
  }

  final cancel = ResolveCancel();
  final status = ValueNotifier<String>('Preparando en TorBox…');
  var dialogOpen = true;
  final dialogFuture = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Text('Preparando en TorBox'),
      content: ValueListenableBuilder<String>(
        valueListenable: status,
        builder: (context, value, _) => Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Expanded(child: Text(value)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            cancel.cancel();
            Navigator.of(context).pop();
          },
          child: const Text('Cancelar'),
        ),
      ],
    ),
  ).then((_) => dialogOpen = false);

  try {
    final url = await TorBox().resolve(
      stream,
      key,
      cancel: cancel,
      onStatus: (s) => status.value = s,
    );
    if (dialogOpen && context.mounted) Navigator.of(context).pop();
    await dialogFuture;
    if (context.mounted) await onPlay(url, const {});
  } on TorBoxError catch (e) {
    if (dialogOpen && context.mounted) Navigator.of(context).pop();
    await dialogFuture;
    if (context.mounted && !cancel.cancelled) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  } finally {
    status.dispose();
  }
}

/// Sección «Fuentes de addons» de la ficha de película. Consulta los
/// addons en paralelo sin bloquear el botón Reproducir de la lista;
/// cada addon que falla queda explicado en una línea.
class AddonSourcesSection extends StatefulWidget {
  const AddonSourcesSection({
    super.key,
    required this.state,
    required this.type,
    required this.ids,
    required this.onPlay,
  });

  final AppState state;

  /// `movie` o `series` (protocolo Stremio).
  final String type;

  /// Ids IMDb/TMDB del título; vacío = aún no se identifica.
  final List<String> ids;
  final PlayAddonUrl onPlay;

  @override
  State<AddonSourcesSection> createState() => _AddonSourcesSectionState();
}

class _AddonSourcesSectionState extends State<AddonSourcesSection> {
  AddonStreamsResult? _result;
  bool _loading = false;
  bool _hasAddons = false;
  String _loadedKey = '';

  @override
  void initState() {
    super.initState();
    _maybeLoad();
  }

  @override
  void didUpdateWidget(AddonSourcesSection old) {
    super.didUpdateWidget(old);
    _maybeLoad();
  }

  Future<void> _maybeLoad() async {
    final key = '${widget.type}|${widget.ids.join(',')}';
    if (_loading || key == _loadedKey) return;
    final addons = await addonsFor(widget.state);
    if (!mounted) return;
    final usable = addons.where((a) => a.enabled && a.has('stream')).toList();
    setState(() => _hasAddons = usable.isNotEmpty);
    if (usable.isEmpty || widget.ids.isEmpty) return;
    _loadedKey = key;
    setState(() => _loading = true);
    final result = await Addons().streamsFor(usable, widget.type, widget.ids);
    if (!mounted) return;
    setState(() {
      _result = result;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasAddons) return const SizedBox.shrink();
    final result = _result;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        const Text(
          'Fuentes de addons',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        if (widget.ids.isEmpty)
          const Text(
            'No se pudo identificar este título (IMDb/TMDB) para '
            'preguntar a tus addons.',
            style: TextStyle(color: Colors.white70),
          )
        else if (_loading)
          const Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              SizedBox(width: 12),
              Text('Preguntando a tus addons…'),
            ],
          )
        else if (result != null) ...[
          if (result.streams.isEmpty)
            const Text(
              'Tus addons no trajeron fuentes para este título.',
              style: TextStyle(color: Colors.white70),
            ),
          for (final stream in result.streams)
            AddonStreamTile(
              stream: stream,
              onTap: () =>
                  playAddonStream(context, widget.state, stream, widget.onPlay),
            ),
          const SizedBox(height: 8),
          for (final report in result.reports)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '${report.addon}: ${report.note}',
                style: TextStyle(
                  color: report.problem ? Colors.orangeAccent : Colors.white54,
                  fontSize: 13,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class AddonStreamTile extends StatelessWidget {
  const AddonStreamTile({super.key, required this.stream, required this.onTap});

  final AddonStream stream;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        stream.isTorrent
            ? Icons.cloud_download_outlined
            : Icons.play_circle_outline,
      ),
      title: Text(stream.label, maxLines: 3, overflow: TextOverflow.ellipsis),
      subtitle: Text(stream.subtitle),
      onTap: onTap,
    );
  }
}

/// Fuentes de addons de un episodio, en una hoja inferior.
Future<void> showEpisodeAddonSources(
  BuildContext context, {
  required AppState state,
  required String title,
  required List<String> ids,
  required PlayAddonUrl onPlay,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              AddonSourcesSection(
                state: state,
                type: 'series',
                ids: ids,
                onPlay: (url, headers) async {
                  Navigator.of(sheetContext).pop();
                  await onPlay(url, headers);
                },
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

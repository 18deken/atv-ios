import 'package:material_ui/material_ui.dart';

import 'epg.dart';
import 'models.dart';

String hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

/// Guía del día de un canal (Fase 4): programación con el programa
/// actual marcado y su progreso. La parrilla completa estilo Sky
/// (todos los canales por horas) queda documentada como límite en el
/// README; aquí la guía por canal más ahora/después en la lista.
class GuideScreen extends StatelessWidget {
  const GuideScreen({
    super.key,
    required this.channel,
    required this.programs,
    required this.onPlay,
  });

  final LiveChannel channel;
  final List<ProgramInfo> programs;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = programs
        .where(
          (p) =>
              p.end.isAfter(DateTime(now.year, now.month, now.day)) &&
              p.start.isBefore(DateTime(now.year, now.month, now.day + 1)),
        )
        .toList();
    final list = today.isEmpty ? programs : today;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Guía · ${channel.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: 'Ver canal',
            onPressed: onPlay,
            icon: const Icon(Icons.play_arrow),
          ),
        ],
      ),
      body: list.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Este canal no trae guía en tu lista.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            )
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (context, i) {
                final p = list[i];
                final on = p.isOnAt(now);
                final past = p.end.isBefore(now);
                return ListTile(
                  leading: SizedBox(
                    width: 52,
                    child: Text(
                      hhmm(p.start),
                      style: TextStyle(
                        fontWeight: on ? FontWeight.bold : null,
                        color: past ? Colors.white38 : null,
                      ),
                    ),
                  ),
                  title: Text(
                    p.title.isEmpty ? 'Sin título' : p.title,
                    style: TextStyle(
                      fontWeight: on ? FontWeight.bold : null,
                      color: past ? Colors.white38 : null,
                    ),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${hhmm(p.start)}–${hhmm(p.end)}'
                        '${on ? ' · Ahora' : ''}'
                        '${p.desc.isNotEmpty ? '\n${p.desc}' : ''}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: past ? Colors.white30 : Colors.white60,
                        ),
                      ),
                      if (on) ...[
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: programProgress(p, now),
                          minHeight: 3,
                        ),
                      ],
                    ],
                  ),
                  trailing: on
                      ? const Chip(
                          label: Text('EN VIVO'),
                          visualDensity: VisualDensity.compact,
                        )
                      : null,
                  onTap: onPlay,
                );
              },
            ),
    );
  }
}

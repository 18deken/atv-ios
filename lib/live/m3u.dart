import 'models.dart';

/// Resultado de leer una lista M3U: canales en vivo y la URL de guía
/// XMLTV que declare la cabecera (`url-tvg` / `x-tvg-url`), si trae.
class M3uResult {
  const M3uResult(this.channels, this.tvgUrl);

  final List<LiveChannel> channels;
  final String tvgUrl;
}

final _attrRx = RegExp(r'([A-Za-z0-9_-]+)="([^"]*)"');
final _tvgRx = RegExp(r'(?:url-tvg|x-tvg-url)="([^"]+)"', caseSensitive: false);

/// Lee una lista M3U igual que ATV+ para Android (`parseM3uLines`):
/// atributos `tvg-logo`, `group-title`, `tvg-id`, `tvg-name`; el nombre
/// va tras la primera coma fuera de comillas; sin grupo queda en
/// «Sin categoría». Solo se quedan los elementos que parecen TV en vivo
/// (películas y series de la lista llegan en la Fase 3).
M3uResult parseM3u(String text, String sourceId) {
  final out = <LiveChannel>[];
  var n = 0;
  String? info;
  var tvg = '';
  for (final rawLine in text.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final lower = line.toLowerCase();
    if (lower.startsWith('#extm3u')) {
      final m = _tvgRx.firstMatch(line);
      if (m != null) tvg = m.group(1)!.split(',').first.trim();
      continue;
    }
    if (lower.startsWith('#extinf')) {
      info = line;
      continue;
    }
    if (line.startsWith('#')) continue;

    final attrs = <String, String>{};
    var name = '';
    if (info != null) {
      for (final m in _attrRx.allMatches(info)) {
        attrs[m.group(1)!.toLowerCase()] = m.group(2)!;
      }
      var inQuotes = false;
      for (var j = 0; j < info.length; j++) {
        final ch = info[j];
        if (ch == '"') {
          inQuotes = !inQuotes;
        } else if (ch == ',' && !inQuotes) {
          name = info.substring(j + 1).trim();
          break;
        }
      }
    }
    if (name.isEmpty) {
      name = attrs['tvg-name'] ?? line.split('/').last.split('?').first;
    }
    final rawGroup = attrs['group-title']?.trim() ?? '';
    final group = rawGroup.isEmpty ? 'Sin categoría' : rawGroup;
    final id = 'c$n';
    n++;
    info = null;
    if (!looksLive(group, line)) continue;
    out.add(
      LiveChannel(
        id: id,
        name: name,
        url: line,
        logo: attrs['tvg-logo'] ?? '',
        group: group,
        sourceId: sourceId,
        epgId: attrs['tvg-id'] ?? '',
      ),
    );
  }
  return M3uResult(out, tvg);
}

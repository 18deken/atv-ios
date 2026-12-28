import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'addons.dart';

/// Cliente de la API de TorBox, igual que `TorBox.kt` en Android:
/// agregar un magnet, ver su estado y reproducir sus archivos.
///
/// En iOS TorBox es la **única** vía para fuentes torrent: no hay
/// P2P dentro del aparato. La clave NO va en el código: llega de la
/// cuenta familiar (`cfg.torboxKey`, solo en memoria) o se pega en
/// Ajustes y vive en el almacén seguro.
class TbFile {
  const TbFile({
    required this.id,
    required this.name,
    required this.shortName,
    required this.size,
    required this.mime,
  });

  final int id;
  final String name;
  final String shortName;
  final int size;
  final String mime;

  bool get playable =>
      TorBox.isMedia(shortName.isNotEmpty ? shortName : name, mime);
}

class TbTorrent {
  const TbTorrent({
    required this.id,
    required this.hash,
    required this.name,
    required this.size,
    required this.state,
    required this.progress,
    required this.ready,
    required this.seeds,
    required this.files,
  });

  final int id;
  final String hash;
  final String name;
  final int size;
  final String state;

  /// 0..1
  final double progress;

  /// Ya está en los servidores de TorBox y se puede reproducir.
  final bool ready;
  final int seeds;
  final List<TbFile> files;

  List<TbFile> get media =>
      files.where((f) => f.playable).toList()
        ..sort((a, b) => naturalCompare(a.name, b.name));
}

class TorBoxError implements Exception {
  const TorBoxError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Para poder cancelar la espera mientras TorBox descarga.
class ResolveCancel {
  bool cancelled = false;

  void cancel() => cancelled = true;
}

class TorBox {
  TorBox({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const base = 'https://api.torbox.app/v1/api';

  static const _mediaExt = {
    'mkv',
    'mp4',
    'm4v',
    'avi',
    'mov',
    'webm',
    'ts',
    'm2ts',
    'mpg',
    'mpeg',
    'wmv',
    'flv',
    '3gp',
    'mp3',
    'm4a',
    'aac',
    'flac',
    'ogg',
    'opus',
    'wav',
  };

  static bool isMedia(String name, String mime) {
    if (mime.startsWith('video/') || mime.startsWith('audio/')) return true;
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    return _mediaExt.contains(ext);
  }

  /// Enlace permanente: TorBox redirige al CDN cada vez que se abre
  /// (los enlaces del CDN caducan). Lleva la clave como token, así
  /// que solo se le pasa al reproductor: no se guarda ni se muestra.
  static String permalink(String key, int torrentId, int fileId) =>
      '$base/torrents/requestdl?token=${Uri.encodeQueryComponent(key.trim())}'
      '&torrent_id=$torrentId&file_id=$fileId&redirect=true';

  /// Magnet para un infoHash con sus trackers, como Android.
  static String magnetFor(String hash, List<String> trackers) {
    final tr = trackers.map((t) => '&tr=${Uri.encodeQueryComponent(t)}').join();
    return 'magnet:?xt=urn:btih:$hash$tr';
  }

  /// Elige el archivo de un torrent: por nombre, por índice o el
  /// video más grande (igual que Android).
  static TbFile? pickFile(TbTorrent t, String fileName, int? fileIdx) {
    final media = t.media;
    if (fileName.isNotEmpty) {
      for (final f in media) {
        if (f.shortName.toLowerCase() == fileName.toLowerCase() ||
            f.name.toLowerCase().endsWith('/${fileName.toLowerCase()}')) {
          return f;
        }
      }
    }
    if (fileIdx != null) {
      for (final f in media) {
        if (f.id == fileIdx) return f;
      }
      for (final f in t.files) {
        if (f.id == fileIdx && f.playable) return f;
      }
    }
    if (media.isEmpty) return null;
    return media.reduce((a, b) => b.size > a.size ? b : a);
  }

  static String message(Map<String, dynamic> json, [int code = 0]) {
    final detail = (json['detail']?.toString() ?? '').isNotEmpty
        ? json['detail'].toString()
        : (json['error']?.toString() ?? '');
    if (detail.toLowerCase().contains('active_limit') ||
        detail.toLowerCase().contains('active limit')) {
      return 'Llegaste al límite de descargas activas de tu plan de TorBox.';
    }
    if (detail.isNotEmpty) return detail;
    return code > 0 ? 'TorBox respondió $code.' : 'Error de TorBox.';
  }

  Future<Map<String, dynamic>> _call(
    String key,
    String path, {
    String method = 'GET',
    Map<String, String>? form,
  }) async {
    if (key.trim().isEmpty) {
      throw const TorBoxError('Falta la clave de TorBox (Ajustes).');
    }
    final uri = Uri.parse('$base$path');
    final headers = {'Authorization': 'Bearer ${key.trim()}'};
    http.Response r;
    try {
      if (method == 'POST') {
        final request = http.MultipartRequest('POST', uri)
          ..headers.addAll(headers)
          ..fields.addAll(form ?? const {});
        r = await http.Response.fromStream(
          await _client.send(request).timeout(const Duration(seconds: 30)),
        );
      } else {
        r = await _client
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 30));
      }
    } on TimeoutException {
      throw const TorBoxError('TorBox no respondió. Revisa tu conexión.');
    } catch (e) {
      if (e is TorBoxError) rethrow;
      throw const TorBoxError('No se pudo conectar con TorBox.');
    }
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw const TorBoxError('TorBox rechazó la clave. Revísala en Ajustes.');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {
      decoded = null;
    }
    if (decoded is! Map<String, dynamic>) {
      throw TorBoxError(
        r.statusCode >= 200 && r.statusCode < 300
            ? 'Respuesta inesperada de TorBox.'
            : 'TorBox respondió ${r.statusCode}.',
      );
    }
    final ok = r.statusCode >= 200 && r.statusCode < 300;
    if (!ok || decoded['success'] == false) {
      throw TorBoxError(message(decoded, r.statusCode));
    }
    return decoded;
  }

  /// Valida la clave; devuelve el correo o plan de la cuenta.
  Future<String> me(String key) async {
    final data = (await _call(key, '/user/me'))['data'];
    if (data is! Map) return 'Cuenta';
    final m = data.cast<String, dynamic>();
    final plan = switch (m['plan'] is num ? (m['plan'] as num).toInt() : -1) {
      0 => 'Gratis',
      1 => 'Essential',
      2 => 'Pro',
      3 => 'Standard',
      _ => '',
    };
    return [
      m['email']?.toString() ?? '',
      plan,
    ].where((e) => e.isNotEmpty).join(' · ');
  }

  Future<List<TbTorrent>> list(String key) async =>
      parseList(await _call(key, '/torrents/mylist?bypass_cache=true'));

  /// Agrega un magnet. Devuelve el id del torrent (0 si quedó en cola).
  Future<int> addMagnet(String key, String magnet) async {
    final data = (await _call(
      key,
      '/torrents/createtorrent',
      method: 'POST',
      form: {'magnet': magnet.trim()},
    ))['data'];
    if (data is Map && data['torrent_id'] is num) {
      return (data['torrent_id'] as num).toInt();
    }
    return 0;
  }

  static List<TbTorrent> parseList(Map<String, dynamic> json) {
    final data = json['data'];
    final items = switch (data) {
      List l => l.whereType<Map>(),
      Map m => [m],
      _ => const <Map>[],
    };
    return items.map((t) => parseTorrent(t.cast<String, dynamic>())).toList();
  }

  static TbTorrent parseTorrent(Map<String, dynamic> t) {
    String s(String k) => t[k]?.toString() ?? '';
    int n(String k) => t[k] is num ? (t[k] as num).toInt() : 0;
    final rawFiles = t['files'];
    final files = rawFiles is List
        ? rawFiles.whereType<Map>().map((f) {
            final m = f.cast<String, dynamic>();
            final name = m['name']?.toString() ?? '';
            var short = m['short_name']?.toString() ?? '';
            if (short.isEmpty) short = name.split('/').last;
            return TbFile(
              id: m['id'] is num ? (m['id'] as num).toInt() : 0,
              name: name,
              shortName: short,
              size: m['size'] is num ? (m['size'] as num).toInt() : 0,
              mime: m['mimetype']?.toString() ?? '',
            );
          }).toList()
        : const <TbFile>[];
    final state = s('download_state');
    final present =
        t['download_present'] == true ||
        (t['download_finished'] == true &&
            const {
              'cached',
              'completed',
              'uploading',
            }.contains(state.toLowerCase()));
    final progress = t['progress'] is num
        ? (t['progress'] as num).toDouble().clamp(0.0, 1.0)
        : 0.0;
    return TbTorrent(
      id: n('id'),
      hash: s('hash'),
      name: s('name'),
      size: n('size'),
      state: state,
      progress: progress,
      ready: present,
      seeds: n('seeds'),
      files: files,
    );
  }

  /// Estado en español para mostrarlo (igual que Android).
  static String stateLabel(TbTorrent t) {
    if (t.ready) return 'Listo';
    return switch (t.state.toLowerCase()) {
      'downloading' => 'Descargando ${(t.progress * 100).toInt()} %',
      'metadl' => 'Buscando datos del torrent…',
      'stalled (no seeds)' ||
      'stalleddl' => 'Sin semillas: nadie está compartiendo',
      'paused' || 'pauseddl' => 'En pausa',
      'uploading' || 'completed' || 'cached' => 'Preparando…',
      'checkingresumedata' || 'checkingdl' || 'queueddl' => 'En cola',
      'incomplete' => 'Incompleto (no se pudo descargar)',
      '' => 'Pendiente',
      _ => t.state,
    };
  }

  /// Prepara en TorBox una fuente torrent de un addon y devuelve el
  /// enlace directo para reproducirla. Si TorBox todavía lo está
  /// descargando, espera hasta ~90 s avisando el progreso; se puede
  /// cancelar con [cancel]. Sin clave, error claro (no hay P2P local).
  Future<String> resolve(
    AddonStream stream,
    String key, {
    void Function(String status)? onStatus,
    ResolveCancel? cancel,
    Duration pollEvery = const Duration(seconds: 5),
    Duration waitUpTo = const Duration(seconds: 90),
  }) async {
    if (key.trim().isEmpty) {
      throw const TorBoxError(
        'Esta fuente es un torrent y en iPhone no se descarga en el '
        'aparato. Agrega tu clave de TorBox en Ajustes → TorBox para '
        'verla, o elige una fuente de enlace directo.',
      );
    }
    TbTorrent? find(List<TbTorrent> list) {
      for (final t in list) {
        if (t.hash.toLowerCase() == stream.infoHash) return t;
      }
      return null;
    }

    onStatus?.call('Buscando en TorBox…');
    var torrent = find(await list(key));
    if (torrent == null) {
      onStatus?.call('Agregando a TorBox…');
      await addMagnet(key, magnetFor(stream.infoHash, stream.trackers));
    }
    final deadline = DateTime.now().add(waitUpTo);
    while (torrent == null || !torrent.ready) {
      if (cancel?.cancelled == true) {
        throw const TorBoxError('Cancelado. Quedó en tu cuenta de TorBox.');
      }
      if (DateTime.now().isAfter(deadline)) {
        final pct = ((torrent?.progress ?? 0) * 100).toInt();
        throw TorBoxError(
          'TorBox lo sigue descargando ($pct %). Quedó en tu cuenta; '
          'vuelve a intentarlo cuando esté listo.',
        );
      }
      onStatus?.call(
        torrent == null
            ? 'Agregando a TorBox…'
            : 'TorBox: ${stateLabel(torrent)}',
      );
      await Future<void>.delayed(pollEvery);
      if (cancel?.cancelled == true) {
        throw const TorBoxError('Cancelado. Quedó en tu cuenta de TorBox.');
      }
      torrent = find(await list(key));
    }
    final file = pickFile(torrent, stream.filename, stream.fileIdx);
    if (file == null) {
      throw const TorBoxError('Ese torrent no tiene un video reproducible.');
    }
    return permalink(key, torrent.id, file.id);
  }
}

/// Orden natural: «Ep 2» antes que «Ep 10» (como Android).
int naturalCompare(String a, String b) {
  final chunk = RegExp(r'\d+|\D+');
  final x = chunk.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final y = chunk.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i];
    final q = y[i];
    final pDigit = RegExp(r'^\d').hasMatch(p);
    final qDigit = RegExp(r'^\d').hasMatch(q);
    final c = pDigit && qDigit
        ? BigInt.parse(p).compareTo(BigInt.parse(q))
        : p.compareTo(q);
    if (c != 0) return c;
  }
  return x.length - y.length;
}

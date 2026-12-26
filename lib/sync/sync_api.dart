import 'dart:convert';

import 'package:http/http.dart' as http;

/// Cliente del servidor de la cuenta familiar (Cloudflare Worker atv-sync),
/// compatible con `SyncApi` de ATV+ para Android.
class SyncApi {
  SyncApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const String defaultUrl = 'https://atv-sync.18deken.workers.dev';

  static String normalizeUrl(String u) {
    var s = u.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isNotEmpty && !s.toLowerCase().startsWith('http')) {
      s = 'https://$s';
    }
    return s;
  }

  Future<Map<String, dynamic>> _call(
    String url, {
    String method = 'GET',
    String? token,
    Map<String, dynamic>? body,
  }) async {
    final headers = <String, String>{
      if (token != null) 'Authorization': 'Bearer $token',
      if (body != null) 'Content-Type': 'application/json',
    };
    final http.Response response;
    try {
      final uri = Uri.parse(url);
      response = switch (method) {
        'POST' => await _client.post(
          uri,
          headers: headers,
          body: body == null ? null : jsonEncode(body),
        ),
        'PUT' => await _client.put(
          uri,
          headers: headers,
          body: body == null ? null : jsonEncode(body),
        ),
        _ => await _client.get(uri, headers: headers),
      };
    } catch (_) {
      throw const SyncApiError(
        'No se pudo conectar con el servidor de sincronización.',
      );
    }
    Map<String, dynamic> decoded = <String, dynamic>{};
    if (response.body.isNotEmpty) {
      try {
        final parsed = jsonDecode(response.body);
        if (parsed is Map<String, dynamic>) decoded = parsed;
      } catch (_) {
        // Respuesta no JSON: se trata como error abajo si el código no es 200.
      }
    }
    if (response.statusCode == 404 && method == 'GET') {
      throw const SyncApiError('No encontrado', code: 404);
    }
    if (response.statusCode != 200) {
      final message = decoded['error'];
      throw SyncApiError(
        message is String && message.isNotEmpty
            ? message
            : 'El servidor respondió ${response.statusCode}.',
        code: response.statusCode,
      );
    }
    return decoded;
  }

  /// `POST /login` con el dato de acceso derivado. Devuelve el token.
  Future<String> login(String base, String user, String auth) async {
    final o = await _call(
      '$base/login',
      method: 'POST',
      body: {'user': user, 'auth': auth},
    );
    final token = o['token'];
    if (token is! String || token.isEmpty) {
      throw const SyncApiError('El servidor no devolvió una sesión válida.');
    }
    return token;
  }

  Future<void> logout(String base, String token) async {
    try {
      await _call('$base/logout', method: 'POST', token: token);
    } catch (_) {
      // Cerrar sesión local no depende de que el servidor responda.
    }
  }

  /// `GET /docs`: índice de documentos sincronizados, nombre → versión.
  Future<Map<String, int>> index(String base, String token) async {
    final o = await _call('$base/docs', token: token);
    final docs = o['docs'];
    if (docs is! Map) return <String, int>{};
    return docs.map((k, v) => MapEntry(k.toString(), v is num ? v.toInt() : 0));
  }

  /// `GET /doc/<name>`: documento cifrado, o null si no existe todavía.
  Future<SyncDoc?> getDoc(String base, String token, String name) async {
    final Map<String, dynamic> o;
    try {
      o = await _call('$base/doc/$name', token: token);
    } on SyncApiError catch (e) {
      if (e.code == 404) return null;
      rethrow;
    }
    final blob = o['blob'];
    return SyncDoc(
      version: o['v'] is num ? (o['v'] as num).toInt() : 0,
      editedAt: o['at'] is num ? (o['at'] as num).toInt() : 0,
      blob: blob is String ? blob : '',
    );
  }

  /// `PUT /doc/<name>`: guarda un documento cifrado. Si otro aparato guardó
  /// antes, el servidor responde 409 (en Android eso es SyncConflict).
  /// La Fase 1 todavía no sube documentos; queda listo para las siguientes.
  Future<int> putDoc(
    String base,
    String token,
    String name, {
    required int baseVersion,
    required int editedAt,
    required String blob,
  }) async {
    final o = await _call(
      '$base/doc/$name',
      method: 'PUT',
      token: token,
      body: {'base': baseVersion, 'at': editedAt, 'blob': blob},
    );
    return o['v'] is num ? (o['v'] as num).toInt() : 0;
  }
}

class SyncDoc {
  const SyncDoc({
    required this.version,
    required this.editedAt,
    required this.blob,
  });

  final int version;
  final int editedAt;
  final String blob;
}

class SyncApiError implements Exception {
  const SyncApiError(this.message, {this.code = 0});
  final String message;
  final int code;
  @override
  String toString() => message;
}

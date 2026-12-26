import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'sync_crypto.dart';

/// Sesión guardada en el aparato: servidor, usuario, token y la llave de
/// cifrado (en hex). La contraseña nunca se guarda. Todo va al almacén
/// seguro del sistema (Keychain en iOS, Keystore en Android).
class SyncSession {
  const SyncSession({
    required this.url,
    required this.user,
    required this.token,
    required this.keyHex,
  });

  final String url;
  final String user;
  final String token;
  final String keyHex;

  List<int> get encKey => SyncCrypto.unhex(keyHex);
}

/// Derivación de llaves en un isolate aparte: PBKDF2 con 100 000
/// iteraciones tarda y no debe congelar la pantalla de inicio de sesión.
Future<DerivedKeys> deriveInIsolate(String user, String password) {
  return compute(_deriveEntry, <String>[user, password]);
}

Future<DerivedKeys> _deriveEntry(List<String> args) {
  return SyncCrypto.derive(args[0], args[1]);
}

class SessionStore {
  SessionStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _sessionKey = 'atv.session';
  static const _guestKey = 'atv.guest';
  static const _profileKey = 'atv.profile';

  Future<SyncSession?> loadSession() async {
    final raw = await _storage.read(key: _sessionKey);
    if (raw == null) return null;
    try {
      final o = jsonDecode(raw) as Map<String, dynamic>;
      return SyncSession(
        url: o['url']?.toString() ?? '',
        user: o['user']?.toString() ?? '',
        token: o['token']?.toString() ?? '',
        keyHex: o['key']?.toString() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(SyncSession session) {
    return _storage.write(
      key: _sessionKey,
      value: jsonEncode({
        'url': session.url,
        'user': session.user,
        'token': session.token,
        'key': session.keyHex,
      }),
    );
  }

  Future<void> clearSession() async {
    await _storage.delete(key: _sessionKey);
    await _storage.delete(key: _profileKey);
  }

  Future<bool> isGuest() async => (await _storage.read(key: _guestKey)) == '1';

  Future<void> setGuest(bool guest) async {
    if (guest) {
      await _storage.write(key: _guestKey, value: '1');
    } else {
      await _storage.delete(key: _guestKey);
    }
  }

  Future<String?> loadProfileId() => _storage.read(key: _profileKey);

  Future<void> saveProfileId(String? id) async {
    if (id == null) {
      await _storage.delete(key: _profileKey);
    } else {
      await _storage.write(key: _profileKey, value: id);
    }
  }
}

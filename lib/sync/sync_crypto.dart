import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Cifrado compatible con ATV+ para Android (`Sync.kt` en atv-player).
///
/// - Llave maestra: PBKDF2-HMAC-SHA256, 100 000 iteraciones, salt
///   `atv-sync:<usuario en minúsculas>`, contraseña en UTF-8.
/// - Llave de cifrado: HMAC-SHA256(maestra, "enc") — nunca sale del aparato.
/// - Dato de acceso: HMAC-SHA256(maestra, "auth") en hex — es lo único que
///   se manda al servidor para iniciar sesión.
/// - Documento cifrado: `1:<iv hex>:<ciphertext hex>`, donde el texto plano
///   es el JSON comprimido con gzip y el ciphertext AES-256-GCM lleva la
///   etiqueta de autenticación (16 bytes) al final, igual que en Java.
class SyncCrypto {
  static const int iterations = 100000;

  static final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
  );
  static final AesGcm _aesGcm = AesGcm.with256bits();

  /// Deriva (llave de cifrado, dato de acceso en hex) desde usuario y
  /// contraseña. Es trabajo pesado: llámalo desde un isolate (ver
  /// [deriveInIsolate] en `sync_session.dart`).
  static Future<DerivedKeys> derive(String user, String password) async {
    final master = await _pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: utf8.encode('atv-sync:${user.trim().toLowerCase()}'),
    );
    final masterBytes = await master.extractBytes();
    final enc = await _hmac(masterBytes, utf8.encode('enc'));
    final auth = await _hmac(masterBytes, utf8.encode('auth'));
    return DerivedKeys(encKey: enc, authHex: hex(auth));
  }

  static Future<List<int>> _hmac(List<int> key, List<int> data) async {
    final mac = await Hmac.sha256().calculateMac(
      data,
      secretKey: SecretKey(key),
    );
    return mac.bytes;
  }

  /// PBKDF2-HMAC-SHA256 crudo, expuesto para pruebas con vectores conocidos.
  static Future<List<int>> pbkdf2Raw({
    required List<int> password,
    required List<int> salt,
    required int iterations,
    int bits = 256,
  }) async {
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: bits,
    );
    final key = await algorithm.deriveKey(
      secretKey: SecretKey(password),
      nonce: salt,
    );
    return key.extractBytes();
  }

  /// Cifra [text] (JSON) y devuelve el blob `1:<iv>:<ciphertext>` en hex.
  static Future<String> encrypt(List<int> encKey, String text) async {
    final iv = List<int>.generate(12, (_) => Random.secure().nextInt(256));
    final plain = gzip.encode(utf8.encode(text));
    final box = await _aesGcm.encrypt(
      plain,
      secretKey: SecretKey(encKey),
      nonce: iv,
    );
    // Java (AES/GCM) pega la etiqueta al final del ciphertext; hacemos igual.
    final combined = <int>[...box.cipherText, ...box.mac.bytes];
    return '1:${hex(iv)}:${hex(combined)}';
  }

  /// Descifra un blob `1:<iv>:<ciphertext>` y devuelve el JSON original.
  static Future<String> decrypt(List<int> encKey, String blob) async {
    final parts = blob.split(':');
    if (parts.length != 3 || parts[0] != '1') {
      throw const SyncCryptoError('Formato de datos desconocido');
    }
    final iv = unhex(parts[1]);
    final combined = unhex(parts[2]);
    if (iv.length != 12 || combined.length < 16) {
      throw const SyncCryptoError('Formato de datos desconocido');
    }
    final cipherText = combined.sublist(0, combined.length - 16);
    final tag = combined.sublist(combined.length - 16);
    final List<int> plain;
    try {
      plain = await _aesGcm.decrypt(
        SecretBox(cipherText, nonce: iv, mac: Mac(tag)),
        secretKey: SecretKey(encKey),
      );
    } on SecretBoxAuthenticationError {
      throw const SyncCryptoError(
        'No se pudieron descifrar los datos (¿otra contraseña?)',
      );
    }
    return utf8.decode(gzip.decode(plain));
  }

  static String hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List unhex(String s) {
    if (s.length.isOdd) {
      throw const SyncCryptoError('Formato de datos desconocido');
    }
    final out = Uint8List(s.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(s.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}

class DerivedKeys {
  const DerivedKeys({required this.encKey, required this.authHex});

  /// Llave AES-256 para los documentos. Nunca se manda al servidor.
  final List<int> encKey;

  /// Dato de acceso que se manda a `POST /login`.
  final String authHex;
}

class SyncCryptoError implements Exception {
  const SyncCryptoError(this.message);
  final String message;
  @override
  String toString() => message;
}

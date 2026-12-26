import 'dart:convert';
import 'dart:io';

import 'package:atv_plus/sync/sync_crypto.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PBKDF2-HMAC-SHA256 (vectores calculados con Python hashlib)', () {
    test('1 iteración', () async {
      final out = await SyncCrypto.pbkdf2Raw(
        password: utf8.encode('password'),
        salt: utf8.encode('salt'),
        iterations: 1,
      );
      expect(
        SyncCrypto.hex(out),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
    });

    test('2 iteraciones', () async {
      final out = await SyncCrypto.pbkdf2Raw(
        password: utf8.encode('password'),
        salt: utf8.encode('salt'),
        iterations: 2,
      );
      expect(
        SyncCrypto.hex(out),
        'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
      );
    });

    test('derivación completa compatible con Android', () async {
      // Calculado independientemente:
      //   master = pbkdf2_hmac('sha256', b'clave-de-prueba',
      //                        b'atv-sync:familia', 100000, 32)
      //   enc  = HMAC-SHA256(master, b'enc')
      //   auth = HMAC-SHA256(master, b'auth')
      final keys = await SyncCrypto.derive('Familia', 'clave-de-prueba');
      expect(
        SyncCrypto.hex(keys.encKey),
        'b27ad033b13e3c3b69b1e40bbc07350492693533b2a2664368721e158432e7a7',
      );
      expect(
        keys.authHex,
        'bd4232b2672c08fd523d4558df17a2b05ec1df3b5c2e8240200d0ef195cbde75',
      );
    });
  });

  group('blob 1:<iv>:<ciphertext> (AES-256-GCM sobre gzip)', () {
    final encKey = SyncCrypto.unhex(
      'b27ad033b13e3c3b69b1e40bbc07350492693533b2a2664368721e158432e7a7',
    );

    test('descifra un blob generado fuera de Dart (Node crypto)', () async {
      // IV fijo 0102…0c, texto {"profiles":[{"id":"p1","name":"Alberto"}]}
      // comprimido con gzip y cifrado con AES-256-GCM, etiqueta al final,
      // igual que hace Java en la app de Android.
      const blob =
          '1:0102030405060708090a0b0c:'
          '6b447caae427ee5277fd11b992be20e90906b36eb4511175a8b7594dc5a8266c1'
          'c6e23759ad7b8910b3f9273c49bba04a6eb922e0e6fb21726714ab0d62aa7f55'
          'ebe86915972663db59e11e2004c12';
      final text = await SyncCrypto.decrypt(encKey, blob);
      expect(text, '{"profiles":[{"id":"p1","name":"Alberto"}]}');
    });

    test('cifrar y descifrar devuelve el JSON original', () async {
      const original = '{"cfg":{"sources":[]},"profiles":[]}';
      final blob = await SyncCrypto.encrypt(encKey, original);
      expect(blob, startsWith('1:'));
      expect(blob.split(':'), hasLength(3));
      expect(await SyncCrypto.decrypt(encKey, blob), original);
    });

    test('una llave distinta no descifra', () async {
      final blob = await SyncCrypto.encrypt(encKey, '{"a":1}');
      final otherKey = List<int>.filled(32, 7);
      expect(
        () => SyncCrypto.decrypt(otherKey, blob),
        throwsA(isA<SyncCryptoError>()),
      );
    });

    test('formato desconocido se rechaza', () async {
      expect(
        () => SyncCrypto.decrypt(encKey, '2:00:00'),
        throwsA(isA<SyncCryptoError>()),
      );
    });
  });

  group('gzip', () {
    test('comprime y descomprime JSON en UTF-8', () {
      const text = '{"name":"Películas y series"}';
      final compressed = gzip.encode(utf8.encode(text));
      expect(utf8.decode(gzip.decode(compressed)), text);
    });
  });

  group('hex', () {
    test('hex y unhex son inversos', () {
      final bytes = [0, 1, 15, 16, 171, 255];
      expect(SyncCrypto.hex(bytes), '00010f10abff');
      expect(SyncCrypto.unhex('00010f10abff'), bytes);
    });
  });
}

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'addons/addons.dart';
import 'live/models.dart';
import 'vod/library_store.dart';
import 'sync/models.dart';
import 'sync/sync_api.dart';
import 'sync/sync_crypto.dart';
import 'sync/sync_session.dart';

enum AppPhase {
  /// Restaurando sesión guardada.
  loading,

  /// Sin sesión: pantalla de inicio de sesión.
  signedOut,

  /// Sesión activa, falta elegir perfil.
  pickProfile,

  /// Dentro de la app (con cuenta y perfil, o sin cuenta).
  home,
}

/// Estado general de ATV+ (cuenta familiar, perfiles y listas).
class AppState extends ChangeNotifier {
  AppState({SyncApi? api, SessionStore? store})
    : _api = api ?? SyncApi(),
      _store = store ?? SessionStore();

  final SyncApi _api;
  final SessionStore _store;

  AppPhase phase = AppPhase.loading;
  SyncSession? session;
  bool guest = false;
  List<Profile> profiles = const [];
  Profile? profile;
  SyncSummary? summary;

  /// Listas IPTV de la cuenta familiar (`cfg.sources`), solo en memoria:
  /// traen credenciales y no se escriben en disco.
  List<LiveSource> sources = const [];

  /// Clave TMDB de la configuración familiar (`cfg.tmdbKey`), solo en
  /// memoria: nunca se escribe en disco ni va en el repo.
  String tmdbKey = '';

  /// Addons de la cuenta familiar (`cfg.addons`), solo en memoria:
  /// sus URL pueden traer configuración personal y no van a disco.
  List<Addon> addons = const [];

  /// Clave de TorBox de la cuenta familiar (`cfg.torboxKey`), solo
  /// en memoria: nunca se escribe en disco ni va en el repo.
  String torboxKey = '';
  String lang = 'es-MX';

  /// Ligas de Deportes elegidas en Android (`cfg.leagues`). Vacío =
  /// las de fábrica.
  Set<String> leagues = const {};

  /// Biblioteca ya sincronizada por perfil (historial, Mi lista,
  /// vistos), leída de los documentos `p.<perfil>`. Solo lectura.
  Map<String, SyncedLibrary> syncedLibraries = const {};

  String? syncError;
  bool syncing = false;

  bool get signedIn => session != null;

  Future<void> restore() async {
    session = await _store.loadSession();
    guest = await _store.isGuest();
    if (session == null) {
      phase = guest ? AppPhase.home : AppPhase.signedOut;
      notifyListeners();
      return;
    }
    await refreshSync();
    final savedProfileId = await _store.loadProfileId();
    profile = profiles.where((p) => p.id == savedProfileId).firstOrNull;
    phase = _phaseAfterSync();
    notifyListeners();
  }

  AppPhase _phaseAfterSync() {
    if (session == null) return guest ? AppPhase.home : AppPhase.signedOut;
    if (profiles.isNotEmpty && profile == null) return AppPhase.pickProfile;
    return AppPhase.home;
  }

  /// Inicia sesión contra el servidor de la cuenta familiar y descarga los
  /// documentos. Devuelve un mensaje de error, o null si todo salió bien.
  Future<String?> signIn({
    required String url,
    required String user,
    required String password,
  }) async {
    final base = SyncApi.normalizeUrl(url);
    final cleanUser = user.trim();
    if (base.isEmpty || cleanUser.isEmpty || password.isEmpty) {
      return 'Escribe el servidor, tu usuario y tu contraseña.';
    }
    try {
      final keys = await deriveInIsolate(cleanUser, password);
      final token = await _api.login(base, cleanUser, keys.authHex);
      session = SyncSession(
        url: base,
        user: cleanUser,
        token: token,
        keyHex: SyncCrypto.hex(keys.encKey),
      );
      guest = false;
      await _store.saveSession(session!);
      await _store.setGuest(false);
      profile = null;
      await refreshSync();
      if (syncError != null) {
        // La sesión sí se creó; el error es de lectura y se muestra en la app.
        phase = _phaseAfterSync();
        notifyListeners();
        return null;
      }
      phase = _phaseAfterSync();
      notifyListeners();
      return null;
    } on SyncApiError catch (e) {
      return e.code == 401 || e.code == 403
          ? 'Usuario o contraseña incorrectos.'
          : e.message;
    } catch (_) {
      return 'No se pudo iniciar sesión. Inténtalo otra vez.';
    }
  }

  Future<void> continueAsGuest() async {
    guest = true;
    await _store.setGuest(true);
    phase = AppPhase.home;
    notifyListeners();
  }

  Future<void> signOut() async {
    final current = session;
    if (current != null) {
      await _api.logout(current.url, current.token);
    }
    session = null;
    guest = false;
    profiles = const [];
    sources = const [];
    tmdbKey = '';
    addons = const [];
    torboxKey = '';
    leagues = const {};
    syncedLibraries = const {};
    profile = null;
    summary = null;
    syncError = null;
    await _store.clearSession();
    await _store.setGuest(false);
    phase = AppPhase.signedOut;
    notifyListeners();
  }

  Future<void> chooseProfile(Profile chosen) async {
    profile = chosen;
    await _store.saveProfileId(chosen.id);
    phase = AppPhase.home;
    notifyListeners();
  }

  void changeProfile() {
    profile = null;
    phase = profiles.isEmpty ? AppPhase.home : AppPhase.pickProfile;
    notifyListeners();
  }

  /// Descarga el índice de documentos y descifra los que existan.
  ///
  /// El documento `family` trae la configuración familiar y los perfiles;
  /// los `p.<perfil>` traen Mi lista, historial y demás datos por perfil.
  /// Solo se lee: las listas y la clave TMDB quedan en memoria y no
  /// se persiste el contenido descifrado.
  Future<void> refreshSync() async {
    final current = session;
    if (current == null || syncing) return;
    syncing = true;
    syncError = null;
    notifyListeners();
    try {
      final index = await _api.index(current.url, current.token);
      var decrypted = 0;
      var failed = 0;
      var sourceCount = 0;
      var addonCount = 0;
      List<LiveSource> foundSources = const [];
      List<Profile> foundProfiles = const [];
      var foundTmdbKey = '';
      List<Addon> foundAddons = const [];
      var foundTorboxKey = '';
      var foundLang = 'es-MX';
      Set<String> foundLeagues = const {};
      final foundLibraries = <String, SyncedLibrary>{};

      for (final name in index.keys) {
        try {
          final doc = await _api.getDoc(current.url, current.token, name);
          if (doc == null || doc.blob.isEmpty) {
            failed++;
            continue;
          }
          final text = await SyncCrypto.decrypt(current.encKey, doc.blob);
          final parsed = jsonDecode(text);
          decrypted++;
          if (name == 'family' && parsed is Map<String, dynamic>) {
            final rawProfiles = parsed['profiles'];
            if (rawProfiles is List) {
              foundProfiles = rawProfiles
                  .whereType<Map<String, dynamic>>()
                  .map(Profile.fromJson)
                  .where((p) => p.id.isNotEmpty && p.name.isNotEmpty)
                  .toList();
            }
            final cfg = parsed['cfg'];
            if (cfg is Map<String, dynamic>) {
              final rawSources = cfg['sources'];
              if (rawSources is List) {
                sourceCount = rawSources.length;
                foundSources = rawSources
                    .whereType<Map<String, dynamic>>()
                    .map(LiveSource.fromCfgJson)
                    .where((s) => s.enabled && (s.isXtream || s.isM3u))
                    .toList();
              }
              final rawAddons = cfg['addons'];
              if (rawAddons is List) addonCount = rawAddons.length;
              foundAddons = Addons.fromCfg(rawAddons);
              foundTmdbKey = cfg['tmdbKey']?.toString() ?? '';
              foundTorboxKey = cfg['torboxKey']?.toString() ?? '';
              final rawLang = cfg['lang']?.toString() ?? '';
              if (rawLang.isNotEmpty) foundLang = rawLang;
              final rawLeagues = cfg['leagues'];
              if (rawLeagues is List) {
                foundLeagues = rawLeagues
                    .map((e) => e.toString())
                    .where((e) => e.isNotEmpty)
                    .toSet();
              }
            }
          }
          if (name.startsWith('p.') && parsed is Map<String, dynamic>) {
            foundLibraries[name.substring(2)] = SyncedLibrary.fromProfileDoc(
              parsed,
            );
          }
        } catch (_) {
          failed++;
        }
      }

      profiles = foundProfiles;
      sources = foundSources;
      tmdbKey = foundTmdbKey;
      addons = foundAddons;
      torboxKey = foundTorboxKey;
      lang = foundLang;
      leagues = foundLeagues;
      syncedLibraries = foundLibraries;
      if (profile != null && !profiles.any((p) => p.id == profile!.id)) {
        profile = null;
      }
      summary = SyncSummary(
        documents: index.length,
        decrypted: decrypted,
        failed: failed,
        sources: sourceCount,
        addons: addonCount,
        at: DateTime.now(),
      );
      if (index.isNotEmpty && decrypted == 0) {
        syncError =
            'Se descargaron los documentos, pero no se pudieron descifrar. '
            'Revisa que la contraseña sea la de la cuenta familiar.';
      }
    } on SyncApiError catch (e) {
      syncError = e.code == 401 || e.code == 403
          ? 'La sesión ya no es válida. Cierra sesión e inicia otra vez.'
          : e.message;
    } catch (_) {
      syncError = 'No se pudo sincronizar. Revisa tu conexión.';
    } finally {
      syncing = false;
      notifyListeners();
    }
  }
}

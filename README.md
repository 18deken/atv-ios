# ATV+ para iPhone y iPad

La app de la familia para ver películas, series, deportes y TV en vivo,
ahora también en iPhone y iPad. Es el puerto en Flutter de ATV+ para
Android ([atv-player](https://github.com/18deken/atv-player)): misma
cuenta familiar, mismos perfiles, mismas listas y addons.

La app viene vacía: el contenido lo agregas tú con tus listas IPTV y tus
addons, guardados cifrados en tu cuenta familiar. Inicias sesión y ya
están ahí, junto con los perfiles, Mi lista y lo que vas viendo. También
puedes usarla sin cuenta.

## Fases

| Fase | Qué incluye | Estado |
|---|---|---|
| 1 | Base de la app, inicio de sesión con la cuenta familiar, perfiles | ✅ Esta versión |
| 2 | TV en vivo (Xtream/M3U), guía de canales y reproductor | En construcción |
| 3 | Películas y series (fichas, fuentes, Seguir viendo) | En construcción |
| 4 | Deportes, guía completa y TorBox | En construcción |

## Cuenta familiar y cifrado

Compatible con la app de Android, sin cambios en el servidor
(atv-sync, un Cloudflare Worker):

- La llave maestra se deriva en el aparato con PBKDF2-HMAC-SHA256
  (100 000 iteraciones, salt `atv-sync:<usuario>`).
- De ella salen la llave de cifrado AES-256-GCM (nunca sale del aparato)
  y el dato de acceso que se manda a `POST /login`.
- Los documentos (`family`, `p.<perfil>`) viajan cifrados como
  `1:<iv>:<ciphertext>` sobre el JSON comprimido con gzip.
- La sesión se guarda en el almacén seguro del sistema (Keychain en iOS).
  La contraseña nunca se guarda ni se manda.

## Compilar

No necesitas una Mac para trabajar en el proyecto:

```bash
flutter pub get
flutter analyze
flutter test
```

- **Probar en Android** (por ejemplo en un celular): `flutter run` con un
  aparato conectado. La app es la misma que en iOS.
- **Compilar para iOS sin Mac**: el workflow de GitHub Actions
  (`.github/workflows/ci.yml`) compila en una Mac en la nube con
  `flutter build ios --no-codesign` en cada cambio. Eso verifica que el
  código compila para iPhone/iPad, pero no produce una app instalable:
  para instalar en un iPhone real hace falta firmarla.

## Distribución, con honestidad

- **App Store**: improbable. Una app con addons y torrents casi seguro
  no pasa la revisión de Apple.
- **Uso familiar**: TestFlight o instalación directa, y eso requiere la
  cuenta de Apple Developer (99 USD al año) para firmar la app.
- Sin esa cuenta, el camino es compilar y probar en Android y verificar
  la compilación iOS en la nube.

## Iconos

Este repositorio se subió con una herramienta que solo admite archivos de
texto, así que **no incluye los iconos PNG binarios** que genera Flutter
por omisión. El proyecto compila sin ellos (catálogo de assets de iOS sin
archivos faltantes e icono adaptativo de Android en XML). Cuando se
quiera el icono definitivo de ATV+, se agregan los PNG desde una copia
local del repositorio.

## Estructura

- `lib/main.dart` — pantallas: inicio de sesión, perfiles, shell y ajustes.
- `lib/app_state.dart` — estado general y sincronización de lectura.
- `lib/sync/` — cliente compatible con atv-sync: cifrado, API y sesión.
- `test/` — pruebas del cifrado contra vectores calculados fuera de Dart.

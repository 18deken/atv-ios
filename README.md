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
| 1 | Base de la app, inicio de sesión con la cuenta familiar, perfiles | ✅ Hecha |
| 2 | TV en vivo (Xtream/M3U), favoritos, recientes y reproductor | ✅ Hecha |
| 3 | Películas y series (fichas, fuentes, Seguir viendo) | ✅ Hecha |
| 4 | Deportes y guía completa (XMLTV) | ✅ Esta versión |
| 5 | Addons y TorBox | En construcción |

## TV en vivo (Fase 2)

- **Listas de tu cuenta**: al iniciar sesión se leen las fuentes de
  `cfg.sources` tal como las guarda ATV+ para Android (Xtream y M3U).
  Viven solo en memoria; nunca se escriben en disco ni en este repo.
- **Sin cuenta**: puedes agregar una lista a mano (Xtream con
  servidor/usuario/contraseña, o M3U por dirección). Se guarda en el
  almacén seguro del aparato y se puede quitar cuando quieras.
- **Canales**: selector de lista, categorías, buscador, logos y lista
  virtualizada para listas grandes. Se guarda una copia de canales por
  12 horas en el sandbox privado de la app para abrir al instante;
  el botón de actualizar fuerza la descarga.
- **Favoritos y recientes** por perfil, guardados localmente en el
  almacén seguro. Todavía **no** se escriben de vuelta a la cuenta
  familiar: el formato sincronizado de Android usa claves de canal
  unificado que aquí aún no se reproducen.
- **Reproductor**: [media_kit](https://pub.dev/packages/media_kit)
  (libmpv), porque el reproductor de Apple solo acepta HLS/MP4 y las
  listas traen TS/MKV y códecs que AVPlayer no traga. media_kit cubre
  iOS y Android con el mismo código, a cambio de una app más pesada
  (libmpv y sus códecs van dentro; revisa su licencia LGPL si algún
  día se distribuye fuera de la familia). Pantalla completa, volumen,
  zapping anterior/siguiente dentro de la categoría actual y, en
  listas Xtream, programa actual y siguiente de la guía corta.
- La guía XMLTV completa llegó en la Fase 4 (abajo).

## Películas y series (Fase 3)

- **Catálogos de tus listas**: las mismas fuentes de la Fase 2. En
  Xtream se leen películas (`get_vod_streams`) y series (`get_series`)
  con sus categorías; en M3U cada elemento se clasifica como en vivo,
  película o serie (por `tvg-type`, por la dirección `/movie/` o
  `/series/`, por el grupo o por la extensión, igual que Android) y
  los episodios se agrupan por serie según el SxxExx del nombre.
- **Pestañas Películas y Series**: selector de lista, categorías,
  buscador por título, orden recientes o A–Z y cuadrícula de pósters
  virtualizada para listas grandes. Copia del catálogo por 12 horas en
  el sandbox privado; el botón de actualizar fuerza la descarga.
- **Ficha**: póster/fondo, año, duración, género, sinopsis, reparto y
  dirección. Primero con los datos del proveedor Xtream
  (`get_vod_info` / `get_series_info`) y, si hay clave de TMDB, se
  enriquece con TMDB (búsqueda por título/año o el id que ya trae la
  lista). La clave **no va en el código**: se usa la de tu cuenta
  familiar (`cfg.tmdbKey`, solo en memoria) o una que pegues en
  Ajustes → Fichas de TMDB, guardada en el almacén seguro del aparato.
  Sin clave todo funciona con los datos de la lista.
- **Series**: temporadas y episodios (Xtream los pide al abrir la
  ficha; en M3U ya vienen agrupados), marcar visto, siguiente
  episodio desde el reproductor.
- **Reproductor**: el mismo media_kit de la Fase 2, con barra de
  progreso, ±10 segundos, pantalla completa y **reanudar posición**.
- **Inicio real**: Seguir viendo, Mi lista y películas/series
  recientes de la lista activa.
- **Biblioteca por perfil**: el historial, Mi lista y vistos que ya
  trae tu cuenta familiar de Android **se leen** y se muestran (Seguir
  viendo junta lo sincronizado con lo de este aparato, respetando lo
  que quitaste en Android). Lo nuevo (progreso, Mi lista, vistos) se
  guarda **localmente** en el almacén seguro: todavía **no** se
  escribe de vuelta al sync, porque el merge de documentos es
  delicado y un error podría corromper datos de toda la familia.
  Queda para una fase posterior, con el merge probado.
## Deportes y guía (Fase 4)

- **Guía XMLTV completa**: en M3U se usa la `epgUrl` de la fuente o
  la que declara la cabecera de la lista (`url-tvg` / `x-tvg-url`);
  en Xtream, el `xmltv.php` estándar del servidor. Acepta `.xml` y
  `.gz`, se parsea en segundo plano quedándose solo con los canales
  de tus listas y la ventana de hoy a 36 horas, y se guarda una
  copia por 6 horas en el sandbox privado. El emparejamiento es por
  `tvg-id` / `epg_channel_id` y, si no, por nombre normalizado,
  igual que Android.
- **Ahora/después en En vivo**: cada canal muestra el programa
  actual, el siguiente y el progreso (también en M3U, cerrando el
  límite de la Fase 2), y el botón de guía (o dejar presionado el
  canal) abre la **guía del día** de ese canal con el programa
  actual marcado. La parrilla completa estilo Sky (todos los
  canales por horas, con la lista curada de canales mexicanos y
  logos de atv-epg) **no** está en esta fase: queda como límite
  documentado. Si la guía falla o la lista no trae, TV en vivo
  sigue funcionando sin programas; en Xtream el reproductor sigue
  pidiendo la guía corta como respaldo.
- **Pestaña Deportes**: partidos de hoy y próximos desde la API
  pública de ESPN (sin clave; no es oficial y puede cambiar),
  agrupados por liga, con hora local, estado y marcador en vivo.
  Las ligas salen de `cfg.leagues` de tu cuenta familiar (las que
  elegiste en Android); sin cuenta se usan las de fábrica.
- **Ver el partido**: tocar un partido busca canales compatibles en
  todas tus listas (canal dedicado con los equipos, canal que lo
  trae en la guía a esa hora, o el que lo transmite según ESPN) y
  ofrece reproducir el que elijas. Si ninguno coincide, lo dice
  claro en vez de inventar.
- **Lucha libre**: los canales WWE/AEW de tus listas aparecen en
  Deportes para verlos en vivo. El catálogo TMDB de funciones
  (WrestleMania, All In…) queda como límite documentado.

## Addons y TorBox (Fase 5)

- **Addons tipo Stremio**: los de tu cuenta familiar (`cfg.addons`,
  con su manifest, encendido y permiso de torrents tal como los
  guarda Android) se leen al iniciar sesión y viven **solo en
  memoria**. Sin cuenta, o además de esos, puedes agregar uno a
  mano en Ajustes → Addons pegando la URL de su `manifest.json`;
  los manuales se guardan en el almacén seguro del aparato, se
  pueden apagar y quitar. La app sigue viniendo vacía: ningún addon
  va en el código.
- **Fuentes en la ficha**: en cada película aparece la sección
  «Fuentes de addons» y en cada episodio el botón de addons. Se
  pregunta a todos los addons activos en paralelo (20 s por addon,
  con ids IMDb `tt…` y TMDB `tmdb:…`, igual que Android) sin
  bloquear el Reproducir de tu lista. Cada fuente muestra addon,
  calidad y tamaño si el addon los declara, en el orden que trae
  cada addon; si uno falla o no tiene el título, queda explicado
  en una línea y los demás siguen. Para identificar el título hace
  falta su id de TMDB (el que trae la lista o el que se encuentra
  con clave de TMDB); sin id, la sección lo dice claro.
- **Enlaces directos** se reproducen con media_kit, con las
  cabeceras que pida el addon (`proxyHeaders`). Los enlaces
  externos se descartan, como en Android.
- **Torrent vía TorBox, sin P2P en el aparato**: en iOS no hay
  descarga P2P dentro de la app (eso de Android no se porta). Una
  fuente torrent (infoHash o magnet) se prepara en tu cuenta de
  TorBox: se busca, se agrega si no está, se espera con progreso y
  botón de cancelar (hasta ~90 s; si sigue descargando, queda en
  tu cuenta y se reintenta luego) y se reproduce el archivo de
  video elegido (por nombre, índice o el más grande) como enlace
  directo. La clave **no va en el código**: se usa la de tu cuenta
  familiar (`cfg.torboxKey`, solo en memoria) o una que pegues en
  Ajustes → TorBox, guardada en el almacén seguro. Sin clave, al
  tocar una fuente torrent la app explica cómo configurarla y las
  fuentes directas siguen funcionando.
- **Límites de esta fase**: no hay catálogos de addons en
  Inicio/Explorar ni fichas de addon (en Android sí; aquí el foco
  es ver contenido desde la ficha), no hay subtítulos de addons,
  no hay «Mis torrents» ni descargas web (webdl) de TorBox, y las
  fuentes de addon no se escriben de vuelta al sync. Con addons y
  torrents, la App Store sigue sin ser viable: distribución
  familiar por TestFlight o instalación directa.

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
  para instalar en un iPhone real hace falta firmarla. Nota: la
  compilación iOS de la Fase 3 se reintentó el 2026-12-27 porque GitHub
  canceló el primer intento al no asignar una Mac (runner macOS) a
  tiempo; fue un problema de infraestructura, no del código. Lo mismo
  pasó con la Fase 5: su compilación iOS se reintentó el 2026-12-27
  porque GitHub canceló el primer intento al no asignar runner macOS,
  y se reintentó por segunda vez el 2026-12-28 porque GitHub también
  canceló ese reintento sin asignar runner macOS.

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
- `lib/live/` — TV en vivo: modelos, lector M3U, cliente Xtream
  (en vivo, películas y series), guía XMLTV (descarga, parseo en
  segundo plano, copia), catálogo de canales compartido, almacén
  local (listas manuales, favoritos, recientes, copia de canales),
  la pestaña con el reproductor y la guía del día por canal.
- `lib/sports/` — Deportes: cliente ESPN (sin clave), ligas,
  emparejamiento partido-canal, lucha libre por etiqueta y la
  pestaña de partidos.
- `lib/addons/` — addons tipo Stremio (manifest, fuentes en la
  ficha, addons manuales en almacén seguro) y cliente TorBox
  (resolver torrent a enlace directo, sin P2P en el aparato).
- `lib/vod/` — películas y series: modelos y títulos, catálogos con
  copia, cliente TMDB, biblioteca por perfil (Mi lista, progreso,
  vistos), Inicio, pestañas de catálogo, ficha y reproductor VOD.
- `test/` — pruebas del cifrado, de TV en vivo (M3U, URLs Xtream,
  guía corta, favoritos/recientes), de películas/series
  (clasificación M3U, URLs e info Xtream, TMDB, biblioteca) y de
  guía/deportes (XMLTV con zonas horarias y gzip, emparejamiento
  canal-guía y partido-canal, parseo ESPN, lucha libre) y de
  addons/TorBox (manifest, fuentes directas/torrent/magnet, orden,
  lectura de `cfg` y respuestas de TorBox).

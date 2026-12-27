import 'package:material_ui/material_ui.dart';

import 'package:media_kit/media_kit.dart';

import 'app_state.dart';
import 'live/live_tab.dart';
import 'sports/sports_tab.dart';
import 'vod/home_tab.dart';
import 'vod/library_store.dart';
import 'vod/models.dart';
import 'vod/vod_tab.dart';
import 'sync/models.dart';
import 'sync/sync_api.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const AtvApp());
}

class AtvApp extends StatefulWidget {
  const AtvApp({super.key});

  @override
  State<AtvApp> createState() => _AtvAppState();
}

class _AtvAppState extends State<AtvApp> {
  final AppState _state = AppState();

  @override
  void initState() {
    super.initState();
    _state.restore();
  }

  @override
  void dispose() {
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ATV+',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE50914),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0B0B0F),
        useMaterial3: true,
      ),
      home: AnimatedBuilder(
        animation: _state,
        builder: (context, _) {
          return switch (_state.phase) {
            AppPhase.loading => const _LoadingScreen(),
            AppPhase.signedOut => LoginScreen(state: _state),
            AppPhase.pickProfile => ProfilePickerScreen(state: _state),
            AppPhase.home => HomeShell(state: _state),
          };
        },
      ),
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _Logo(),
            SizedBox(height: 24),
            CircularProgressIndicator(),
          ],
        ),
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo({this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Text(
      'ATV+',
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w900,
        letterSpacing: 1.5,
        color: const Color(0xFFE50914),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Inicio de sesión
// ---------------------------------------------------------------------------

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.state});

  final AppState state;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _url = TextEditingController(text: SyncApi.defaultUrl);
  final _user = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _showServer = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.state.signIn(
      url: _url.text,
      user: _user.text,
      password: _password.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: _Logo(size: 56)),
                  const SizedBox(height: 8),
                  const Text(
                    'La app de la familia para ver películas, series, '
                    'deportes y TV en vivo.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70),
                  ),
                  const SizedBox(height: 36),
                  TextField(
                    controller: _user,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Usuario de la cuenta familiar',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _busy ? null : _signIn(),
                    decoration: const InputDecoration(
                      labelText: 'Contraseña',
                      prefixIcon: Icon(Icons.lock_outline),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_showServer) ...[
                    const SizedBox(height: 16),
                    TextField(
                      controller: _url,
                      autocorrect: false,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Servidor de sincronización',
                        prefixIcon: Icon(Icons.cloud_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () =>
                          setState(() => _showServer = !_showServer),
                      child: Text(
                        _showServer ? 'Ocultar servidor' : 'Cambiar servidor',
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton(
                    onPressed: _busy ? null : _signIn,
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          )
                        : const Text('Iniciar sesión'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => widget.state.continueAsGuest(),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: const Text('Usar sin cuenta'),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Tus listas, addons y perfiles se descargan cifrados de '
                    'tu cuenta familiar. La contraseña nunca sale de este '
                    'aparato.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Selector de perfiles
// ---------------------------------------------------------------------------

class ProfilePickerScreen extends StatelessWidget {
  const ProfilePickerScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              const _Logo(size: 36),
              const SizedBox(height: 32),
              const Text(
                '¿Quién está viendo?',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 32),
              Expanded(
                child: Center(
                  child: Wrap(
                    spacing: 24,
                    runSpacing: 24,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final profile in state.profiles)
                        _ProfileTile(
                          profile: profile,
                          onTap: () => state.chooseProfile(profile),
                        ),
                    ],
                  ),
                ),
              ),
              TextButton(
                onPressed: state.signOut,
                child: const Text('Cerrar sesión'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({required this.profile, required this.onTap});

  final Profile profile;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = profile.color != 0
        ? Color(profile.color)
        : const Color(0xFF2A2A35);
    final initial = profile.name.isEmpty ? '?' : profile.name.characters.first;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 42,
            backgroundColor: color,
            child: Text(
              initial.toUpperCase(),
              style: const TextStyle(
                fontSize: 36,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(profile.name, style: const TextStyle(fontSize: 17)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shell principal
// ---------------------------------------------------------------------------

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state});

  final AppState state;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final pages = <Widget>[
      VodHomeTab(
        state: state,
        syncCard: _SyncStatusCard(state: state),
      ),
      LiveTab(state: state),
      SportsTab(state: state),
      VodTab(state: state, kind: VodKind.movie),
      VodTab(state: state, kind: VodKind.series),
      _SettingsTab(state: state),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const _Logo(size: 26),
        actions: [
          if (state.profile != null)
            IconButton(
              tooltip: 'Cambiar de perfil',
              onPressed: state.changeProfile,
              icon: const Icon(Icons.switch_account_outlined),
            ),
        ],
      ),
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Inicio',
          ),
          NavigationDestination(
            icon: Icon(Icons.live_tv_outlined),
            selectedIcon: Icon(Icons.live_tv),
            label: 'En vivo',
          ),
          NavigationDestination(
            icon: Icon(Icons.sports_soccer_outlined),
            selectedIcon: Icon(Icons.sports_soccer),
            label: 'Deportes',
          ),
          NavigationDestination(
            icon: Icon(Icons.movie_outlined),
            selectedIcon: Icon(Icons.movie),
            label: 'Películas',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library),
            label: 'Series',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: 'Ajustes',
          ),
        ],
      ),
    );
  }
}

class _SyncStatusCard extends StatelessWidget {
  const _SyncStatusCard({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    if (!state.signedIn) {
      return const Card(
        child: ListTile(
          leading: Icon(Icons.person_off_outlined),
          title: Text('Sin cuenta'),
          subtitle: Text(
            'Estás usando ATV+ sin cuenta familiar. Inicia sesión en '
            'Ajustes para traer tus listas y perfiles.',
          ),
        ),
      );
    }
    final summary = state.summary;
    final String subtitle;
    if (state.syncing) {
      subtitle = 'Sincronizando con tu cuenta familiar…';
    } else if (state.syncError != null) {
      subtitle = state.syncError!;
    } else if (summary == null) {
      subtitle = 'Todavía no se ha sincronizado en este aparato.';
    } else {
      subtitle =
          '${summary.decrypted} de ${summary.documents} documentos '
          'descifrados · ${summary.sources} listas y ${summary.addons} '
          'addons detectados en tu cuenta.';
    }
    return Card(
      child: ListTile(
        leading: state.syncing
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : Icon(
                state.syncError == null
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off_outlined,
              ),
        title: Text('Cuenta familiar: ${state.session!.user}'),
        subtitle: Text(subtitle),
        trailing: IconButton(
          tooltip: 'Sincronizar ahora',
          onPressed: state.syncing ? null : state.refreshSync,
          icon: const Icon(Icons.sync),
        ),
      ),
    );
  }
}

class _SettingsTab extends StatelessWidget {
  const _SettingsTab({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Text(
          'Ajustes',
          style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 20),
        _SyncStatusCard(state: state),
        const SizedBox(height: 16),
        if (state.signedIn) ...[
          ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('Servidor de sincronización'),
            subtitle: Text(state.session!.url),
          ),
          if (state.profile != null)
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: const Text('Perfil actual'),
              subtitle: Text(state.profile!.name),
              trailing: TextButton(
                onPressed: state.changeProfile,
                child: const Text('Cambiar'),
              ),
            ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: state.signOut,
            icon: const Icon(Icons.logout),
            label: const Text('Cerrar sesión'),
          ),
        ] else ...[
          FilledButton.icon(
            onPressed: state.signOut,
            icon: const Icon(Icons.login),
            label: const Text('Iniciar sesión con la cuenta familiar'),
          ),
        ],
        const SizedBox(height: 16),
        _TmdbKeyTile(state: state),
        const SizedBox(height: 32),
        const ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('ATV+ para iPhone y iPad'),
          subtitle: Text(
            'Fase 3 · cuenta familiar, TV en vivo, películas y series',
          ),
        ),
      ],
    );
  }
}

/// Clave TMDB opcional para enriquecer fichas. Si la cuenta familiar
/// ya trae una (`cfg.tmdbKey`), se usa esa y no hace falta pegar nada;
/// la clave local se guarda en el almacén seguro del aparato.
class _TmdbKeyTile extends StatefulWidget {
  const _TmdbKeyTile({required this.state});

  final AppState state;

  @override
  State<_TmdbKeyTile> createState() => _TmdbKeyTileState();
}

class _TmdbKeyTileState extends State<_TmdbKeyTile> {
  String _localKey = '';

  @override
  void initState() {
    super.initState();
    VodStore().loadLocalTmdbKey().then((key) {
      if (mounted) setState(() => _localKey = key);
    });
  }

  Future<void> _edit() async {
    final controller = TextEditingController(text: _localKey);
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clave de TMDB'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Opcional: con clave, las fichas traen sinopsis, reparto y '
              'portadas de TMDB. Sin clave se usan los datos de tu lista. '
              'Se guarda solo en este aparato.',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Clave API o token de TMDB',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (saved == null) return;
    await VodStore().saveLocalTmdbKey(saved);
    if (mounted) setState(() => _localKey = saved.trim());
  }

  @override
  Widget build(BuildContext context) {
    final fromAccount = widget.state.tmdbKey.isNotEmpty;
    return ListTile(
      leading: const Icon(Icons.movie_filter_outlined),
      title: const Text('Fichas de TMDB'),
      subtitle: Text(
        fromAccount
            ? 'Usando la clave de tu cuenta familiar.'
            : _localKey.isNotEmpty
            ? 'Usando la clave guardada en este aparato.'
            : 'Sin clave: las fichas usan los datos de tu lista. '
                  'Toca para pegar una clave de TMDB.',
      ),
      trailing: const Icon(Icons.edit_outlined),
      onTap: _edit,
    );
  }
}

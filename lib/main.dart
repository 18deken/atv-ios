import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'sync/models.dart';
import 'sync/sync_api.dart';

void main() {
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
      _HomeTab(state: state),
      const _ComingSoonTab(
        title: 'En vivo',
        phase: 'Fase 2',
        description:
            'Aquí va la TV en vivo con tus listas Xtream y M3U, la guía '
            'de canales y el reproductor.',
        icon: Icons.live_tv,
      ),
      const _ComingSoonTab(
        title: 'Películas',
        phase: 'Fase 3',
        description:
            'Aquí van las películas con portadas, sinopsis, reparto y '
            'fuentes para reproducir.',
        icon: Icons.movie_outlined,
      ),
      const _ComingSoonTab(
        title: 'Series',
        phase: 'Fase 3',
        description:
            'Aquí van las series con temporadas, episodios y Seguir viendo.',
        icon: Icons.video_library_outlined,
      ),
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

class _HomeTab extends StatelessWidget {
  const _HomeTab({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final greeting = state.profile != null
        ? 'Hola, ${state.profile!.name}'
        : 'Hola';
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          greeting,
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        const Text(
          'ATV+ para iPhone y iPad está en construcción por fases. '
          'Esta primera fase ya conecta con tu cuenta familiar.',
          style: TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 24),
        _SyncStatusCard(state: state),
        const SizedBox(height: 24),
        const Text(
          'Lo que sigue',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        const _PhaseRow(
          phase: 'Fase 1',
          title: 'Cuenta familiar y perfiles',
          done: true,
        ),
        const _PhaseRow(phase: 'Fase 2', title: 'TV en vivo y reproductor'),
        const _PhaseRow(phase: 'Fase 3', title: 'Películas y series'),
        const _PhaseRow(phase: 'Fase 4', title: 'Deportes, guía y TorBox'),
      ],
    );
  }
}

class _PhaseRow extends StatelessWidget {
  const _PhaseRow({
    required this.phase,
    required this.title,
    this.done = false,
  });

  final String phase;
  final String title;
  final bool done;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        done ? Icons.check_circle : Icons.radio_button_unchecked,
        color: done ? Colors.greenAccent : Colors.white38,
      ),
      title: Text(title),
      subtitle: Text(phase),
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

class _ComingSoonTab extends StatelessWidget {
  const _ComingSoonTab({
    required this.title,
    required this.phase,
    required this.description,
    required this.icon,
  });

  final String title;
  final String phase;
  final String description;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: Colors.white38),
            const SizedBox(height: 20),
            Text(
              title,
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Chip(label: Text('En construcción · $phase')),
            const SizedBox(height: 16),
            Text(
              description,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ],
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
        const SizedBox(height: 32),
        const ListTile(
          leading: Icon(Icons.info_outline),
          title: Text('ATV+ para iPhone y iPad'),
          subtitle: Text('Fase 1 · cuenta familiar, perfiles y base de la app'),
        ),
      ],
    );
  }
}

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:go_router/go_router.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'config.dart';
import 'theme/app_theme.dart';
import 'services/supabase_service.dart';
import 'utils/pwa_install.dart';
import 'widgets/shared_widgets.dart';
import 'widgets/navigation_guard.dart';
import 'widgets/nav_highlight.dart';
import 'screens/login_screen.dart';
import 'screens/change_password_screen.dart';
import 'screens/home_screen.dart';
import 'screens/recipes_screen.dart';
import 'screens/category_screen.dart';
import 'models/filter_state.dart';
import 'screens/shop_screen.dart';
import 'screens/cart_screen.dart';
import 'screens/checkout_screen.dart';
import 'screens/order_confirmation_screen.dart';
import 'screens/my_recipes_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/recipe_detail_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) usePathUrlStrategy();
  if (kIsWeb) PwaNativeInstall.init();
  await Supabase.initialize(
    url: AppConfig.supabaseUrl,
    anonKey: AppConfig.supabaseAnonKey,
    authOptions: const FlutterAuthClientOptions(
      authFlowType: AuthFlowType.implicit,
    ),
  );
  if (Supabase.instance.client.auth.currentUser != null) {
    try {
      final cart = await Supabase.instance.client
          .from('cart_items').select()
          .eq('user_id', Supabase.instance.client.auth.currentUser!.id);
      CartBadge.update((cart as List).fold<int>(0, (s, i) => s + ((i['quantity'] ?? 1) as int)));
    } catch (_) {}
  }
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HerbalRemedyApp());
}

// â”€â”€ Router â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
final _router = GoRouter(
  initialLocation: '/',
  redirect: (context, state) {
    final isLoggedIn = Supabase.instance.client.auth.currentUser != null;
    final isRemedyRoute = state.uri.path.startsWith('/remedy/');
    // Allow remedy routes for everyone â€” guests see limited view
    if (isRemedyRoute) return null;
    return null;
  },
  routes: [
    GoRoute(
      path: '/',
      builder: (_, __) => const _AuthGate(),
    ),
    GoRoute(
      path: '/download',
      builder: (_, __) => const _DownloadScreen(),
    ),
    GoRoute(path: '/reset-password', builder: (_, __) => const ChangePasswordScreen()),
    GoRoute(path: '/payment-success', builder: (_, __) => const _PaymentSuccessPage()),
    GoRoute(path: '/payment-cancel', builder: (_, __) => const _PaymentCancelPage()),
    GoRoute(
      path: '/remedy/:id',
      builder: (context, state) {
        final id = state.pathParameters['id'] ?? '';
        return _LoggedInRemedyLoader(remedyId: id);
      },
    ),
  ],
);

// â”€â”€ App â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
// Global font scale — updated when user changes it in profile
final ValueNotifier<double> appFontScale = ValueNotifier<double>(1.0);

class HerbalRemedyApp extends StatelessWidget {
  const HerbalRemedyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Remedy Handbook',
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      routerConfig: _router,
      builder: (context, child) {
        return ValueListenableBuilder<double>(
          valueListenable: appFontScale,
          builder: (context, scale, _) {
            final mq = MediaQuery.of(context);
            return MediaQuery(
              data: mq.copyWith(textScaler: TextScaler.linear(scale.clamp(0.8, 1.4))),
              child: child!,
            );
          },
        );
      },
    );
  }
}

// â”€â”€ Auth Gate â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class _AuthGate extends StatefulWidget {
  const _AuthGate();
  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  bool _loggedIn = false;
  bool _checked  = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final stayIn = await SupabaseService.shouldStayLoggedIn();

    // Always listen for auth events — passwordRecovery must be caught
    // even when stayIn is false (user arriving from a reset-password email).
    Supabase.instance.client.auth.onAuthStateChange.listen((data) async {
      if (!mounted) return;
      final session = data.session;
      final event   = data.event;

      // If user opted out of stay-logged-in, ignore other events
      if (!stayIn) return;

      if (session != null && !_checked) {
        try {
          final profile = await SupabaseService.getProfile(session.user.id);
          final scale = (profile?['font_scale'] as num?)?.toDouble() ?? 1.0;
          appFontScale.value = scale.clamp(0.8, 1.4);
        } catch (_) {}
      }
      if (mounted) setState(() { _loggedIn = session != null; _checked = true; });
    });

    if (!stayIn) {
      await SupabaseService.signOut();
      if (mounted) setState(() { _loggedIn = false; _checked = true; });
      return;
    }

    // Safety fallback: if no auth event arrives within 4 s, stop the spinner
    await Future.delayed(const Duration(seconds: 4));
    if (mounted && !_checked) {
      setState(() { _loggedIn = false; _checked = true; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_checked) return const Scaffold(
      body: Center(child: CircularProgressIndicator(color: AppColors.primary)));
    if (!_loggedIn) return const LoginScreen();
    return AppShell(initialIndex: 0);
  }
}

// â”€â”€ App Shell â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class AppShell extends StatefulWidget {
  final int initialIndex;
  const AppShell({super.key, required this.initialIndex});
  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late int _currentIndex;
  final List<GlobalKey<NavigatorState>> _navigatorKeys =
      List.generate(7, (_) => GlobalKey<NavigatorState>());

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    if (!kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkVersion());
    }
  }

  Future<void> _checkVersion() async {
    try {
      const currentVersion = '1.0.27';
      final data = await Supabase.instance.client
          .from('app_version').select().eq('id', 1).single();
      final latest     = data['version']?.toString() ?? currentVersion;
      final forceUpdate = data['force_update'] == true;
      final updateUrl  = data['update_url']?.toString() ?? 'https://remedyhandbook.com/download';
      if (!mounted) return;
      if (latest != currentVersion) {
        showDialog(
          context: context,
          barrierDismissible: !forceUpdate,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF2C1A00),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('Update Available',
                style: TextStyle(color: Color(0xFFF5C518), fontWeight: FontWeight.w700)),
            content: Text('Version $latest is available.\nTap Update Now to download.',
                style: const TextStyle(color: Colors.white70, fontSize: 13)),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Later', style: TextStyle(color: Colors.white54))),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  final uri = Uri.parse(updateUrl);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF5C518),
                    foregroundColor: const Color(0xFF2C1A00)),
                child: const Text('Update Now', style: TextStyle(fontWeight: FontWeight.w700))),
            ],
          ),
        );
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    NavHighlight.reset();
    super.dispose();
  }

  void _switchTab(int index) {
    if (index == _currentIndex) {
      _navigatorKeys[index].currentState?.popUntil((r) => r.isFirst);
    } else {
      // Going to another tab: the menu follows the tab again
      NavHighlight.reset();
      setState(() => _currentIndex = index);
    }
  }

  Future<bool> _onWillPop() async {
    final nav = _navigatorKeys[_currentIndex].currentState;
    if (nav != null && nav.canPop()) {
      nav.pop();
      return false;
    }
    return true;
  }

  Widget _buildTab(Widget screen) => Navigator(
    key: _navigatorKeys[_currentIndex],
    onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => screen),
  );

  @override
  Widget build(BuildContext context) {
    final screens = [
      HomeScreen(onTabSwitch: _switchTab),
      _DirectCategoryScreen(switchTab: _switchTab),
      const RecipesScreen(),
      const ShopScreen(),
      const MyRecipesScreen(),
      const ProfileScreen(),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await _onWillPop();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: Column(children: [const SizedBox.shrink(), Expanded(child: _buildTab(screens[_currentIndex]))]),
        // The menu marks the page on screen. That is the current tab, unless a
        // page of another menu item was opened on top of it (see NavHighlight):
        // the Shop opened by a Buy button is marked as Shop.
        bottomNavigationBar: ValueListenableBuilder<int?>(
          valueListenable: NavHighlight.notifier,
          builder: (_, shown, __) => AppBottomNavBar(
            currentIndex: shown ?? _currentIndex,
            onTap: (i) async {
              final canNav = await NavigationGuard.shouldNavigate(context);
              if (canNav) _switchTab(i);
            },
          ),
        ),
      ),
    );
  }
}

// â”€â”€ Logged In Remedy Loader â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class _LoggedInRemedyLoader extends StatefulWidget {
  final String remedyId;
  const _LoggedInRemedyLoader({required this.remedyId});
  @override
  State<_LoggedInRemedyLoader> createState() => _LoggedInRemedyLoaderState();
}

class _LoggedInRemedyLoaderState extends State<_LoggedInRemedyLoader> {
  Map<String, dynamic>? _remedy;
  bool _loading  = true;
  bool _notFound = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await SupabaseService.supabase
          .from('remedies_full')
          .select()
          .eq('id', widget.remedyId)
          .maybeSingle();
      setState(() {
        _remedy   = data;
        _notFound = data == null;
        _loading  = false;
      });
    } catch (_) {
      setState(() { _notFound = true; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(
      body: Center(child: CircularProgressIndicator(color: AppColors.primary)));
    if (_notFound || _remedy == null) return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Center(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.search_off, size: 48, color: AppColors.textSecondary),
          const SizedBox(height: 12),
          const Text('Remedy not found', style: AppTextStyles.heading3),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => context.go('/'),
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.dark, foregroundColor: AppColors.primary),
            child: const Text('Go to Remedy Handbook')),
        ],
      ))));
    return RecipeDetailScreenDB(remedy: _remedy!, isGuest: false);
  }
}

// â”€â”€ Guest Remedy Loader â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
class _DownloadScreen extends StatefulWidget {
  const _DownloadScreen();
  @override
  State<_DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<_DownloadScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.download_outlined, size: 56, color: AppColors.primary),
                const SizedBox(height: 16),
                const Text('Get Remedy Handbook', style: AppTextStyles.heading2, textAlign: TextAlign.center),
                const SizedBox(height: 24),
                const SizedBox.shrink(),
                const SizedBox(height: 16),
                TextButton(onPressed: () => context.go('/'), child: const Text('Continue to Remedy Handbook')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GuestRemedyLoader extends StatefulWidget {
  final String remedyId;
  const _GuestRemedyLoader({required this.remedyId});
  @override
  State<_GuestRemedyLoader> createState() => _GuestRemedyLoaderState();
}

class _GuestRemedyLoaderState extends State<_GuestRemedyLoader> {
  Map<String, dynamic>? _remedy;
  bool _loading  = true;
  bool _notFound = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await SupabaseService.supabase
          .from('remedies_full')
          .select()
          .eq('id', widget.remedyId)
          .maybeSingle();
      setState(() {
        _remedy   = data;
        _notFound = data == null;
        _loading  = false;
      });
    } catch (_) {
      setState(() { _notFound = true; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(
      body: Center(child: CircularProgressIndicator(color: AppColors.primary)));
    if (_notFound || _remedy == null) return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Center(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.search_off, size: 48, color: AppColors.textSecondary),
          const SizedBox(height: 12),
          const Text('Remedy not found', style: AppTextStyles.heading3),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => context.go('/'),
            style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.dark, foregroundColor: AppColors.primary),
            child: const Text('Go to Remedy Handbook')),
        ],
      ))));
    return RecipeDetailScreenDB(remedy: _remedy!, isGuest: true);
  }
}















class _PaymentSuccessPage extends StatelessWidget {
  const _PaymentSuccessPage();
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Center(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle, color: Colors.green, size: 64),
          const SizedBox(height: 16),
          const Text('Payment Successful!', style: AppTextStyles.heading2),
          const SizedBox(height: 8),
          const Text('Thank you for your order.', style: AppTextStyles.caption),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: () => context.go('/'),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.dark, foregroundColor: AppColors.primary),
            child: const Text('Continue Shopping')),
        ],
      ))),
    );
  }
}

class _PaymentCancelPage extends StatelessWidget {
  const _PaymentCancelPage();
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Center(child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cancel_outlined, color: Colors.orange, size: 64),
          const SizedBox(height: 16),
          const Text('Payment Cancelled', style: AppTextStyles.heading2),
          const SizedBox(height: 8),
          const Text('Your order was not completed.', style: AppTextStyles.caption),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: () => context.go('/'),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.dark, foregroundColor: AppColors.primary),
            child: const Text('Return to App')),
        ],
      ))),
    );
  }
}






// ── Direct Category Screen (no landing page) ────────────────────────────────
class _DirectCategoryScreen extends StatefulWidget {
  final Function(int)? switchTab;
  const _DirectCategoryScreen({required this.switchTab});

  @override
  State<_DirectCategoryScreen> createState() => _DirectCategoryScreenState();
}

class _DirectCategoryScreenState extends State<_DirectCategoryScreen>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return CategoryScreen(
      onResult: (FilterState result) async {
        if (widget.switchTab != null) {
          // A new Find search replaces what Herbal Remedies was showing.
          // Set it first, so the page opens already filtered.
          RecipesScreen.applyFilters(result);
          widget.switchTab!(2);
          await Future.delayed(const Duration(milliseconds: 500));
          RecipesScreen.applyFilters(result);
        }
      },
      onCleared: () {
        // Find was cleared: Herbal Remedies and the Shop are cleared too
        RecipesScreen.clearAll();
        ShopScreen.clearSaved();
      },
    );
  }
}

// ── Category Tab Wrapper (old — kept for reference) ──────────────────────────
// Opens CategoryScreen as a modal and passes result to RecipesScreen (tab 2)
class _CategoryTabWrapper extends StatelessWidget {
  final Function(int)? switchTab;
  const _CategoryTabWrapper({required this.switchTab});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 80, height: 80,
                decoration: BoxDecoration(
                  color: AppColors.dark,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Icon(Icons.search, color: AppColors.primary, size: 40),
              ),
              const SizedBox(height: 20),
              const Text('Find a Remedy',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.dark)),
              const SizedBox(height: 8),
              const Text('Search by symptom, illness or category',
                  style: TextStyle(fontSize: 13, color: AppColors.textSecondary)),
              const SizedBox(height: 32),
              GestureDetector(
                onTap: () async {
                  final result = await Navigator.of(context).push<FilterState>(
                    MaterialPageRoute(builder: (_) => const CategoryScreen()),
                  );
                  if (result != null && context.mounted && switchTab != null) {
                    // Navigate to Recipes tab (index 2) with filter state
                    switchTab!(2);
                    // Small delay to let tab switch complete
                    await Future.delayed(const Duration(milliseconds: 100));
                    RecipesScreen.applyFilters(result);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
                  decoration: BoxDecoration(
                    color: AppColors.dark,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.search, color: AppColors.primary, size: 18),
                      SizedBox(width: 10),
                      Text('Start searching',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600,
                              color: AppColors.primary)),
                      SizedBox(width: 10),
                      Icon(Icons.arrow_forward, color: AppColors.primary, size: 16),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

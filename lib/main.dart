import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';

import 'data/shop_snapshot.dart';
import 'models/userrole.dart';
import 'neon/neon_api.dart';
import 'neon/neon_config.dart';
import 'neon/neon_session_store.dart';
import 'screens/account_screen.dart';
import 'screens/admin_dashboard_screen.dart';
import 'screens/auth_screen.dart';
import 'repositories/mock/mock_shop_store.dart';
import 'repositories/persistent_shop_store.dart';
import 'repositories/shop_store.dart';
import 'repositories/shop_data_config.dart';
import 'sync/shop_sync_service.dart';
import 'screens/stock_screen.dart';
import 'updater/app_updater.dart';
import 'updater/update_dialog.dart';
import 'updater/updater_config.dart';
import 'screens/sale_screen.dart';
import 'screens/sales_history_screen.dart';
import 'screens/summary_screen.dart';
import 'screens/attendant_dashboard.dart';
import 'theme/dukenyicolors.dart';
import 'theme/dukenyitheme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ShopBootstrap());
}

class ShopBootstrap extends StatefulWidget {
  const ShopBootstrap({super.key});
  @override
  State<ShopBootstrap> createState() => _ShopBootstrapState();
}

class _ShopBootstrapState extends State<ShopBootstrap> {
  final NeonApi _neonApi = NeonApi();
  NeonSession? _session;
  late Future<NeonSession?> _restoreFuture;
  Future<bool>? _syncFuture;
  String? _syncKey;
  ShopSyncService? _syncService;
  String? _syncServiceKey;

  /// The live-data cloud sync service for [session] (one per shop+user).
  /// Created once per sign-in; it attaches to the store, debounces pushes
  /// after local changes, and starts an initial pull/merge in the
  /// background so the app stays usable offline.
  ShopSyncService _serviceFor(NeonSession session, PersistentShopStore store) {
    final key = '${session.shopId}:${session.userId}';
    if (_syncServiceKey != key) {
      _syncService?.dispose();
      _syncService = ShopSyncService(
        api: _neonApi,
        session: session,
        store: store,
        onBeforeReplace: (reason) => store.createLocalBackup(reason: reason),
      );
      _syncServiceKey = key;
      unawaited(_syncService!.syncNow());
    }
    return _syncService!;
  }

  @override
  void dispose() {
    _syncService?.dispose();
    super.dispose();
  }

  /// Pulls the shop snapshot stored in Neon (Function + Postgres) into the
  /// local store. Only runs for the disposable demo database, or when the
  /// local store has no sales yet, and never overwrites local activity
  /// newer than the snapshot. Failures are silent: the app stays usable
  /// offline with whatever local data it already has.
  Future<bool> _syncCloudSnapshot(
      PersistentShopStore store, NeonSession session) {
    if (_syncKey != session.shopId) {
      _syncKey = session.shopId;
      _syncFuture = null;
    }
    return _syncFuture ??= () async {
      try {
        final hasLocalSales = store.sales.isNotEmpty;
        if (!ShopDataConfig.demo && hasLocalSales) return false;
        final token = await _neonApi.fetchToken();
        final data = await _neonApi.pullSnapshot(token, session.shopId);
        if (data == null) return false;
        final generatedAt =
            DateTime.tryParse(data['simulationGeneratedAt'] as String? ?? '');
        if (generatedAt != null && hasLocalSales) {
          DateTime? latest;
          for (final s in store.sales) {
            if (latest == null || s.createdAt.isAfter(latest)) {
              latest = s.createdAt;
            }
          }
          for (final r in store.restocks) {
            if (latest == null || r.createdAt.isAfter(latest)) {
              latest = r.createdAt;
            }
          }
          for (final e in store.expenses) {
            if (latest == null || e.date.isAfter(latest)) latest = e.date;
          }
          if (latest != null && latest.isAfter(generatedAt)) return false;
        }
        final snapshot = ShopSnapshot.fromJson(data);
        store.restoreSnapshot(snapshot);
        await store.flush();
        debugPrint(
            'Restored shop snapshot from Neon (${snapshot.sales.length} sales)');
        return true;
      } catch (_) {
        return false;
      }
    }();
  }

  @override
  void initState() {
    super.initState();
    if (NeonConfig.isConfigured) {
      _restoreFuture = _restoreSession();
    }
  }

  /// Restores a signed-in Neon session (role + shop) when one exists.
  /// A stored profile is used as an offline fallback when Neon Auth is
  /// unreachable; a 401/403/404 clears the stored session.
  Future<NeonSession?> _restoreSession() async {
    final stored = await NeonSessionStore.load();
    if (!stored.active) return null;
    _neonApi.cookie = stored.cookie;
    try {
      final token = await _neonApi.fetchToken();
      final profile = await _neonApi.getProfile(token);
      final session = NeonSession.fromProfile(profile);
      await NeonSessionStore.save(api: _neonApi, session: session);
      return session;
    } on NeonApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 403 || e.statusCode == 404) {
        await NeonSessionStore.clear();
        return null;
      }
      return stored.cached;
    } catch (_) {
      return stored.cached;
    }
  }

  Future<void> _signOut() async {
    await _neonApi.signOut();
    await NeonSessionStore.clear();
    if (!mounted) return;
    setState(() {
      _session = null;
      _restoreFuture = Future.value(null);
      _syncFuture = null;
      _syncKey = null;
      _syncService?.dispose();
      _syncService = null;
      _syncServiceKey = null;
    });
  }

  Future<PersistentShopStore> openStore() async {
    final store = await PersistentShopStore.open(
      databaseName: ShopDataConfig.databaseName,
      seedSource: ShopDataConfig.seedSource,
    );
    if (NeonConfig.isConfigured) {
      // Best-effort Neon wiring check (Function + Postgres). The app stays
      // offline-first: a failed probe never blocks startup.
      unawaited(_neonApi.health().then((ok) {
        if (ok) debugPrint('Neon API health check OK');
      }));
    }
    return store;
  }

  late Future<PersistentShopStore> loading = openStore();

  @override
  Widget build(BuildContext context) => FutureBuilder<PersistentShopStore>(
        future: loading,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            final store = snapshot.data!;
            if (!NeonConfig.isConfigured) {
              return DukenyiApp(store: store, demoData: ShopDataConfig.demo);
            }
            return FutureBuilder<NeonSession?>(
              future: _restoreFuture,
              builder: (context, authSnapshot) {
                if (authSnapshot.connectionState != ConnectionState.done) {
                  return const MaterialApp(
                    home: Scaffold(
                        body: Center(child: CircularProgressIndicator())),
                  );
                }
                final session = _session ?? authSnapshot.data;
                if (session == null) {
                  return MaterialApp(
                    theme: DukenyiTheme.light,
                    home: AuthScreen(
                      api: _neonApi,
                      onAuthenticated: (s) => setState(() => _session = s),
                    ),
                  );
                }
                if (session.role == UserRole.admin) {
                  return MaterialApp(
                    theme: DukenyiTheme.light,
                    home: AdminDashboardScreen(
                      api: _neonApi,
                      session: session,
                      onSignOut: _signOut,
                    ),
                  );
                }
                // Demo mode keeps its simulated cloud pull. Live mode uses
                // the offline-first sync service: only a fresh/empty local
                // shop waits (briefly) for its first cloud pull; otherwise
                // sync runs in the background and never blocks the POS.
                final syncService =
                    ShopDataConfig.demo ? null : _serviceFor(session, store);
                final needsInitialPull = syncService != null &&
                    store.products.isEmpty &&
                    store.sales.isEmpty;
                return FutureBuilder<bool>(
                  future: ShopDataConfig.demo
                      ? _syncCloudSnapshot(store, session)
                      : (needsInitialPull
                          ? syncService.syncNow().then((_) => true).timeout(
                              const Duration(seconds: 15),
                              onTimeout: () => false)
                          : Future.value(true)),
                  builder: (context, syncSnapshot) {
                    if (syncSnapshot.connectionState != ConnectionState.done) {
                      return const MaterialApp(
                        home: Scaffold(
                            body: Center(child: CircularProgressIndicator())),
                      );
                    }
                    return DukenyiApp(
                      store: store,
                      demoData: ShopDataConfig.demo,
                      initialRole: session.role,
                      neonSession: session,
                      neonApi: _neonApi,
                      syncService: syncService,
                      onSignOut: _signOut,
                    );
                  },
                );
              },
            );
          }
          return MaterialApp(
            home: Scaffold(
              body: Center(
                child: snapshot.hasError
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Could not open local shop data.'),
                          TextButton(
                            onPressed: () => setState(() {
                              loading = openStore();
                            }),
                            child: const Text('Retry'),
                          ),
                        ],
                      )
                    : const CircularProgressIndicator(),
              ),
            ),
          );
        },
      );
}

class DukenyiApp extends StatefulWidget {
  final ShopStore? store;
  final bool demoData;
  final UserRole initialRole;
  final NeonSession? neonSession;
  final NeonApi? neonApi;
  final ShopSyncService? syncService;
  final VoidCallback? onSignOut;
  const DukenyiApp({
    super.key,
    this.store,
    this.demoData = false,
    this.initialRole = UserRole.owner,
    this.neonSession,
    this.neonApi,
    this.syncService,
    this.onSignOut,
  });
  @override
  State<DukenyiApp> createState() => _DukenyiAppState();
}

class _DukenyiAppState extends State<DukenyiApp> with WidgetsBindingObserver {
  late final ShopStore store = widget.store ?? MockShopStore();
  late UserRole role = widget.initialRole;
  int tab = 0;
  static const titles = ['Dashboard', 'POS', 'Sales', 'Stock Management'];
  List<int> get visibleTabs =>
      role == UserRole.owner ? const [0, 1, 2, 3] : const [0, 1, 3];
  bool _updatePrompted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _maybePromptUpdate();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _maybePromptUpdate();
      unawaited(widget.syncService?.syncNow());
    }
    if (state == AppLifecycleState.paused) {
      // Push pending changes promptly when the shop closes the app.
      unawaited(store.flush().then((_) {
        widget.syncService
            ?.schedulePush(delay: Duration.zero, forceSnapshot: true);
      }));
    }
  }

  /// Silent GitHub release check on Android: offer the update dialog
  /// when a newer APK is published. Runs on start and again whenever
  /// the app resumes (at most one prompt per app session).
  Future<void> _maybePromptUpdate() async {
    if (_updatePrompted) return;
    if (!const AppUpdater().isAndroid || !UpdaterConfig.isConfigured) {
      return;
    }
    final info = await const AppUpdater().checkForUpdate();
    if (!mounted || info == null) return;
    _updatePrompted = true;
    await showUpdateDialog(context, info);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Only dispose a store this widget created. An externally supplied
    // store (from ShopBootstrap) outlives sign-out/sign-in cycles and
    // must stay usable for the next signed-in user.
    if (widget.store == null) store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Dukenyi',
        debugShowCheckedModeBanner: false,
        theme: DukenyiTheme.light,
        home: ListenableBuilder(
          listenable: store,
          builder: (context, _) => Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Dukenyi',
                    style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    tab == 0
                        ? (role == UserRole.owner
                            ? 'Owner dashboard'
                            : 'Attendant dashboard')
                        : tab == 3 && role == UserRole.attendant
                            ? 'Restock list'
                            : titles[tab],
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
              actions: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: DukenyiColors.success,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.check_circle_outline,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        widget.demoData ? 'Demo' : 'Local',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.white),
                      ),
                    ],
                  ),
                ),
                if ((widget.demoData || widget.store == null) &&
                    widget.neonSession == null)
                  PopupMenuButton<UserRole>(
                    tooltip: 'Preview role',
                    icon: const Icon(Icons.account_circle_outlined),
                    initialValue: role,
                    onSelected: (r) => setState(() {
                      role = r;
                      tab = 0;
                    }),
                    itemBuilder: (_) => [
                      for (final r
                          in UserRole.values.where((r) => r != UserRole.admin))
                        PopupMenuItem(
                          value: r,
                          child:
                              Text(r == UserRole.owner ? 'Owner' : 'Attendant'),
                        ),
                    ],
                  ),
                IconButton(
                  tooltip: 'Account',
                  icon: const Icon(Icons.account_circle_outlined),
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => AccountScreen(
                      session: widget.neonSession,
                      role: role,
                      demoData: widget.demoData,
                      store: store,
                      neonApi: widget.neonApi,
                      syncService: widget.syncService,
                      showAttendantTools:
                          widget.neonSession?.role == UserRole.owner,
                      onSignOut: widget.onSignOut,
                    ),
                  )),
                ),
              ],
            ),
            body: IndexedStack(
              index: tab,
              children: [
                SummaryScreen(
                  store: store,
                  role: role,
                  onViewSales: () => setState(() => tab = 2),
                  onViewPos: () => setState(() => tab = 1),
                  onViewStock: () => setState(() => tab = 3),
                ),
                SaleScreen(store: store, role: role),
                if (role == UserRole.owner)
                  SalesHistoryScreen(store: store, role: role)
                else
                  const SizedBox.shrink(),
                if (role == UserRole.owner)
                  StockScreen(store: store, role: role)
                else
                  AttendantStockScreen(store: store),
              ],
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: visibleTabs.indexOf(tab),
              onDestinationSelected: (i) =>
                  setState(() => tab = visibleTabs[i]),
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.bar_chart_outlined),
                  selectedIcon: Icon(Icons.bar_chart),
                  label: 'Summary',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.shopping_cart_outlined),
                  selectedIcon: Icon(Icons.shopping_cart),
                  label: 'POS',
                ),
                if (role == UserRole.owner)
                  const NavigationDestination(
                    icon: Icon(Icons.receipt_long_outlined),
                    selectedIcon: Icon(Icons.receipt_long),
                    label: 'Sales',
                  ),
                NavigationDestination(
                  icon: const Icon(Icons.inventory_2_outlined),
                  selectedIcon: const Icon(Icons.inventory_2),
                  label: role == UserRole.owner ? 'Stock' : 'Restock list',
                ),
              ],
            ),
          ),
        ),
      );
}

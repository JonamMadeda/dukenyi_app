import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'data/backup_status_store.dart';
import 'models/userrole.dart';
import 'neon/neon_api.dart';
import 'neon/neon_config.dart';
import 'neon/neon_session_store.dart';
import 'screens/account_screen.dart';
import 'screens/admin_dashboard_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/handover_screen.dart';
import 'screens/messages_screen.dart';
import 'screens/shop_tools_screen.dart';
import 'screens/auth_screen.dart';
import 'screens/change_password_screen.dart';
import 'repositories/mock/mock_shop_store.dart';
import 'repositories/persistent_shop_store.dart';
import 'repositories/shop_store.dart';
import 'repositories/shop_data_config.dart';
import 'sync/shop_sync_service.dart';
import 'screens/stock_screen.dart';
import 'updater/update_coordinator.dart';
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

/// Registers the enclosed top-level screen as the surface for automatic
/// update prompts (see [UpdateCoordinator]) and kicks off the first
/// check, so updates are detected from the very first launch even
/// before sign-in — previously only the signed-in shop UI checked.
class _AutoUpdateGate extends StatefulWidget {
  final Widget child;
  const _AutoUpdateGate({required this.child});

  @override
  State<_AutoUpdateGate> createState() => _AutoUpdateGateState();
}

class _AutoUpdateGateState extends State<_AutoUpdateGate> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      UpdateCoordinator.attach(context);
      unawaited(UpdateCoordinator.onResumed());
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
  Future<PersistentShopStore>? _developerStoreFuture;
  String? _developerShopId;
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
      // Stamp activeShopId immediately so offline-only usage before the
      // first cloud push still prevents a different shop from merging.
      unawaited(BackupStatusStore.ensureActiveShop(session.shopId));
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

  @override
  void initState() {
    super.initState();
    UpdateCoordinator.startPeriodicChecks();
    // Keep the persisted cookie in step with rotations during a session
    // (updateCookie is a no-op until a sign-in has marked it active).
    _neonApi.onCookieChanged =
        (cookie) => unawaited(NeonSessionStore.updateCookie(cookie));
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
        // Clear the in-memory cookie too, not just the stored copy:
        // otherwise the next sign-in attempt (possibly a different
        // role) starts by presenting this dead session's cookie.
        _neonApi.cookie = null;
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
      _developerStoreFuture = null;
      _developerShopId = null;
      _syncService?.dispose();
      _syncService = null;
      _syncServiceKey = null;
    });
  }

  Future<PersistentShopStore> openStore({
    bool demoData = false,
    String? shopId,
  }) async {
    final store = await PersistentShopStore.open(
      databaseName: demoData
          ? ShopDataConfig.demoDatabaseName(shopId ?? 'local')
          : ShopDataConfig.liveDatabaseName,
      seedSource: ShopDataConfig.seedSourceFor(demoData),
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

  Future<PersistentShopStore> _storeForDeveloperShop(String shopId) {
    if (_developerShopId != shopId) {
      _developerShopId = shopId;
      _developerStoreFuture = openStore(demoData: true, shopId: shopId);
    }
    return _developerStoreFuture!;
  }

  late Future<PersistentShopStore> loading = openStore(
    demoData: ShopDataConfig.demo && !NeonConfig.isConfigured,
    shopId: 'local-preview',
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<PersistentShopStore>(
        future: loading,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            final store = snapshot.data!;
            if (!NeonConfig.isConfigured) {
              if (!kReleaseMode) {
                return DukenyiApp(store: store, demoData: ShopDataConfig.demo);
              }
              return MaterialApp(
                theme: DukenyiTheme.light,
                home: Scaffold(
                  body: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.lock_outline, size: 48),
                          const SizedBox(height: 16),
                          Text(
                            'Sign-in is unavailable',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'This release is not connected to Dukenyi '
                            'sign-in. Install the latest official app or '
                            'contact support. Shop data is unavailable.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }
            return FutureBuilder<NeonSession?>(
              future: _restoreFuture,
              builder: (context, authSnapshot) {
                if (authSnapshot.connectionState != ConnectionState.done) {
                  return MaterialApp(
                    theme: DukenyiTheme.light,
                    home: const Scaffold(
                        body: Center(child: CircularProgressIndicator())),
                  );
                }
                final session = _session ?? authSnapshot.data;
                if (session == null) {
                  return MaterialApp(
                    theme: DukenyiTheme.light,
                    home: _AutoUpdateGate(
                      child: AuthScreen(
                        api: _neonApi,
                        onAuthenticated: (s) => setState(() => _session = s),
                      ),
                    ),
                  );
                }
                if (session.mustChangePassword) {
                  // Restored (or just-signed-in) temporary-password
                  // account: rotate before any shop UI opens. On
                  // success the profile is refetched (flag cleared);
                  // signing out from here returns to the login gate.
                  return MaterialApp(
                    theme: DukenyiTheme.light,
                    home: _AutoUpdateGate(
                      child: ChangePasswordScreen(
                        api: _neonApi,
                        forced: true,
                        onSignOut: _signOut,
                        onChanged: () {
                          _restoreFuture = _restoreSession();
                          setState(() => _session = null);
                        },
                      ),
                    ),
                  );
                }
                if (session.role == UserRole.admin) {
                  return MaterialApp(
                    theme: DukenyiTheme.light,
                    home: _AutoUpdateGate(
                      child: AdminDashboardScreen(
                        api: _neonApi,
                        session: session,
                        onSignOut: _signOut,
                      ),
                    ),
                  );
                }
                final demoData = ShopDataConfig.demo && session.isDeveloper;
                return FutureBuilder<PersistentShopStore>(
                  future: demoData
                      ? _storeForDeveloperShop(session.shopId)
                      : Future.value(store),
                  builder: (context, storeSnapshot) {
                    if (storeSnapshot.hasError) {
                      return MaterialApp(
                        theme: DukenyiTheme.light,
                        home: Scaffold(
                          body: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text(
                                  'Could not open the developer demo shop.',
                                ),
                                TextButton(
                                  onPressed: () => setState(() {
                                    _developerStoreFuture = null;
                                    _developerShopId = null;
                                  }),
                                  child: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    if (!storeSnapshot.hasData) {
                      return MaterialApp(
                        theme: DukenyiTheme.light,
                        home: const Scaffold(
                            body: Center(child: CircularProgressIndicator())),
                      );
                    }
                    final activeStore = storeSnapshot.data!;
                    final syncService =
                        demoData ? null : _serviceFor(session, activeStore);
                    final needsInitialPull = syncService != null &&
                        activeStore.products.isEmpty &&
                        activeStore.sales.isEmpty;
                    return FutureBuilder<bool>(
                      future: needsInitialPull
                          ? syncService.syncNow().then((_) => true).timeout(
                              const Duration(seconds: 15),
                              onTimeout: () => false)
                          : Future.value(true),
                      builder: (context, syncSnapshot) {
                        if (syncSnapshot.connectionState !=
                            ConnectionState.done) {
                          return MaterialApp(
                            theme: DukenyiTheme.light,
                            home: const Scaffold(
                                body:
                                    Center(child: CircularProgressIndicator())),
                          );
                        }
                        return DukenyiApp(
                          store: activeStore,
                          demoData: demoData,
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
              },
            );
          }
          return MaterialApp(
            theme: DukenyiTheme.light,
            home: Scaffold(
              body: Center(
                child: snapshot.hasError
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('Could not open local shop data.'),
                          TextButton(
                            onPressed: () => setState(() {
                              loading = openStore(
                                demoData: ShopDataConfig.demo &&
                                    !NeonConfig.isConfigured,
                                shopId: 'local-preview',
                              );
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
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final ShopStore store = widget.store ?? MockShopStore();
  late UserRole role = widget.initialRole;
  int tab = 0;
  static const titles = [
    'Home',
    'POS',
    'Sales',
    'Stock Management',
    'AI assistant',
    'My sales',
  ];

  // Tab indices: 0 Home (owner summary / attendant dashboard),
  // 1 POS, 2 Sales, 3 Stock, 4 Chat, 5 My Sales (attendant only).
  // For the owner POS (1) has no bottom-navigation destination — it
  // is opened from Home ("Open POS") and Sales ("New sale"). For
  // attendants POS is a first-class tab (Sell, 1) and Chat (4) is
  // hidden until the AI service is actually connected; My Sales (5)
  // takes its place.
  List<int> get visibleTabs =>
      role == UserRole.owner ? const [0, 2, 3, 4] : const [0, 1, 3, 5];

  // Attendant stock deep-link state: opening Stock from Home applies
  // the requested filter by rebuilding the screen (epoch key below).
  AttendantStockFilter _attendantStockFilter = AttendantStockFilter.all;
  int _attendantStockEpoch = 0;

  void _goToAttendantStock(AttendantStockFilter filter) => setState(() {
        _attendantStockFilter = filter;
        _attendantStockEpoch++;
        tab = 3;
        _visitedTabs.add(3);
      });

  Future<void> _syncNow() async {
    await widget.syncService?.syncNow();
  }

  String get _accountInitial {
    final name = widget.neonSession?.displayName?.trim();
    final email = widget.neonSession?.email.trim();
    final candidate = (name != null && name.isNotEmpty)
        ? name
        : (email != null && email.isNotEmpty ? email : null);
    if (candidate == null) return role == UserRole.owner ? 'O' : 'A';
    return candidate.characters.first.toUpperCase();
  }

  // Tabs are built lazily on first visit (and kept alive afterwards
  // by the IndexedStack), so opening the app doesn't construct every
  // screen's widget tree up front.
  final _visitedTabs = <int>{0};

  void _goToTab(int next) => setState(() {
        tab = next;
        _visitedTabs.add(next);
      });

  /// Last time the attendant opened the messages inbox (bell badge).
  DateTime? _messagesReadAt;

  Future<void> _openMessages() async {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await markMessagesRead();
    if (mounted) setState(() => _messagesReadAt = DateTime.now());
    await navigator.push(MaterialPageRoute<void>(
      builder: (_) => AttendantMessagesScreen(store: store),
    ));
    final readAt = await loadMessagesReadAt();
    if (mounted) setState(() => _messagesReadAt = readAt);
  }

  // Both pushes go via the app navigator key: callers in the app-bar
  // menu sit above the MaterialApp built in build(), so Navigator.of
  // their context would not find a Navigator.
  void _openShopTools() {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => ShopToolsScreen(
        store: store,
        neonApi: widget.neonApi,
        syncService: widget.syncService,
        shopId: widget.neonSession?.shopId,
        demoData: widget.demoData,
        showAttendantTools: widget.neonSession?.role == UserRole.owner,
        ownerOperatorId: widget.neonSession?.userId,
        ownerOperatorName:
            widget.neonSession?.displayName ?? widget.neonSession?.email,
      ),
    ));
  }

  void _openAccount() {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => AccountScreen(
        session: widget.neonSession,
        role: role,
        demoData: widget.demoData,
        store: store,
        neonApi: widget.neonApi,
        syncService: widget.syncService,
        showAttendantTools: widget.neonSession?.role == UserRole.owner,
        onSignOut: widget.onSignOut,
      ),
    ));
  }

  @override
  void initState() {
    super.initState();
    unawaited(loadMessagesReadAt().then((value) {
      if (mounted) setState(() => _messagesReadAt = value);
    }));
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Attach this navigator as the update-prompt surface and run the
      // (throttled) automatic check / pending-install offer.
      UpdateCoordinator.attach(
          _navigatorKey.currentState?.overlay?.context ?? context);
      unawaited(UpdateCoordinator.onResumed());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(UpdateCoordinator.onResumed());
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
        navigatorKey: _navigatorKey,
        title: 'Dukenyi',
        debugShowCheckedModeBanner: false,
        theme: DukenyiTheme.light,
        // No ListenableBuilder around the whole scaffold: the app bar and
        // nav bar don't depend on store data, and rebuilding them (plus
        // every IndexedStack tab) on each store change dropped frames.
        // Each tab screen subscribes to the store itself.
        home: Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Dukenyi',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                ),
                // Home (both roles) and attendant Stock/My Sales carry
                // their own page headings, so no subtitle there
                // (avoids repeating the page name); Sell has no
                // heading, so it keeps one.
                if (tab != 0 &&
                    (role != UserRole.attendant || (tab != 3 && tab != 5)))
                  Text(
                    tab == 1 && role == UserRole.attendant
                        ? 'Sell'
                        : tab == 3 && role == UserRole.attendant
                            ? 'Stock & prices'
                            : titles[tab],
                    style: const TextStyle(fontSize: 12),
                  ),
              ],
            ),
            actions: [
              // Demo pill only: live builds show no permanent badge
              // (sync state lives on Home / in the account status).
              if (widget.demoData)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: DukenyiColors.accent,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Text(
                    'Demo',
                    style: TextStyle(fontSize: 11, color: Colors.white),
                  ),
                ),
              if ((widget.demoData || widget.store == null) &&
                  widget.neonSession == null)
                PopupMenuButton<UserRole>(
                  tooltip: 'Preview role',
                  icon: const Icon(Icons.visibility_outlined),
                  initialValue: role,
                  onSelected: (r) => setState(() {
                    role = r;
                    tab = 0;
                    _visitedTabs.add(0);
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
              if (role == UserRole.attendant)
                ListenableBuilder(
                  listenable: store,
                  builder: (context, _) {
                    final unread = _messagesReadAt == null
                        ? store.messages.length
                        : store.messages
                            .where((m) => m.createdAt.isAfter(_messagesReadAt!))
                            .length;
                    return IconButton(
                      tooltip: 'Messages',
                      onPressed: _openMessages,
                      icon: Badge(
                        isLabelVisible: unread > 0,
                        label: Text('$unread'),
                        child: const Icon(Icons.notifications_outlined),
                      ),
                    );
                  },
                ),
              // Shop tools (owner only) and Account live under this
              // hamburger menu instead of permanent app-bar icons.
              // The popup inherits the app bar's white IconTheme, so
              // item icons/avatar need explicit DukenyiColors on the
              // menu's light surface (white-on-white otherwise).
              PopupMenuButton<String>(
                tooltip: 'Menu',
                icon: const Icon(Icons.menu),
                onSelected: (action) {
                  if (action == 'shop-tools') _openShopTools();
                  if (action == 'account') _openAccount();
                },
                itemBuilder: (_) => [
                  if (role == UserRole.owner)
                    const PopupMenuItem(
                      value: 'shop-tools',
                      child: Row(children: [
                        Icon(Icons.handyman_outlined,
                            size: 20, color: DukenyiColors.primary),
                        SizedBox(width: 12),
                        Text('Shop tools'),
                      ]),
                    ),
                  PopupMenuItem(
                    value: 'account',
                    child: Row(children: [
                      CircleAvatar(
                        radius: 11,
                        backgroundColor: DukenyiColors.primary,
                        child: Text(
                          _accountInitial,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Text('Account'),
                    ]),
                  ),
                ],
              ),
            ],
          ),
          body: IndexedStack(
            index: tab,
            children: [
              // RepaintBoundary per tab so scrolling/switching one tab
              // doesn't repaint the others. Unvisited tabs stay
              // unbuilt (SizedBox.shrink) until first opened.
              RepaintBoundary(
                child: SummaryScreen(
                  store: store,
                  role: role,
                  onViewSales: () => _goToTab(2),
                  onViewPos: () => _goToTab(1),
                  onViewStock: () => _goToTab(3),
                  onViewMySales: () => _goToTab(5),
                  onViewHandover: () {
                    final navigator = _navigatorKey.currentState;
                    if (navigator == null) return;
                    navigator.push(MaterialPageRoute<void>(
                      builder: (_) => HandoverScreen(
                        store: store,
                        operatorId: widget.neonSession?.userId,
                        operatorName: widget.neonSession?.displayName ??
                            widget.neonSession?.email,
                      ),
                    ));
                  },
                  onViewStockFilter: _goToAttendantStock,
                  onSyncNow: widget.syncService == null ? null : _syncNow,
                  onRefresh: widget.syncService == null ? null : _syncNow,
                  operatorId: widget.neonSession?.userId,
                  operatorName: widget.neonSession?.displayName ??
                      widget.neonSession?.email,
                  backupShopId:
                      widget.demoData ? null : widget.neonSession?.shopId,
                ),
              ),
              RepaintBoundary(
                child: _visitedTabs.contains(1)
                    ? SaleScreen(
                        store: store,
                        role: role,
                        syncService: widget.syncService,
                        operatorId: widget.neonSession?.userId,
                        operatorName: widget.neonSession?.displayName ??
                            widget.neonSession?.email,
                      )
                    : const SizedBox.shrink(),
              ),
              RepaintBoundary(
                child: _visitedTabs.contains(2) && role == UserRole.owner
                    ? SalesHistoryScreen(
                        store: store,
                        role: role,
                        operatorId: widget.neonSession?.userId,
                        operatorName: widget.neonSession?.displayName ??
                            widget.neonSession?.email,
                        onOpenPos: () => _goToTab(1),
                        onRefresh: widget.syncService == null ? null : _syncNow,
                      )
                    : const SizedBox.shrink(),
              ),
              RepaintBoundary(
                child: _visitedTabs.contains(3)
                    ? (role == UserRole.owner
                        ? StockScreen(store: store, role: role)
                        : AttendantStockScreen(
                            key: ValueKey(
                                'attendant-stock-$_attendantStockEpoch'),
                            store: store,
                            initialFilter: _attendantStockFilter,
                          ))
                    : const SizedBox.shrink(),
              ),
              RepaintBoundary(
                child: _visitedTabs.contains(4)
                    ? ChatScreen(key: ValueKey('chat-$role'), role: role)
                    : const SizedBox.shrink(),
              ),
              RepaintBoundary(
                child: _visitedTabs.contains(5) && role == UserRole.attendant
                    ? SalesHistoryScreen(
                        store: store,
                        role: role,
                        operatorId: widget.neonSession?.userId,
                        operatorName: widget.neonSession?.displayName ??
                            widget.neonSession?.email,
                        onOpenPos: () => _goToTab(1),
                        onRefresh: widget.syncService == null ? null : _syncNow,
                        ownSalesOnly: true,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            // Owner POS (tab 1) has no destination; keep Home
            // highlighted while it is open. Attendant tabs are all
            // real destinations (Home/Sell/Stock/My Sales).
            selectedIndex:
                visibleTabs.contains(tab) ? visibleTabs.indexOf(tab) : 0,
            onDestinationSelected: (i) => _goToTab(visibleTabs[i]),
            destinations: [
              if (role == UserRole.attendant) ...[
                const NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Home',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.point_of_sale_outlined),
                  selectedIcon: Icon(Icons.point_of_sale),
                  label: 'Sell',
                ),
              ] else ...[
                const NavigationDestination(
                  icon: Icon(Icons.home_outlined),
                  selectedIcon: Icon(Icons.home),
                  label: 'Home',
                ),
                const NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: 'Sales',
                ),
              ],
              const NavigationDestination(
                icon: Icon(Icons.inventory_2_outlined),
                selectedIcon: Icon(Icons.inventory_2),
                label: 'Stock',
              ),
              if (role == UserRole.owner)
                const NavigationDestination(
                  icon: Icon(Icons.chat_bubble_outline),
                  selectedIcon: Icon(Icons.chat_bubble),
                  label: 'Chat',
                ),
              if (role == UserRole.attendant)
                const NavigationDestination(
                  icon: Icon(Icons.receipt_long_outlined),
                  selectedIcon: Icon(Icons.receipt_long),
                  label: 'My sales',
                ),
            ],
          ),
        ),
      );
}

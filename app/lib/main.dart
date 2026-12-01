import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'data/local_db.dart';
import 'services/api_client.dart';
import 'services/credential_store.dart';
import 'services/wallet_controller.dart';
import 'ui/screens/entries_screen.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/recurring_screen.dart';
import 'ui/screens/settings_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final localDb = await LocalLedgerDb.open();
  final controller = WalletController(
    db: localDb,
    api: WalletApiClient(),
    credentialStore: SecureCredentialStore(),
  );
  await controller.initialize();
  runApp(BanxiaWalletApp(controller: controller));
}

class BanxiaWalletApp extends StatelessWidget {
  final WalletController controller;

  const BanxiaWalletApp({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    const seedColor = Color(0xFF2E6F5E); // 半夏青绿主色
    return MaterialApp(
      title: '半夏钱包',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.light,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.dark,
        ),
      ),
      home: WalletShell(controller: controller),
    );
  }
}

class WalletShell extends StatefulWidget {
  final WalletController controller;

  const WalletShell({super.key, required this.controller});

  @override
  State<WalletShell> createState() => _WalletShellState();
}

class _WalletShellState extends State<WalletShell> with WidgetsBindingObserver {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从后台切回 App 时，若已绑定 VPS 则静默拉取最新归澜代记与周期流水
    if (state == AppLifecycleState.resumed &&
        widget.controller.syncConfig.isConfigured) {
      widget.controller.syncNow(silent: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final pages = [
          HomeScreen(
            controller: widget.controller,
            onJumpToEntries: () => setState(() => _currentIndex = 1),
          ),
          EntriesScreen(controller: widget.controller),
          RecurringScreen(controller: widget.controller),
          SettingsScreen(controller: widget.controller),
        ];

        return Scaffold(
          body: IndexedStack(index: _currentIndex, children: pages),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _currentIndex,
            onDestinationSelected: (idx) => setState(() => _currentIndex = idx),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.pie_chart_outline),
                selectedIcon: Icon(Icons.pie_chart),
                label: '首页',
              ),
              NavigationDestination(
                icon: Icon(Icons.receipt_long_outlined),
                selectedIcon: Icon(Icons.receipt_long),
                label: '流水',
              ),
              NavigationDestination(
                icon: Icon(Icons.autorenew_outlined),
                selectedIcon: Icon(Icons.autorenew),
                label: '周期记账',
              ),
              NavigationDestination(
                icon: Icon(Icons.tune_outlined),
                selectedIcon: Icon(Icons.tune),
                label: '设置',
              ),
            ],
          ),
        );
      },
    );
  }
}

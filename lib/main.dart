import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'config.dart';
import 'core/updater.dart';
import 'screens/login_screen.dart';
import 'screens/shell.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';
import 'widgets/update_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  await state.init();
  final updater = Updater();
  await updater.init();
  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: state),
      ChangeNotifierProvider.value(value: updater),
    ],
    child: const PaperPilotApp(),
  ));
  // Look for a newer release once the app is up (and again when it comes back after a while).
  updater.check();
  WidgetsBinding.instance.addObserver(_ResumeCheck(updater));
}

class _ResumeCheck extends WidgetsBindingObserver {
  final Updater updater;
  _ResumeCheck(this.updater);
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) updater.check();
  }
}

class PaperPilotApp extends StatelessWidget {
  const PaperPilotApp({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final theme = buildTheme(s.theme, s.accent);
    final c = theme.extension<PPColors>()!;
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: c.dark ? Brightness.light : Brightness.dark,
      systemNavigationBarColor: c.bg,
      systemNavigationBarIconBrightness: c.dark ? Brightness.light : Brightness.dark,
    ));
    Widget home;
    switch (s.auth) {
      case AuthStatus.unknown:
        home = const Scaffold(body: SizedBox.shrink());
        break;
      case AuthStatus.signedOut:
        home = const LoginScreen();
        break;
      case AuthStatus.signedIn:
        home = const AppShell();
        break;
    }
    return MaterialApp(
      title: kAppName,
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: RequiredUpdateGate(
        child: AnimatedSwitcher(duration: const Duration(milliseconds: 250), child: KeyedSubtree(key: ValueKey(s.auth), child: home)),
      ),
    );
  }
}

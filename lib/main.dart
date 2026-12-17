import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'config.dart';
import 'core/fcm_service.dart';
import 'core/notification_service.dart';
import 'core/offline_pack_sync.dart';
import 'core/updater.dart';
import 'screens/login_screen.dart';
import 'screens/shell.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'theme/motion.dart';
import 'theme/tokens.dart';
import 'widgets/icons.dart';
import 'widgets/net_image.dart';
import 'widgets/update_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Never let transient async network/image errors crash the UI isolate.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('PaperPilot uncaught async error: $error');
    return true;
  };

  final state = AppState();
  // Local-only init (~10ms); zero blocking network calls before first frame.
  await state.init();
  final updater = Updater();

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: state),
      ChangeNotifierProvider.value(value: updater),
    ],
    child: const PaperPilotApp(),
  ));

  // Defer temp APK cleanup, release check, and notification engine init until after first frame paints.
  unawaited(updater.init().then((_) => updater.check()));
  unawaited(NotificationService.instance.init());
  unawaited(FcmService.instance.init());
  WidgetsBinding.instance.addObserver(_ResumeCheck(updater, state));
}

class _ResumeCheck extends WidgetsBindingObserver {
  final Updater updater;
  final AppState state;
  _ResumeCheck(this.updater, this.state);

  @override
  void didChangeAppLifecycleState(AppLifecycleState appState) {
    final inBg = appState == AppLifecycleState.paused ||
        appState == AppLifecycleState.hidden ||
        appState == AppLifecycleState.inactive;
    OfflineVaultSync.instance.setAppInBackground(inBg);
    if (appState == AppLifecycleState.resumed) {
      unawaited(updater.check());
      if (state.auth == AuthStatus.signedIn) {
        if (state.outboxCount > 0) {
          unawaited(state.drainOutbox());
        }
        unawaited(NotificationService.instance.checkCloudCoachNudges(state.api));
      }
    }
  }

  @override
  void didHaveMemoryPressure() {
    NetImage.clearCache();
  }
}

class PaperPilotApp extends StatelessWidget {
  const PaperPilotApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Only rebuild MaterialApp when theme, accent, or auth status actually changes.
    return Selector<AppState, (PPTheme, String, AuthStatus)>(
      selector: (_, s) => (s.theme, s.accent.id, s.auth),
      builder: (context, tuple, _) {
        final (ppTheme, accentId, auth) = tuple;
        final theme = buildTheme(ppTheme, accentFor(ppTheme, accentId));
        final c = theme.extension<PPColors>()!;
        final overlay = SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: c.dark ? Brightness.light : Brightness.dark,
          systemNavigationBarColor: c.bg,
          systemNavigationBarIconBrightness: c.dark ? Brightness.light : Brightness.dark,
        );

        Widget home;
        switch (auth) {
          case AuthStatus.unknown:
            home = Scaffold(
              backgroundColor: c.bg,
              body: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    BrandMark(size: 52, tile: c.primary, plane: c.onPrimary, fold: c.brandFold),
                    const SizedBox(height: 16),
                    SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
                  ],
                ),
              ),
            );
            break;
          case AuthStatus.signedOut:
            home = const LoginScreen();
            break;
          case AuthStatus.signedIn:
            home = const AppShell();
            break;
        }

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay,
          child: MaterialApp(
            title: kAppName,
            debugShowCheckedModeBanner: false,
            theme: theme,
            // Follow the phone's text size, within a range the layouts are built for.
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              return MediaQuery(
                data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.3)),
                child: child!,
              );
            },
            home: RequiredUpdateGate(
              child: AnimatedSwitcher(
                duration: PPMotion.of(context, PPMotion.medium),
                switchInCurve: PPMotion.easeOut,
                switchOutCurve: PPMotion.easeOut,
                child: KeyedSubtree(key: ValueKey(auth), child: home),
              ),
            ),
          ),
        );
      },
    );
  }
}

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import 'core/firebase/firebase_runtime.dart';
import 'features/notifications/push_notification_service.dart';
import 'features/notifications/notification_list_page.dart';

import 'core/navigation/navigation_observer.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_service.dart';
import 'features/auth/auth_gate.dart';
import 'features/splash/animated_splash_screen.dart';

final appNavigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await FirebaseRuntime.initialize();
  if (FirebaseRuntime.ready) {
    FirebaseMessaging.onBackgroundMessage(firebaseMessageBackgroundHandler);
  }
  await Supabase.initialize(
    url: 'https://rrgcvikwuqsxrzengdou.supabase.co',
    publishableKey: 'sb_publishable_1FT0qxAnDTnqpFrVtXI3Yg_GEeecpMi',
  );
  await ThemeService.loadTheme();
  runApp(const MyApp());
  WidgetsBinding.instance.addPostFrameCallback((_) {
    PushNotificationService.instance.start(
      onOpen: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          appNavigatorKey.currentState?.push(
            MaterialPageRoute(builder: (_) => const NotificationListPage()),
          );
        });
        WidgetsBinding.instance.scheduleFrame();
      },
    );
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: themeNotifier,
    builder: (context, themeMode, _) {
      return MaterialApp(
        navigatorKey: appNavigatorKey,
        debugShowCheckedModeBanner: false,
        title: 'Liverride',
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: themeMode,
        themeAnimationDuration: const Duration(milliseconds: 350),
        themeAnimationCurve: Curves.easeInOutCubic,
        navigatorObservers: [appRouteObserver],
        home: const SplashGate(next: AuthGate()),
      );
    },
  );
}

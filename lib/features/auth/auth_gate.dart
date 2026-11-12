import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'login_page.dart';
import 'change_password_page.dart';
import '../live_tracking/route_tracking_sessions.dart';
import '../../core/navigation/main_navigation.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  StreamSubscription<AuthState>? _subscription;
  bool _recovering = false;
  bool _ready = false;
  @override
  void initState() {
    super.initState();
    _subscription = Supabase.instance.client.auth.onAuthStateChange.listen(
      (state) {
        if (!mounted) return;
        setState(() {
          _ready = true;
          if (state.event == AuthChangeEvent.passwordRecovery) {
            _recovering = true;
          }
          if (state.event == AuthChangeEvent.signedOut) _recovering = false;
        });
        if (_recovering) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              Navigator.of(context).popUntil((route) => route.isFirst);
            }
          });
        }
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() {
          _ready = true;
          _recovering = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Tautan masuk atau reset tidak valid. Silakan minta tautan baru.',
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final auth = Supabase.instance.client.auth;
    RouteTrackingSessions.instance.retainUser(auth.currentUser?.id);
    if (auth.currentSession == null) return const LoginPage();
    if (_recovering) {
      return ChangePasswordPage(
        onSaved: () => setState(() => _recovering = false),
      );
    }
    return const MainNavigation();
  }
}

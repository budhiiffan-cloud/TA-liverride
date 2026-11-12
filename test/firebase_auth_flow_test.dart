import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:liverride/features/auth/app_auth_service.dart';
import 'package:liverride/features/auth/auth_gate.dart';
import 'package:liverride/features/auth/change_password_page.dart';
import 'package:liverride/features/auth/forgot_password_page.dart';
import 'package:liverride/features/auth/phone_login_page.dart';
import 'package:liverride/features/auth/login_page.dart';
import 'package:liverride/core/firebase/firebase_runtime.dart';
import 'package:liverride/core/config/email_auth_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<http.Request> requests;
  final user = {
    'id': '00000000-0000-0000-0000-000000000001',
    'aud': 'authenticated',
    'email': 'rider@example.com',
    'created_at': '2026-11-01T00:00:00Z',
  };
  setUp(() async {
    FirebaseRuntime.ready = false;
    requests = [];
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        persistSession: false,
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        requests.add(request);
        Object body = {};
        if (request.url.path.endsWith('/email-auth')) {
          final action = jsonDecode(request.body)['action'];
          body = action == 'reset'
              ? {'accepted': true}
              : {'refresh_token': 'test-refresh'};
        } else if (request.url.path.endsWith('/token') ||
            request.url.path.endsWith('/verify')) {
          body = {
            'access_token': 'test-access',
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': user,
          };
        } else if (request.url.path.endsWith('/user')) {
          body = user;
        } else if (request.url.path.startsWith('/rest/')) {
          body = [];
        }
        return http.Response(
          jsonEncode(body),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });
  tearDown(() => Supabase.instance.dispose());

  testWidgets('normal build shows phone login even before Firebase is ready', (
    tester,
  ) async {
    expect(FirebaseRuntime.authEnabled, true);
    await tester.pumpWidget(const MaterialApp(home: LoginPage()));
    await tester.scrollUntilVisible(
      find.text('Masuk dengan nomor HP'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Masuk dengan nomor HP'), findsOneWidget);
    expect(find.text('Masuk akun lama (Supabase)'), findsNothing);
  });

  testWidgets(
    'phone login reports unavailable Firebase instead of hiding the action',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await tester.pumpWidget(const MaterialApp(home: LoginPage()));
        await tester.scrollUntilVisible(
          find.text('Masuk dengan nomor HP'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Masuk dengan nomor HP'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Login nomor HP belum siap'),
          findsOneWidget,
        );
        expect(find.byType(PhoneLoginPage), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  test('phone numbers normalize local formats and reject malformed inputs', () {
    expect(normalizeIndonesianPhone('0812 3456 7890'), '+6281234567890');
    expect(normalizeIndonesianPhone('6281234567890'), '+6281234567890');
    expect(normalizeIndonesianPhone('+62 (812) 3456-7890'), '+6281234567890');
    for (final input in [
      '',
      '12345',
      '+000000000',
      '0812abc456789',
      '+1234567890123456',
    ]) {
      expect(normalizeIndonesianPhone(input), isNull);
    }
  });
  test(
    'legacy login remains available without Firebase bridge activation',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      expect(AppAuthService.usesFirebase, false);
      await AppAuthService.signIn('rider@example.com', 'test-password');
      expect(Supabase.instance.client.auth.currentUser!.id, user['id']);
      final request = requests.singleWhere(
        (r) => r.url.path.endsWith('/email-auth'),
      );
      expect(jsonDecode(request.body)['action'], 'legacy-sign-in');
      expect(
        request.headers['Authorization'] ==
            'Bearer ${EmailAuthConfig.publicProjectJwt}',
        true,
      );
    },
  );
  testWidgets(
    'password reset uses automatic routing without provider options',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: ForgotPasswordPage()));
      await tester.enterText(find.byType(TextFormField), 'rider@example.com');
      await tester.runAsync(() async {
        await tester.tap(find.text('Kirim Link Reset'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      final recovery = requests.singleWhere(
        (r) => r.url.path.endsWith('/email-auth'),
      );
      expect(jsonDecode(recovery.body), {
        'action': 'reset',
        'email': 'rider@example.com',
      });
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(
        recovery.headers['Authorization'] ==
            'Bearer ${EmailAuthConfig.publicProjectJwt}',
        true,
      );
      expect(find.textContaining('Jika email terdaftar'), findsOneWidget);
      expect(Supabase.instance.client.auth.currentSession, isNull);
    },
  );
  testWidgets(
    'recovery event opens password entry instead of normal navigation',
    (tester) async {
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'rider@example.com',
        password: 'test-password',
      );
      await Supabase.instance.client.auth.verifyOTP(
        tokenHash: 'test-recovery',
        type: OtpType.recovery,
      );
      await tester.pumpWidget(const MaterialApp(home: AuthGate()));
      await tester.pumpAndSettle();
      expect(find.byType(ChangePasswordPage), findsOneWidget);
      expect(find.text('Password Baru'), findsOneWidget);
    },
  );
  testWidgets(
    'saving a recovered password calls authenticated update and completion',
    (tester) async {
      await Supabase.instance.client.auth.signInWithPassword(
        email: 'rider@example.com',
        password: 'test-password',
      );
      var saved = false;
      await tester.pumpWidget(
        MaterialApp(home: ChangePasswordPage(onSaved: () => saved = true)),
      );
      await tester.enterText(find.byType(TextFormField).at(0), 'new-password');
      await tester.enterText(find.byType(TextFormField).at(1), 'new-password');
      await tester.tap(
        find.widgetWithText(FilledButton, 'Simpan Password Baru'),
      );
      await tester.pumpAndSettle();
      expect(saved, true);
      expect(
        jsonDecode(
          requests
              .singleWhere(
                (r) => r.method == 'PUT' && r.url.path.endsWith('/user'),
              )
              .body,
        )['password'],
        'new-password',
      );
    },
  );
  test('only credential mismatches may check the existing-account path', () {
    for (final code in [
      'invalid-credential',
      'wrong-password',
      'user-not-found',
    ]) {
      expect(allowsLegacyCredentialCheck(code), true);
    }
    for (final code in [
      'network-request-failed',
      'user-disabled',
      'too-many-requests',
      'operation-not-allowed',
    ]) {
      expect(allowsLegacyCredentialCheck(code), false);
    }
    expect(
      appAuthError(firebase.FirebaseAuthException(code: 'invalid-credential')),
      'Email atau password salah.',
    );
    expect(
      appAuthError(
        const FunctionException(
          status: 401,
          details: {'error': 'INVALID_CREDENTIALS'},
        ),
      ),
      'Email atau password salah.',
    );
  });
  test(
    'pre-login key is public anon and server errors do not blame connectivity',
    () {
      final payload = jsonDecode(
        utf8.decode(
          base64Url.decode(
            base64Url.normalize(EmailAuthConfig.publicProjectJwt.split('.')[1]),
          ),
        ),
      ) as Map;
      expect(payload['role'], 'anon');
      expect(payload['ref'], 'rrgcvikwuqsxrzengdou');
      expect(
        appAuthError(
          const FunctionException(
            status: 503,
            details: {'error': 'AUTH_SERVICE_UNAVAILABLE'},
          ),
        ),
        'Layanan akun sedang tidak tersedia. Silakan coba lagi nanti.',
      );
    },
  );
  test('Firebase errors provide actionable OTP and configuration messages', () {
    expect(
      appAuthError(
        firebase.FirebaseAuthException(code: 'invalid-verification-code'),
      ),
      contains('OTP'),
    );
    expect(
      appAuthError(
        firebase.FirebaseAuthException(code: 'operation-not-allowed'),
      ),
      contains('belum diaktifkan'),
    );
    expect(
      appAuthError(
        firebase.FirebaseAuthException(code: 'requires-recent-login'),
      ),
      contains('masuk kembali'),
    );
  });
}

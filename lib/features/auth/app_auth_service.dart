import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/firebase/firebase_runtime.dart';
import '../../core/config/email_auth_config.dart';
import '../notifications/push_notification_service.dart';

class AuthFlowException implements Exception {
  const AuthFlowException(this.message);
  final String message;
  @override
  String toString() => message;
}

class AppAuthService {
  static bool get usesFirebase =>
      FirebaseRuntime.ready && FirebaseRuntime.authEnabled;
  static SupabaseClient get _client => Supabase.instance.client;

  static Future<void> signIn(String email, String password) async {
    if (!FirebaseRuntime.authEnabled) {
      await _client.auth.signInWithPassword(email: email, password: password);
      return;
    }
    if (!FirebaseRuntime.ready) await FirebaseRuntime.initialize();
    if (usesFirebase) {
      try {
        await firebase.FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
      } on firebase.FirebaseAuthException catch (error) {
        if (!allowsLegacyCredentialCheck(error.code)) rethrow;
        await _signInExistingAccount(email, password);
        return;
      }
      // Bridge/verification errors must never fall back to an old password.
      await connectFirebaseIdentity();
      return;
    }
    await _signInExistingAccount(email, password);
  }

  static Future<void> _signInExistingAccount(
    String email,
    String password,
  ) async {
    final response = await _client.functions.invoke(
      'email-auth',
      headers: {'Authorization': 'Bearer ${EmailAuthConfig.publicProjectJwt}'},
      body: {'action': 'legacy-sign-in', 'email': email, 'password': password},
    );
    final data = response.data;
    if (data is! Map || data['refresh_token'] is! String) {
      throw const AuthFlowException(
        'Layanan login belum tersedia. Silakan coba lagi.',
      );
    }
    if (FirebaseRuntime.ready) await firebase.FirebaseAuth.instance.signOut();
    await _client.auth.setSession(data['refresh_token'] as String);
  }

  static Future<bool> register(
    String email,
    String password,
    String name,
  ) async {
    if (!usesFirebase) {
      final result = await _client.auth.signUp(
        email: email,
        password: password,
        data: {'nama': name},
      );
      return result.session == null;
    }
    final credential = await firebase.FirebaseAuth.instance
        .createUserWithEmailAndPassword(email: email, password: password);
    await credential.user!.updateDisplayName(name);
    await credential.user!.sendEmailVerification();
    await firebase.FirebaseAuth.instance.signOut();
    return true;
  }

  static Future<void> connectFirebaseIdentity() async {
    final user = firebase.FirebaseAuth.instance.currentUser;
    if (user == null) throw const AuthFlowException('Silakan masuk kembali.');
    await user.reload();
    final fresh = firebase.FirebaseAuth.instance.currentUser!;
    if (fresh.email != null && !fresh.emailVerified) {
      throw const AuthFlowException(
        'Verifikasi email Anda terlebih dahulu, lalu masuk kembali.',
      );
    }
    final response = await _client.functions.invoke(
      'firebase-auth-bridge',
      body: {'idToken': await fresh.getIdToken(true)},
    );
    final data = response.data;
    if (data is! Map || data['token_hash'] is! String) {
      throw const AuthFlowException(
        'Penghubung login belum siap. Hubungi pengelola aplikasi.',
      );
    }
    await _client.auth.verifyOTP(
      tokenHash: data['token_hash'] as String,
      type: OtpType.magiclink,
    );
  }

  static Future<void> sendPasswordReset(String email) async {
    if (!FirebaseRuntime.authEnabled) {
      await _client.auth.resetPasswordForEmail(
        email,
        redirectTo: 'liverride://auth-callback',
      );
      return;
    }
    final response = await _client.functions.invoke(
      'email-auth',
      headers: {'Authorization': 'Bearer ${EmailAuthConfig.publicProjectJwt}'},
      body: {'action': 'reset', 'email': email},
    );
    if (response.data is! Map || response.data['accepted'] != true) {
      throw const AuthFlowException(
        'Permintaan reset belum berhasil. Silakan coba lagi.',
      );
    }
  }

  static Future<void> changePassword(
    String password, {
    bool legacy = false,
  }) async {
    if (!legacy &&
        usesFirebase &&
        firebase.FirebaseAuth.instance.currentUser != null) {
      await firebase.FirebaseAuth.instance.currentUser!.updatePassword(
        password,
      );
    } else {
      await _client.auth.updateUser(UserAttributes(password: password));
    }
  }

  static Future<void> signOut() async {
    await PushNotificationService.instance.unregister();
    if (FirebaseRuntime.ready) {
      await firebase.FirebaseAuth.instance.signOut();
    }
    await _client.auth.signOut();
  }
}

String appAuthError(Object error) {
  if (error is AuthFlowException) return error.message;
  if (error is firebase.FirebaseAuthException) {
    return switch (error.code) {
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' => 'Email atau password salah.',
      'email-already-in-use' =>
        'Email sudah terdaftar. Silakan masuk atau reset password.',
      'invalid-email' => 'Format email tidak valid.',
      'weak-password' => 'Gunakan password minimal 6 karakter.',
      'operation-not-allowed' =>
        'Metode login ini belum diaktifkan oleh pengelola.',
      'too-many-requests' =>
        'Terlalu banyak percobaan. Silakan tunggu sebentar.',
      'invalid-phone-number' => 'Nomor HP tidak valid. Gunakan format +62812…',
      'invalid-verification-code' => 'Kode OTP tidak benar.',
      'session-expired' => 'Kode OTP kedaluwarsa. Minta kode baru.',
      'requires-recent-login' =>
        'Silakan keluar dan masuk kembali sebelum mengganti password.',
      'network-request-failed' =>
        'Koneksi internet bermasalah. Silakan coba lagi.',
      _ => 'Autentikasi Firebase gagal. Silakan coba lagi.',
    };
  }
  if (error is FunctionException) {
    final code = error.details is Map ? error.details['error'] : null;
    if (code == 'INVALID_CREDENTIALS') return 'Email atau password salah.';
    if (error.status == 429) {
      return 'Terlalu banyak percobaan. Tunggu sebentar lalu coba lagi.';
    }
    return 'Layanan akun sedang tidak tersedia. Silakan coba lagi nanti.';
  }
  return 'Autentikasi gagal. Silakan coba lagi.';
}

// Only credential mismatch may try the server-controlled compatibility path.
// Network, disabled accounts, throttling and email verification never do.
bool allowsLegacyCredentialCheck(String code) => const {
  'invalid-credential',
  'wrong-password',
  'user-not-found',
}.contains(code);

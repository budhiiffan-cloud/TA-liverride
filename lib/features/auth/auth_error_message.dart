import 'package:supabase_flutter/supabase_flutter.dart';

String authErrorMessage(AuthException error) {
  final message = error.message.toLowerCase();
  if (message.contains('invalid login credentials')) {
    return 'Email atau password salah.';
  }
  if (message.contains('email not confirmed')) {
    return 'Email belum dikonfirmasi. Periksa kotak masuk Anda.';
  }
  if (message.contains('user already registered')) {
    return 'Email sudah terdaftar. Silakan masuk.';
  }
  if (message.contains('password')) {
    return 'Password tidak memenuhi syarat. Gunakan minimal 6 karakter.';
  }
  if (message.contains('rate limit') || message.contains('too many requests')) {
    return 'Terlalu banyak percobaan. Tunggu sebentar lalu coba lagi.';
  }
  if (message.contains('email')) {
    return 'Email tidak valid atau tidak dapat digunakan.';
  }
  return 'Autentikasi gagal. Silakan coba lagi.';
}

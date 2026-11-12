import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/theme/app_theme.dart';
import 'forgot_password_page.dart';
import 'auth_error_message.dart';
import 'register_page.dart';
import 'app_auth_service.dart';
import 'phone_login_page.dart';
import '../../core/firebase/firebase_runtime.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await AppAuthService.signIn(_email.text.trim(), _password.text);
    } on AuthException catch (e) {
      if (mounted) setState(() => _error = authErrorMessage(e));
    } catch (error) {
      if (mounted) setState(() => _error = appAuthError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openPhoneLogin() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (!FirebaseRuntime.ready) await FirebaseRuntime.initialize();
      if (!FirebaseRuntime.ready) {
        throw const AuthFlowException(
          'Login nomor HP belum siap. Tutup dan buka kembali aplikasi, lalu coba lagi.',
        );
      }
      if (!mounted) return;
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const PhoneLoginPage()));
    } catch (error) {
      if (mounted) setState(() => _error = appAuthError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _register() async {
    final confirmEmail = await Navigator.of(context)
        .push<bool>(MaterialPageRoute(builder: (_) => const RegisterPage()));
    if (mounted && confirmEmail == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Pendaftaran berhasil. Periksa email untuk konfirmasi akun, lalu masuk.',
          ),
        ),
      );
    }
  }

  Future<void> _forgotPassword() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const ForgotPasswordPage()));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: AppTheme.heroNavy,
    body: LayoutBuilder(
      builder: (context, constraints) {
        final heroHeight = (constraints.maxHeight * 0.46).clamp(250.0, 390.0);
        return SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              children: [
                SizedBox(height: heroHeight, child: const _LoginHero()),
                Transform.translate(
                  offset: const Offset(0, -28),
                  child: Theme(
                    data: AppTheme.light,
                    child: Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(minHeight: 440),
                      padding: const EdgeInsets.fromLTRB(24, 32, 24, 32),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(30),
                        ),
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: Form(
                            key: _formKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'Selamat datang kembali',
                                  style:
                                      AppTheme.light.textTheme.headlineMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Masuk untuk melanjutkan perjalanan bersama komunitas.',
                                  style: AppTheme.light.textTheme.bodyMedium
                                      ?.copyWith(
                                        color: const Color(0xFF758087),
                                      ),
                                ),
                                const SizedBox(height: 26),
                                TextFormField(
                                  controller: _email,
                                  decoration: _fieldDecoration(
                                    label: 'Email',
                                    icon: Icons.mail_outline,
                                  ),
                                  keyboardType: TextInputType.emailAddress,
                                  textInputAction: TextInputAction.next,
                                  validator: (v) =>
                                      v == null || v.trim().isEmpty
                                      ? 'Email wajib diisi.'
                                      : null,
                                ),
                                const SizedBox(height: 16),
                                TextFormField(
                                  controller: _password,
                                  decoration:
                                      _fieldDecoration(
                                        label: 'Kata Sandi',
                                        icon: Icons.lock_outline,
                                      ).copyWith(
                                        suffixIcon: IconButton(
                                          tooltip: _obscurePassword
                                              ? 'Tampilkan kata sandi'
                                              : 'Sembunyikan kata sandi',
                                          onPressed: () => setState(
                                            () => _obscurePassword =
                                                !_obscurePassword,
                                          ),
                                          icon: Icon(
                                            _obscurePassword
                                                ? Icons.visibility_outlined
                                                : Icons.visibility_off_outlined,
                                          ),
                                        ),
                                      ),
                                  obscureText: _obscurePassword,
                                  onFieldSubmitted: (_) {
                                    if (!_loading) _submit();
                                  },
                                  validator: (v) => v == null || v.isEmpty
                                      ? 'Kata sandi wajib diisi.'
                                      : null,
                                ),
                                if (_error != null) ...[
                                  const SizedBox(height: 14),
                                  Text(
                                    _error!,
                                    style: TextStyle(
                                      color: AppTheme.light.colorScheme.error,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 22),
                                SizedBox(
                                  height: 52,
                                  child: FilledButton(
                                    onPressed: _loading ? null : _submit,
                                    child: _loading
                                        ? const SizedBox.square(
                                            dimension: 20,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white,
                                            ),
                                          )
                                        : const Text('Masuk ke LiveRide'),
                                  ),
                                ),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: _loading
                                        ? null
                                        : _forgotPassword,
                                    child: const Text('Lupa Password?'),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                if (FirebaseRuntime.authEnabled) ...[
                                  OutlinedButton.icon(
                                    onPressed: _loading
                                        ? null
                                        : _openPhoneLogin,
                                    icon: const Icon(Icons.phone_outlined),
                                    label: const Text('Masuk dengan nomor HP'),
                                  ),
                                ],
                                const _DividerLabel(),
                                const SizedBox(height: 22),
                                SizedBox(
                                  height: 52,
                                  child: OutlinedButton(
                                    onPressed: _loading ? null : _register,
                                    child: const Text('Daftar sekarang'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

InputDecoration _fieldDecoration({
  required String label,
  required IconData icon,
}) => InputDecoration(
  labelText: label,
  prefixIcon: Icon(icon),
  filled: true,
  fillColor: const Color(0xFFF8F9FA),
  contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 17),
  border: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: Color(0xFFDDE2E5)),
  ),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: Color(0xFFDDE2E5)),
  ),
  focusedBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: AppTheme.primary, width: 1.5),
  ),
);

class _LoginHero extends StatelessWidget {
  const _LoginHero();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    decoration: const BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AppTheme.heroNavy, AppTheme.heroNavyLight],
      ),
    ),
    child: SafeArea(
      bottom: false,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.primary, width: 1.5),
              color: Colors.white.withValues(alpha: 0.06),
            ),
            child: const Icon(
              Icons.two_wheeler_outlined,
              color: Colors.white,
              size: 46,
            ),
          ),
          const SizedBox(height: 18),
          const Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'Live',
                  style: TextStyle(color: Colors.white),
                ),
                TextSpan(
                  text: 'Ride',
                  style: TextStyle(color: AppTheme.primary),
                ),
              ],
            ),
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            'Ride together. Stay connected.',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: Colors.white.withValues(alpha: 0.72)),
          ),
        ],
      ),
    ),
  );
}

class _DividerLabel extends StatelessWidget {
  const _DividerLabel();

  @override
  Widget build(BuildContext context) => const Row(
    children: [
      Expanded(child: Divider(color: Color(0xFFDDE2E5))),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: 14),
        child: Text('atau', style: TextStyle(color: Color(0xFF8A9399))),
      ),
      Expanded(child: Divider(color: Color(0xFFDDE2E5))),
    ],
  );
}

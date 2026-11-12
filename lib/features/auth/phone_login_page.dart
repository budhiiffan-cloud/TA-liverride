import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'app_auth_service.dart';

String? normalizeIndonesianPhone(String input) {
  var phone = input.replaceAll(RegExp(r'[\s()-]'), '');
  if (phone.startsWith('0')) phone = '+62${phone.substring(1)}';
  if (phone.startsWith('62')) phone = '+$phone';
  return RegExp(r'^\+[1-9][0-9]{7,14}$').hasMatch(phone) ? phone : null;
}

class PhoneLoginPage extends StatefulWidget {
  const PhoneLoginPage({super.key});
  @override
  State<PhoneLoginPage> createState() => _PhoneLoginPageState();
}

class _PhoneLoginPageState extends State<PhoneLoginPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  String? _verificationId, _error, _sentTo;
  bool _sending = false, _verifying = false;
  int _seconds = 0;
  Timer? _timer;
  @override
  void dispose() {
    _timer?.cancel();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending || _verifying || _seconds > 0) return;
    final phone = normalizeIndonesianPhone(_phone.text);
    if (phone == null) {
      setState(
        () => _error = 'Masukkan nomor HP yang valid, misalnya 081234567890.',
      );
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: phone,
        verificationCompleted: (credential) => _finish(credential),
        verificationFailed: (error) {
          if (mounted) {
            setState(() {
              _sending = false;
              _error = appAuthError(error);
            });
          }
        },
        codeSent: (id, _) {
          if (!mounted) return;
          setState(() {
            _verificationId = id;
            _sentTo = phone;
            _sending = false;
            _seconds = 60;
          });
          _timer?.cancel();
          _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
            if (!mounted || _seconds <= 1) timer.cancel();
            if (mounted) setState(() => _seconds = (_seconds - 1).clamp(0, 60));
          });
        },
        codeAutoRetrievalTimeout: (_) {
          if (mounted) setState(() => _sending = false);
        },
      );
    } catch (error) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = appAuthError(error);
        });
      }
    }
  }

  Future<void> _finish(PhoneAuthCredential credential) async {
    if (!mounted || _verifying) return;
    setState(() {
      _verifying = true;
      _sending = false;
      _error = null;
    });
    try {
      await FirebaseAuth.instance.signInWithCredential(credential);
      await AppAuthService.connectFirebaseIdentity();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (error) {
      if (mounted) setState(() => _error = appAuthError(error));
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Masuk dengan nomor HP')),
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Kami akan mengirim kode OTP melalui SMS ke nomor Anda.'),
          const SizedBox(height: 16),
          TextField(
            controller: _phone,
            enabled: !_sending && !_verifying && _seconds == 0,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            decoration: const InputDecoration(
              labelText: 'Nomor HP',
              hintText: '081234567890',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _sending || _verifying || _seconds > 0 ? null : _send,
            child: Text(
              _seconds > 0
                  ? 'Kirim ulang dalam $_seconds detik'
                  : _sending
                  ? 'Mengirim…'
                  : 'Kirim kode OTP',
            ),
          ),
          if (_verificationId != null) ...[
            const SizedBox(height: 16),
            Text('Kode dikirim ke $_sentTo'),
            TextField(
              controller: _code,
              enabled: !_verifying,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              maxLength: 6,
              decoration: const InputDecoration(labelText: 'Kode OTP'),
            ),
            FilledButton(
              onPressed: _verifying
                  ? null
                  : () {
                      if (!RegExp(r'^\d{6}$').hasMatch(_code.text.trim())) {
                        setState(() => _error = 'Masukkan 6 angka kode OTP.');
                        return;
                      }
                      _finish(
                        PhoneAuthProvider.credential(
                          verificationId: _verificationId!,
                          smsCode: _code.text.trim(),
                        ),
                      );
                    },
              child: Text(
                _verifying ? 'Memverifikasi…' : 'Verifikasi dan masuk',
              ),
            ),
          ],
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      ),
    ),
  );
}

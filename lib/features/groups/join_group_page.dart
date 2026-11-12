import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../touring/touring_invitation.dart';
import '../touring/touring_detail_page.dart';

class JoinGroupPage extends StatefulWidget {
  const JoinGroupPage({super.key});

  @override
  State<JoinGroupPage> createState() => _JoinGroupPageState();
}

class _JoinGroupPageState extends State<JoinGroupPage> {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();
  bool _loading = false;
  String? _error;
  String? _success;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (!_formKey.currentState!.validate()) return;
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) {
      setState(() => _error = 'Sesi berakhir. Silakan masuk kembali.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final invitation = TouringInvitation.parse(_code.text)!;
      final group = await client
          .from('groups')
          .select('id, nama_grup, is_private')
          .eq('kode_undangan', invitation.groupCode)
          .maybeSingle();
      if (group == null) {
        if (mounted) setState(() => _error = 'Kode tidak valid');
        return;
      }
      final existing = await client
          .from('group_members')
          .select('status')
          .eq('group_id', group['id'])
          .eq('user_id', userId)
          .maybeSingle();
      if (existing != null) {
        if (existing['status'] == 'approved' && invitation.touringId != null) {
          await _openInvitation(group['id'].toString(), invitation.touringId!);
          return;
        }
        if (mounted) {
          setState(
            () => _error = existing['status'] == 'pending'
                ? 'Masih menunggu persetujuan Ketua. Buka kembali undangan setelah disetujui.'
                : 'Anda sudah pernah mengajukan atau bergabung dengan grup ini.',
          );
        }
        return;
      }
      final privateGroup = group['is_private'] == true;
      await client.from('group_members').insert({
        'group_id': group['id'],
        'user_id': userId,
        'role': 'anggota',
        'status': privateGroup ? 'pending' : 'approved',
      });
      if (!privateGroup && invitation.touringId != null && mounted) {
        await _openInvitation(group['id'].toString(), invitation.touringId!);
        return;
      }
      if (mounted) {
        setState(
          () => _success = privateGroup
              ? 'Permintaan bergabung dikirim. Tunggu persetujuan ketua.'
              : 'Berhasil bergabung dengan ${group['nama_grup']}.',
        );
      }
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(
          () => _error = e.code == '23505'
              ? 'Anda sudah terdaftar di grup ini.'
              : 'Gagal bergabung. Periksa izin data lalu coba lagi.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Gagal bergabung. Silakan coba lagi.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _scanQr() async {
    var permission = await Permission.camera.status;
    if (!permission.isGranted) permission = await Permission.camera.request();
    if (!permission.isGranted) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Izin kamera diperlukan untuk memindai QR.'),
          action: permission.isPermanentlyDenied
              ? SnackBarAction(label: 'Pengaturan', onPressed: openAppSettings)
              : null,
        ),
      );
      return;
    }
    if (!mounted) return;
    final value = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => const _QrScannerPage()));
    if (value == null || !mounted) return;
    final code = value.trim();
    if (TouringInvitation.parse(code) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'QR tidak berisi kode grup atau undangan touring yang valid.',
          ),
        ),
      );
      return;
    }
    setState(() {
      _code.text = code;
      _error = null;
    });
  }

  Future<void> _openInvitation(String groupId, String touringId) async {
    // A scanned invitation never grants membership or confirms a participant.
    await Supabase.instance.client
        .from('tourings')
        .select('id')
        .eq('id', touringId)
        .eq('group_id', groupId)
        .single();
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) =>
              TouringDetailPage(touringId: touringId, groupId: groupId),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Join Grup')),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: _success == null
              ? Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextFormField(
                        controller: _code,
                        decoration: const InputDecoration(
                          labelText: 'Kode grup atau undangan touring',
                          helperText: 'Tempel undangan atau masukkan kode grup 6 karakter.',
                          helperMaxLines: 2,
                        ),
                        autocorrect: false,
                        validator: (value) =>
                            TouringInvitation.parse(value ?? '') == null
                            ? 'Masukkan kode grup atau undangan yang valid.'
                            : null,
                      ),
                      OutlinedButton.icon(
                        onPressed: _loading ? null : _scanQr,
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('Scan QR'),
                      ),
                      if (_error != null)
                        Text(
                          _error!,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.error,
                              ),
                        ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _loading ? null : _join,
                        child: _loading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Join Grup'),
                      ),
                    ],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.check_circle_outline,
                      size: 64,
                      color: Colors.green,
                    ),
                    const SizedBox(height: 16),
                    Text(_success!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Selesai'),
                    ),
                  ],
                ),
        ),
      ),
    ),
  );
}

class _QrScannerPage extends StatefulWidget {
  const _QrScannerPage();

  @override
  State<_QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<_QrScannerPage> {
  final MobileScannerController _controller = MobileScannerController();
  bool _detected = false;

  void _onDetect(BarcodeCapture capture) {
    if (_detected) return;
    final value = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .firstOrNull;
    if (value == null) return;
    _detected = true;
    Navigator.of(context).pop(value);
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scan QR Grup')),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          Center(
            // Overlay scanner harus putih agar kontras di atas kamera.
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Text(
              'Arahkan kamera ke QR Code grup',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyLarge
                  ?.copyWith(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

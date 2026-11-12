import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'ride_talk_service.dart';

enum _TalkMode { ptt, continuous }

class RideTalkPage extends StatefulWidget {
  const RideTalkPage({super.key, required this.touringId});

  final String touringId;

  @override
  State<RideTalkPage> createState() => _RideTalkPageState();
}

class _RideTalkPageState extends State<RideTalkPage> {
  final _service = RideTalkService();
  _TalkMode _mode = _TalkMode.ptt;
  bool _loading = true;
  bool _connected = false;
  bool _micActive = false;
  bool _micTargetActive = false;
  bool _micUpdatePending = false;
  Future<void>? _micUpdate;
  bool _permissionPermanentlyDenied = false;
  bool _leaving = false;
  bool _allowPop = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
        _permissionPermanentlyDenied = false;
      });
    }
    try {
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final touring = await client
          .from('tourings')
          .select('status')
          .eq('id', widget.touringId)
          .single();
      if (touring['status'] != 'RUNNING') {
        throw const RideTalkException(
          'Ride Talk hanya tersedia saat touring berlangsung.',
        );
      }
      final participant = await client
          .from('touring_participants')
          .select('id')
          .eq('touring_id', widget.touringId)
          .eq('user_id', userId)
          .eq('status', 'confirmed')
          .maybeSingle();
      if (participant == null) {
        throw const RideTalkException(
          'Hanya peserta terkonfirmasi yang dapat memakai Ride Talk.',
        );
      }

      var permission = await Permission.microphone.status;
      if (!permission.isGranted) {
        permission = await Permission.microphone.request();
      }
      if (!permission.isGranted) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _permissionPermanentlyDenied =
              permission.isPermanentlyDenied || permission.isRestricted;
          _error =
              'Izin mikrofon diperlukan agar Anda dapat memakai Ride Talk.';
        });
        return;
      }

      try {
        await _service.joinChannel(touringId: widget.touringId);
      } catch (error) {
        if (!mounted) return;
        final message = error is RideTalkException
            ? error.message
            : error.toString();
        setState(() {
          _loading = false;
          _error = message;
        });
        await _showJoinFailureDialog(message);
        return;
      }
      await _service.setMicMuted(true);
      if (!mounted) {
        await _safeLeave();
        return;
      }
      setState(() {
        _connected = true;
        _micActive = false;
        _loading = false;
      });
    } on RideTalkException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error =
            'Ride Talk gagal dibuka. Periksa koneksi internet lalu coba lagi.';
      });
    }
  }

  Future<void> _showJoinFailureDialog(String message) async {
    if (!mounted) return;
    final channel = _service.lastJoinChannel ?? '';
    final token = _service.lastJoinToken ?? '';
    final preview = token.length > 20 ? token.substring(0, 20) : token;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Gagal Terhubung ke Ride Talk'),
        content: SingleChildScrollView(
          child: SelectableText(
            'Channel: [$channel] (panjang: ${channel.length})\n'
            'Token: [$preview...] (panjang: ${token.length})\n'
            'Error: $message',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _setMic(bool active) async {
    if (!_connected || _leaving) return;
    _micTargetActive = active;
    _micUpdatePending = true;
    if (_micUpdate != null) return _micUpdate;
    final update = _applyMicTarget();
    _micUpdate = update;
    try {
      await update;
    } finally {
      _micUpdate = null;
    }
  }

  Future<void> _applyMicTarget() async {
    while (_connected && !_leaving && _micUpdatePending) {
      _micUpdatePending = false;
      final active = _micTargetActive;
      try {
        await _service.setMicMuted(!active);
        _micActive = active;
        if (mounted) setState(() {});
      } on RideTalkException catch (error) {
        _message(error.message);
      }
    }
  }

  Future<void> _changeMode(_TalkMode mode) async {
    if (mode == _mode) return;
    await _setMic(false);
    if (mounted) setState(() => _mode = mode);
  }

  Future<void> _exit() async {
    if (_leaving) return;
    setState(() => _leaving = true);
    await _safeLeave(showError: true);
    if (!mounted) return;
    setState(() => _allowPop = true);
    Navigator.of(context).pop();
  }

  Future<void> _safeLeave({bool showError = false}) async {
    _micTargetActive = false;
    _micUpdatePending = false;
    _connected = false;
    try {
      await _micUpdate;
      await _service.leaveChannel();
    } on RideTalkException catch (error) {
      if (showError) _message(error.message);
    } finally {
      _connected = false;
      _micActive = false;
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  void dispose() {
    unawaited(_safeLeave());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_exit());
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          leading: IconButton(
            onPressed: _leaving ? null : _exit,
            tooltip: 'Keluar Ride Talk',
            icon: const Icon(Icons.arrow_back),
          ),
          title: const Text('Ride Talk'),
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Menghubungkan ke Ride Talk...'),
          ],
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.mic_off_outlined, size: 56, color: Colors.red),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              if (_permissionPermanentlyDenied)
                FilledButton(
                  onPressed: openAppSettings,
                  child: const Text('Buka Pengaturan Aplikasi'),
                )
              else
                FilledButton(
                  onPressed: _initialize,
                  child: const Text('Coba lagi'),
                ),
            ],
          ),
        ),
      );
    }

    final activeColor = _micActive ? Colors.red : Colors.grey;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  _connected ? Icons.wifi : Icons.wifi_off,
                  color: _connected ? Colors.green : Colors.red,
                ),
                const SizedBox(width: 8),
                Text(_connected ? 'Terhubung' : 'Tidak terhubung'),
              ],
            ),
            const SizedBox(height: 24),
            SegmentedButton<_TalkMode>(
              segments: const [
                ButtonSegment(
                  value: _TalkMode.ptt,
                  icon: Icon(Icons.touch_app_outlined),
                  label: Text('PTT'),
                ),
                ButtonSegment(
                  value: _TalkMode.continuous,
                  icon: Icon(Icons.mic_none_outlined),
                  label: Text('Mic ON/OFF'),
                ),
              ],
              selected: {_mode},
              onSelectionChanged: (selection) {
                unawaited(_changeMode(selection.first));
              },
            ),
            const Spacer(),
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 230,
              height: 230,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: activeColor.withValues(alpha: 0.15),
                border: Border.all(color: activeColor, width: 6),
                boxShadow: _micActive
                    ? [
                        BoxShadow(
                          color: Colors.red.withValues(alpha: 0.4),
                          blurRadius: 28,
                          spreadRadius: 8,
                        ),
                      ]
                    : null,
              ),
              child: _mode == _TalkMode.ptt
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onLongPressStart: (_) => unawaited(_setMic(true)),
                      onLongPressEnd: (_) => unawaited(_setMic(false)),
                      child: _MicContent(
                        active: _micActive,
                        label: _micActive
                            ? 'Sedang berbicara'
                            : 'Tahan untuk Bicara',
                      ),
                    )
                  : InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => unawaited(_setMic(!_micTargetActive)),
                      child: _MicContent(
                        active: _micActive,
                        label: _micActive ? 'Mic ON' : 'Mic OFF',
                      ),
                    ),
            ),
            const SizedBox(height: 20),
            Text(
              _mode == _TalkMode.ptt
                  ? 'Tahan tombol selama berbicara, lalu lepaskan untuk mematikan mikrofon.'
                  : 'Tekan tombol untuk menyalakan atau mematikan mikrofon.',
              textAlign: TextAlign.center,
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: _leaving ? null : _exit,
              icon: const Icon(Icons.logout_outlined),
              label: Text(_leaving ? 'Keluar...' : 'Keluar Ride Talk'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MicContent extends StatelessWidget {
  const _MicContent({required this.active, required this.label});

  final bool active;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            active ? Icons.mic_none_outlined : Icons.mic_off_outlined,
            size: 72,
            color: active ? Colors.red : Colors.grey.shade700,
          ),
          const SizedBox(height: 12),
          Text(
            label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
      ),
    );
  }
}

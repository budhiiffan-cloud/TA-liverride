import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/live_tracking/location_service.dart';

class SosButtonWidget extends StatefulWidget {
  const SosButtonWidget({
    super.key,
    required this.touringId,
    this.compact = false,
  });

  final String touringId;
  final bool compact;

  @override
  State<SosButtonWidget> createState() => _SosButtonWidgetState();
}

class _SosButtonWidgetState extends State<SosButtonWidget> {
  final _locationService = LocationService();
  bool _sending = false;

  Future<Position> _getSosPosition() async {
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
    } catch (_) {
      try {
        final lastPosition = await Geolocator.getLastKnownPosition().timeout(
          const Duration(seconds: 5),
        );
        if (lastPosition != null) return lastPosition;
      } catch (_) {
        // GPS dan lokasi cadangan tidak tersedia.
      }
      throw const LocationServiceException(
        'Lokasi GPS belum berhasil diperoleh dan lokasi terakhir tidak tersedia. '
        'Pindah ke area terbuka, lalu tekan Coba Lagi.',
      );
    }
  }

  Future<void> _sendSos() async {
    if (_sending) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: const BoxDecoration(
                  color: Color(0xFFFFE4E8),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.warning_amber_rounded,
                  color: Color(0xFFD32F2F),
                  size: 42,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Kirim Permintaan Darurat?',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                'Lokasi Anda akan dikirim kepada Ketua dan Leader touring agar bantuan dapat segera diberikan.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant,
                        side: BorderSide(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Batal'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFD32F2F),
                      ),
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Ya, Kirim'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _sending = true);
    try {
      final client = Supabase.instance.client;
      final userId = client.auth.currentUser?.id;
      if (userId == null) {
        throw const LocationServiceException(
          'Sesi berakhir. Silakan masuk kembali.',
        );
      }

      final touring = await client
          .from('tourings')
          .select('status, group_id')
          .eq('id', widget.touringId)
          .single();
      if (touring['status'] != 'RUNNING') {
        throw const LocationServiceException(
          'SOS hanya dapat dikirim saat touring berlangsung.',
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
        throw const LocationServiceException(
          'Hanya peserta touring yang dapat mengirim SOS.',
        );
      }

      await _locationService.requestLocationPermission();
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const LocationServiceException(
          'GPS tidak aktif. Aktifkan layanan lokasi lalu coba lagi.',
        );
      }
      final position = await _getSosPosition();
      await client.from('sos_requests').insert({
        'touring_id': widget.touringId,
        'user_id': userId,
        'latitude': position.latitude,
        'longitude': position.longitude,
        'status': 'open',
      });
      var notificationFailed = false;
      try {
        final groupLeaders = await client
            .from('group_members')
            .select('user_id')
            .eq('group_id', touring['group_id'])
            .eq('role', 'ketua')
            .eq('status', 'approved');
        final touringLeaders = await client
            .from('touring_participants')
            .select('user_id')
            .eq('touring_id', widget.touringId)
            .eq('is_leader', true)
            .eq('status', 'confirmed');
        final profile = await client
            .from('profiles')
            .select('nama')
            .eq('id', userId)
            .maybeSingle();
        final recipients = <String>{};
        for (final row in groupLeaders) {
          final id = row['user_id']?.toString();
          if (id != null) recipients.add(id);
        }
        for (final row in touringLeaders) {
          final id = row['user_id']?.toString();
          if (id != null) recipients.add(id);
        }
        final senderName = profile?['nama']?.toString() ?? 'Seorang peserta';
        if (recipients.isNotEmpty) {
          await client
              .from('notifications')
              .insert(
                recipients
                    .map(
                      (recipientId) => {
                        'user_id': recipientId,
                        'tipe': 'sos',
                        'judul': 'SOS Diterima',
                        'isi': '$senderName mengirim permintaan darurat',
                        'related_id': widget.touringId,
                      },
                    )
                    .toList(),
              );
        }
      } catch (_) {
        notificationFailed = true;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_outline, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  notificationFailed
                      ? 'SOS terkirim, tetapi notifikasi gagal dikirim.'
                      : 'SOS terkirim, Ketua akan segera membantu.',
                ),
              ),
            ],
          ),
          backgroundColor: const Color(0xFF2E7D32),
        ),
      );
    } on LocationServiceException catch (error) {
      if (!mounted) return;
      final isGpsDisabled = error.message.startsWith('GPS');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message),
          action: isGpsDisabled
              ? SnackBarAction(
                  label: 'Aktifkan GPS',
                  onPressed: Geolocator.openLocationSettings,
                )
              : error.openSettings
              ? SnackBarAction(label: 'Pengaturan', onPressed: openAppSettings)
              : SnackBarAction(label: 'Coba Lagi', onPressed: _sendSos),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'SOS gagal dikirim. Periksa GPS dan koneksi internet lalu coba lagi.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.compact) {
      return Center(
        child: SizedBox.square(
          dimension: 82,
          child: Material(
            color: const Color(0xFFD32F2F),
            elevation: 8,
            shadowColor: const Color(0x66D32F2F),
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: _sending ? null : _sendSos,
              child: Center(
                child: _sending
                    ? const SizedBox.square(
                        dimension: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            color: Colors.white,
                            size: 34,
                          ),
                          Text(
                            'SOS',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: widget.compact
              ? const Color(0xFFFFE4E8)
              : Colors.red.shade700,
          foregroundColor: widget.compact
              ? const Color(0xFFC62828)
              : Colors.white,
          padding: EdgeInsets.symmetric(vertical: widget.compact ? 12 : 16),
        ),
        onPressed: _sending ? null : _sendSos,
        icon: _sending
            ? SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: widget.compact ? Color(0xFFC62828) : Colors.white,
                ),
              )
            : Icon(
                widget.compact ? Icons.warning_amber_rounded : Icons.sos,
                size: widget.compact ? 20 : 28,
              ),
        label: Text(
          _sending
              ? widget.compact
                    ? 'Mengirim...'
                    : 'Mengambil lokasi...'
              : widget.compact
              ? 'SOS'
              : 'SOS DARURAT',
        ),
      ),
    );
  }
}

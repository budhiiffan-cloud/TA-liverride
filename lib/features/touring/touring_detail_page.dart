import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'join_touring_button.dart';

import 'package:liverride/features/chat/chat_page.dart';
import 'package:liverride/features/live_tracking/live_tracking_map_page.dart';
import 'package:liverride/features/live_tracking/route_tracking_sessions.dart';
import 'package:liverride/features/readiness/manage_requirements_page.dart';
import 'package:liverride/features/readiness/readiness_checklist_page.dart';
import 'package:liverride/features/readiness/review_readiness_page.dart';
import 'package:liverride/features/route_plan/checkpoint_progress_widget.dart';
import 'package:liverride/features/route_plan/route_plan_page.dart';
import 'package:liverride/features/route_plan/touring_map_page.dart';
import 'package:liverride/features/sos/sos_list_page.dart';

import 'touring_common.dart';
import 'edit_touring_page.dart';
import 'touring_flow.dart';
import 'touring_invitation.dart';
import '../history_stats/touring_photos_page.dart';
import '../history_stats/export_pdf_page.dart';

String _formatDistance(Object? value) {
  final meters = value is num ? value.toDouble() : double.tryParse('$value');
  return meters == null ? '-' : '${(meters / 1000).toStringAsFixed(1)} km';
}

String _formatDuration(Object? value) {
  final seconds = value is num ? value.round() : int.tryParse('$value');
  if (seconds == null) return '-';
  final totalMinutes = (seconds / 60).round();
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours == 0) return '$minutes menit';
  if (minutes == 0) return '$hours jam';
  return '$hours jam $minutes menit';
}

class TouringDetailPage extends StatefulWidget {
  const TouringDetailPage({
    super.key,
    required this.touringId,
    required this.groupId,
    this.readOnly = false,
  });
  final String touringId;
  final String groupId;
  final bool readOnly;

  @override
  State<TouringDetailPage> createState() => _TouringDetailPageState();
}

class _TouringDetailPageState extends State<TouringDetailPage> {
  bool _loading = true;
  bool _busy = false;
  bool _failed = false;
  int _progressVersion = 0;
  String? _role;
  Map<String, dynamic>? _touring;
  List<Map<String, dynamic>> _participants = [];
  RealtimeChannel? _sosChannel;
  int _openSosCount = 0;
  bool _canManageSos = false;
  int _readinessApproved = 0;
  int _readinessTotal = 0;
  Timer? _statusPoll;
  bool _pollingStatus = false;
  int _preparationSection = 0;
  List<Map<String, dynamic>> _checkpoints = [];
  TouringReadiness _readiness = const TouringReadiness(
    requirements: 0,
    approvedByUser: {},
  );

  Future<void> _openMap() async {
    if (_touring?['status'] == 'RUNNING') {
      await _openLiveTracking();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => TouringMapPage(
          touringId: widget.touringId,
          groupId: widget.groupId,
        ),
      ),
    );
    if (mounted) {
      setState(() {
        _progressVersion++;
      });
    }
  }

  Future<void> _openPlan() async {
    if (widget.readOnly || _role != 'ketua' || _touring?['status'] != 'OPEN') {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            RoutePlanPage(touringId: widget.touringId, groupId: widget.groupId),
      ),
    );
    if (mounted) {
      await _refresh();
    }
  }

  Future<void> _openEditTouring() async {
    final touring = _touring;
    if (touring == null || _role != 'ketua' || touring['status'] != 'OPEN') {
      return;
    }
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => EditTouringPage(
          touringId: widget.touringId,
          initialTouring: touring,
        ),
      ),
    );
    if (changed == true && mounted) await _refresh();
  }

  Future<void> _openLiveTracking() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LiveTrackingMapPage(
          touringId: widget.touringId,
          groupId: widget.groupId,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openChat() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            ChatPage(touringId: widget.touringId, groupId: widget.groupId),
      ),
    );
  }

  Future<void> _showInvitation() async {
    try {
      final group = await Supabase.instance.client
          .from('groups')
          .select('kode_undangan')
          .eq('id', widget.groupId)
          .single();
      final code = group['kode_undangan']?.toString();
      if (code == null || !mounted) return;
      final invitation = TouringInvitation(code, widget.touringId).encode();
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Undang peserta',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                ColoredBox(
                  color: Colors.white,
                  child: QrImageView(data: invitation, size: 220),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Penerima dapat scan atau menempelkan undangan di halaman Join Grup. Persetujuan grup privat dan kuota touring tetap berlaku.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: invitation));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Undangan disalin.')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Salin undangan'),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (_) {
      _message('Undangan tidak dapat dimuat. Coba lagi.');
    }
  }

  Future<void> _openSosList() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            SosListPage(touringId: widget.touringId, groupId: widget.groupId),
      ),
    );
    if (mounted) unawaited(_loadOpenSosCount());
  }

  Future<void> _openReadinessChecklist() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReadinessChecklistPage(touringId: widget.touringId),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openManageRequirements() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ManageRequirementsPage(
          touringId: widget.touringId,
          groupId: widget.groupId,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openReviewReadiness([String? userId]) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ReviewReadinessPage(
          touringId: widget.touringId,
          groupId: widget.groupId,
          initialUserId: userId,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  @override
  void initState() {
    super.initState();
    _refresh();
    _statusPoll = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_pollStatus()),
    );
  }

  Future<void> _pollStatus() async {
    if (!mounted ||
        _loading ||
        _pollingStatus ||
        !['OPEN', 'RUNNING'].contains(_touring?['status']) ||
        Supabase.instance.client.auth.currentUser == null) {
      return;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    _pollingStatus = true;
    try {
      final row = await Supabase.instance.client
          .from('tourings')
          .select('status')
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .single();
      if (mounted && !_loading && row['status'] != _touring?['status']) {
        await _refresh();
      }
    } catch (_) {
      // A temporary connection failure must not clear the current workspace.
    } finally {
      _pollingStatus = false;
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final role = await groupRole(widget.groupId);
      if (role == null) throw StateError('Bukan anggota grup');
      final client = Supabase.instance.client;
      final touring = await client
          .from('tourings')
          .select(
            'id, group_id, nama_perjalanan, titik_awal, titik_tujuan, tanggal, kuota_peserta, status, total_jarak_meter, total_durasi_detik',
          )
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .single();
      final participants = await client
          .from('touring_participants')
          .select(
            'id, user_id, status, is_leader, is_sweeper, attendance, profiles!touring_participants_user_id_fkey(nama, foto_profil_url)',
          )
          .eq('touring_id', widget.touringId);
      final currentUserId = client.auth.currentUser?.id;
      final isTouringLeader = participants.any(
        (participant) =>
            participant['user_id'] == currentUserId &&
            participant['is_leader'] == true &&
            participant['status'] == 'confirmed',
      );
      final canManageSos = role == 'ketua' || isTouringLeader;
      final readiness = await _getReadinessProgress(participants);
      final checkpoints = await client
          .from('checkpoints')
          .select('id, tipe, urutan, latitude, longitude')
          .eq('touring_id', widget.touringId)
          .order('urutan', ascending: true);
      if (!mounted) return;
      setState(() {
        _role = role;
        _touring = touring;
        _participants = participants;
        _canManageSos = canManageSos;
        _readinessApproved = readiness.approved;
        _readinessTotal = readiness.total;
        _readiness = readiness;
        _checkpoints = checkpoints;
        _loading = false;
      });
      if (canManageSos && touring['status'] == 'RUNNING' && !widget.readOnly) {
        _subscribeToSos();
        unawaited(_loadOpenSosCount());
      } else {
        if (mounted) setState(() => _openSosCount = 0);
        await _removeSosChannel();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  Future<TouringReadiness> _getReadinessProgress(
    List<Map<String, dynamic>> participants,
  ) async {
    final client = Supabase.instance.client;
    final requirements = await client
        .from('readiness_requirements')
        .select('id')
        .eq('touring_id', widget.touringId);
    final requirementIds = requirements
        .map((row) => row['id'].toString())
        .toSet();
    final participantIds = participants
        .where((row) => row['status'] == 'confirmed')
        .map((row) => row['user_id'].toString())
        .toSet();
    final total = requirementIds.length * participantIds.length;
    final approvedByUser = {for (final id in participantIds) id: 0};
    if (total == 0) {
      return TouringReadiness(
        requirements: requirementIds.length,
        approvedByUser: approvedByUser,
      );
    }

    final rows = await client
        .from('readiness_submissions')
        .select('requirement_id, user_id, status, created_at')
        .inFilter('requirement_id', requirementIds.toList())
        .inFilter('user_id', participantIds.toList())
        .order('created_at', ascending: false);
    final latestStatuses = <String, String>{};
    for (final row in rows) {
      final key = '${row['requirement_id']}:${row['user_id']}';
      latestStatuses.putIfAbsent(key, () => row['status'].toString());
    }
    for (final entry in latestStatuses.entries) {
      if (entry.value == 'approved') {
        final user = entry.key.substring(entry.key.indexOf(':') + 1);
        approvedByUser[user] = (approvedByUser[user] ?? 0) + 1;
      }
    }
    return TouringReadiness(
      requirements: requirementIds.length,
      approvedByUser: approvedByUser,
    );
  }

  void _subscribeToSos() {
    if (_sosChannel != null) return;
    _sosChannel = Supabase.instance.client
        .channel('sos_badge_${widget.touringId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'sos_requests',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'touring_id',
            value: widget.touringId,
          ),
          callback: (_) => unawaited(_loadOpenSosCount()),
        )
        .subscribe();
  }

  Future<void> _loadOpenSosCount() async {
    try {
      final rows = await Supabase.instance.client
          .from('sos_requests')
          .select('id')
          .eq('touring_id', widget.touringId)
          .eq('status', 'open');
      if (mounted) setState(() => _openSosCount = rows.length);
    } catch (_) {
      // Badge akan dicoba lagi pada refresh atau event Realtime berikutnya.
    }
  }

  Future<void> _removeSosChannel() async {
    final channel = _sosChannel;
    _sosChannel = null;
    if (channel != null) {
      await Supabase.instance.client.removeChannel(channel);
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _approve(Map<String, dynamic> participant) async {
    final touring = _touring;
    if (touring == null || _role != 'ketua') return;
    setState(() {
      _busy = true;
    });
    try {
      final count = await confirmedCount(widget.touringId);
      if (count >= (touring['kuota_peserta'] as num).toInt()) {
        _message('Kuota penuh');
        return;
      }
      final updated = await Supabase.instance.client
          .from('touring_participants')
          .update({
            'status': 'confirmed',
            'approved_by': Supabase.instance.client.auth.currentUser!.id,
            'approved_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', participant['id'])
          .eq('touring_id', widget.touringId)
          .eq('status', 'waiting_list')
          .select('id');
      if (updated.isEmpty) throw StateError('Tidak diperbarui');
      try {
        await Supabase.instance.client.from('notifications').insert({
          'user_id': participant['user_id'],
          'tipe': 'approval',
          'judul': 'Kamu Bergabung ke Touring',
          'isi':
              'Kamu berhasil bergabung ke ${touring['nama_perjalanan'] ?? 'touring'}',
          'related_id': widget.touringId,
        });
      } catch (_) {
        _message('Peserta disetujui, tetapi notifikasi gagal dikirim.');
      }
      _message('Peserta disetujui.');
      await _refresh();
    } catch (_) {
      _message('Gagal menyetujui peserta. Silakan coba lagi.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _setLeader(Map<String, dynamic> participant) async {
    if (_role != 'ketua') return;
    setState(() {
      _busy = true;
    });
    try {
      final client = Supabase.instance.client;
      await client
          .from('touring_participants')
          .update({'is_leader': false})
          .eq('touring_id', widget.touringId)
          .eq('is_leader', true);
      final updated = await client
          .from('touring_participants')
          .update({'is_leader': true})
          .eq('id', participant['id'])
          .eq('touring_id', widget.touringId)
          .eq('status', 'confirmed')
          .select('id');
      if (updated.isEmpty) throw StateError('Tidak diperbarui');
      _message('Leader diperbarui.');
      await _refresh();
    } catch (_) {
      _message('Gagal menunjuk Leader. Silakan coba lagi.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _toggleSweeper(Map<String, dynamic> participant) async {
    if (_role != 'ketua') return;
    setState(() {
      _busy = true;
    });
    try {
      final updated = await Supabase.instance.client
          .from('touring_participants')
          .update({'is_sweeper': participant['is_sweeper'] != true})
          .eq('id', participant['id'])
          .eq('touring_id', widget.touringId)
          .eq('status', 'confirmed')
          .select('id');
      if (updated.isEmpty) throw StateError('Tidak diperbarui');
      _message('Sweeper diperbarui.');
      await _refresh();
    } catch (_) {
      _message('Gagal mengubah Sweeper. Silakan coba lagi.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _changeStatus(String next) async {
    if (_role != 'ketua' || widget.readOnly || _busy) return;
    final previous = next == 'RUNNING' ? 'OPEN' : 'RUNNING';
    if (next == 'RUNNING') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Mulai Touring?'),
          content: const Text(
            'Status touring akan berubah menjadi berlangsung.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Mulai'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    if (next == 'COMPLETED') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Selesaikan touring?'),
          content: const Text(
            'Tracking perjalanan akan dihentikan dan ringkasan perjalanan dibuka.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Kembali'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Selesaikan'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    setState(() {
      _busy = true;
    });
    List<Map<String, dynamic>>? startingParticipants;
    try {
      if (await groupRole(widget.groupId) != 'ketua') {
        throw StateError('Akses berubah');
      }
      if (next == 'RUNNING') {
        try {
          startingParticipants = await Supabase.instance.client
              .from('touring_participants')
              .select('user_id, status, is_leader')
              .eq('touring_id', widget.touringId)
              .eq('status', 'confirmed');
          final readiness = await _getReadinessProgress(startingParticipants);
          final checkpoints = await Supabase.instance.client
              .from('checkpoints')
              .select('latitude, longitude')
              .eq('touring_id', widget.touringId);
          if (!mounted) return;
          setState(() {
            _checkpoints = checkpoints;
            _readiness = readiness;
            _readinessApproved = readiness.approved;
            _readinessTotal = readiness.total;
          });
          if (!touringRouteReady(checkpoints)) {
            _message(
              'Lengkapi titik awal dan tujuan pada bagian Rute terlebih dahulu.',
            );
            return;
          }
          if (startingParticipants
                  .where((row) => row['is_leader'] == true)
                  .length !=
              1) {
            await _refresh();
            _message(
              'Tetapkan satu Leader pada bagian Peserta terlebih dahulu.',
            );
            return;
          }
          if (!mounted) return;
          setState(() {
            _readinessApproved = readiness.approved;
            _readinessTotal = readiness.total;
          });
          if (readiness.approved < readiness.total) {
            _message(
              'Touring belum dapat dimulai. ${readiness.approved}/${readiness.total} syarat disetujui.',
            );
            return;
          }
        } catch (_) {
          _message('Status kesiapan gagal diperiksa. Silakan coba lagi.');
          return;
        }
      }
      final update = <String, dynamic>{'status': next};
      if (next == 'RUNNING') {
        update['started_by'] = Supabase.instance.client.auth.currentUser!.id;
        update['started_at'] = DateTime.now().toUtc().toIso8601String();
      } else if (next == 'COMPLETED') {
        update['completed_at'] = DateTime.now().toUtc().toIso8601String();
      }
      final updated = await Supabase.instance.client
          .from('tourings')
          .update(update)
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .eq('status', previous)
          .select('id');
      if (updated.isEmpty) throw StateError('Tidak diperbarui');
      if (next == 'COMPLETED') {
        RouteTrackingSessions.instance.endTouring(widget.touringId);
      }
      if (next == 'RUNNING') {
        final recipients = startingParticipants!
            .where((participant) => participant['status'] == 'confirmed')
            .map((participant) => participant['user_id']?.toString())
            .whereType<String>()
            .toSet();
        try {
          for (final recipientId in recipients) {
            await Supabase.instance.client.from('notifications').insert({
              'user_id': recipientId,
              'tipe': 'status_touring',
              'judul': 'Touring Dimulai',
              'isi':
                  '${_touring?['nama_perjalanan'] ?? 'Touring'} telah dimulai',
              'related_id': widget.touringId,
            });
          }
        } catch (_) {
          _message(
            'Touring dimulai, tetapi sebagian notifikasi gagal dikirim.',
          );
        }
      }
      _message(next == 'RUNNING' ? 'Touring dimulai.' : 'Touring selesai.');
      await _refresh();
      if (next == 'RUNNING' &&
          mounted &&
          _touring?['status'] == 'RUNNING' &&
          _participants.any(
            (p) =>
                p['user_id'] == Supabase.instance.client.auth.currentUser?.id &&
                p['status'] == 'confirmed',
          )) {
        setState(() => _busy = false);
        await _openLiveTracking();
      }
    } catch (_) {
      _message('Gagal mengubah status touring. Silakan coba lagi.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _cancelTouring() async {
    if (_role != 'ketua' || _touring?['status'] != 'OPEN' || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Batalkan Touring?'),
        content: const Text(
          'Touring yang dibatalkan tidak dapat dimulai kembali.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Kembali'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Batalkan Touring'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final updated = await Supabase.instance.client
          .from('tourings')
          .update({'status': 'CANCELLED'})
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .eq('status', 'OPEN')
          .select('id');
      if (updated.isEmpty) throw StateError('Touring tidak diperbarui');
      _message('Touring berhasil dibatalkan.');
      await _refresh();
    } catch (_) {
      _message('Gagal membatalkan touring. Silakan coba lagi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeParticipant(Map<String, dynamic> participant) async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (widget.readOnly ||
        _role != 'ketua' ||
        _touring?['status'] != 'OPEN' ||
        _busy ||
        userId == null ||
        participant['user_id'] == userId) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Keluarkan dari touring?'),
        content: Text(
          '${_name(participant)} tidak lagi dihitung sebagai peserta atau dalam '
          'syarat kesiapan touring. Keanggotaan grup dan riwayat kesiapan tetap tersimpan.'
          '${participant['is_leader'] == true ? '\n\nTunjuk Leader pengganti sebelum memulai touring.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Keluarkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final client = Supabase.instance.client;
      if (await groupRole(widget.groupId) != 'ketua') {
        _message('Hanya Ketua yang dapat mengeluarkan peserta.');
        await _refresh();
        return;
      }
      final touring = await client
          .from('tourings')
          .select('status')
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .single();
      if (touring['status'] != 'OPEN') {
        _message('Peserta hanya dapat dikeluarkan sebelum touring dimulai.');
        await _refresh();
        return;
      }
      final updated = await client
          .from('touring_participants')
          .update({
            'status': 'cancelled',
            'is_leader': false,
            'is_sweeper': false,
            'attendance': false,
          })
          .eq('id', participant['id'])
          .eq('touring_id', widget.touringId)
          .eq('user_id', participant['user_id'])
          .inFilter('status', ['confirmed', 'waiting_list'])
          .select('id');
      if (updated.isEmpty) throw StateError('Peserta tidak diperbarui');
      _message('Peserta berhasil dikeluarkan dari touring.');
      await _refresh();
    } catch (_) {
      _message('Gagal mengeluarkan peserta. Silakan coba lagi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelParticipation(Map<String, dynamic> participant) async {
    if (_role == 'ketua' || _touring?['status'] != 'OPEN' || _busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Batalkan Keikutsertaan?'),
        content: const Text(
          'Kamu dapat bergabung kembali selama touring masih dibuka.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Kembali'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Batalkan Keikutsertaan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final updated = await Supabase.instance.client
          .from('touring_participants')
          .update({
            'status': 'cancelled',
            'is_leader': false,
            'is_sweeper': false,
            'attendance': false,
          })
          .eq('id', participant['id'])
          .eq('touring_id', widget.touringId)
          .eq('user_id', userId)
          .inFilter('status', ['confirmed', 'waiting_list'])
          .select('id');
      if (updated.isEmpty) throw StateError('Keikutsertaan tidak diperbarui');
      _message('Keikutsertaan berhasil dibatalkan.');
      await _refresh();
    } catch (_) {
      _message('Gagal membatalkan keikutsertaan. Silakan coba lagi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkIn(Map<String, dynamic> own) async {
    setState(() {
      _busy = true;
    });
    try {
      final status = await Supabase.instance.client
          .from('tourings')
          .select('status')
          .eq('id', widget.touringId)
          .single();
      if (status['status'] != 'RUNNING') throw StateError('Belum berlangsung');
      final updated = await Supabase.instance.client
          .from('touring_participants')
          .update({'attendance': true})
          .eq('id', own['id'])
          .eq('touring_id', widget.touringId)
          .eq('user_id', Supabase.instance.client.auth.currentUser!.id)
          .eq('status', 'confirmed')
          .select('id');
      if (updated.isEmpty) throw StateError('Tidak diperbarui');
      _message('Check-in berhasil.');
      await _refresh();
    } catch (_) {
      _message('Check-in gagal. Silakan coba lagi.');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  String _name(Map<String, dynamic> row) {
    final profile = row['profiles'];
    return profile is Map<String, dynamic> && profile['nama'] != null
        ? profile['nama'].toString()
        : 'Peserta';
  }

  @override
  void dispose() {
    _statusPoll?.cancel();
    final channel = _sosChannel;
    if (channel != null) {
      unawaited(Supabase.instance.client.removeChannel(channel));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Touring')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_failed || _touring == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Touring')),
        body: Center(
          child: TextButton(
            onPressed: _refresh,
            child: const Text('Gagal memuat touring. Coba lagi'),
          ),
        ),
      );
    }
    final touring = _touring!;
    final status = touring['status'].toString();
    final confirmed = _participants
        .where((p) => p['status'] == 'confirmed')
        .toList();
    final waiting = _participants
        .where((p) => p['status'] == 'waiting_list')
        .toList();
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final own = _participants.where((p) => p['user_id'] == userId).firstOrNull;
    final next = touringNextAction(
      status: status,
      role: _role,
      participation: own?['status']?.toString(),
      readOnly: widget.readOnly,
      routeReady: touringRouteReady(_checkpoints),
      uniqueLeader: confirmed.where((p) => p['is_leader'] == true).length == 1,
      allReady: _readinessApproved >= _readinessTotal,
      ownReady: userId != null && _readiness.readyFor(userId),
    );
    final phase = switch (status) {
      'OPEN' => 'Persiapan',
      'RUNNING' => 'Perjalanan',
      'COMPLETED' => 'Ringkasan Perjalanan',
      _ => 'Touring Dibatalkan',
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(phase),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Menu touring',
            onSelected: (value) {
              if (value == 'refresh') _refresh();
              if (value == 'edit') _openEditTouring();
              if (value == 'cancel') _cancelTouring();
              if (value == 'complete') _changeStatus('COMPLETED');
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'refresh', child: Text('Muat ulang')),
              if (!widget.readOnly && _role == 'ketua' && status == 'OPEN') ...[
                const PopupMenuItem(
                  value: 'edit',
                  child: Text('Edit informasi touring'),
                ),
                const PopupMenuItem(
                  value: 'cancel',
                  child: Text('Batalkan touring'),
                ),
              ],
              if (!widget.readOnly && _role == 'ketua' && status == 'RUNNING')
                PopupMenuItem(
                  value: 'complete',
                  enabled: !_busy,
                  child: const Text('Selesaikan Touring'),
                ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: _primaryAction(next, own),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            _TouringHeaderCard(
              touring: touring,
              status: status,
              confirmedCount: confirmed.length,
            ),
            const SizedBox(height: 18),
            if (status != 'CANCELLED')
              Row(
                children: [
                  for (final label in const [
                    'Persiapan',
                    'Perjalanan',
                    'Ringkasan',
                  ])
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Column(
                          children: [
                            Icon(
                              label == phase ||
                                      (label == 'Ringkasan' &&
                                          status == 'COMPLETED')
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              color: Theme.of(context).colorScheme.primary,
                              size: 18,
                            ),
                            const SizedBox(height: 4),
                            Text(label, textAlign: TextAlign.center),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 18),
            if (status == 'OPEN') ...[
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('Rute')),
                  ButtonSegment(value: 1, label: Text('Peserta')),
                  ButtonSegment(value: 2, label: Text('Kesiapan')),
                ],
                selected: {_preparationSection},
                showSelectedIcon: false,
                onSelectionChanged: (value) =>
                    setState(() => _preparationSection = value.single),
              ),
              const SizedBox(height: 14),
              if (_preparationSection == 0) ...[
                _InlineNotice(
                  text: touringRouteReady(_checkpoints)
                      ? '${_checkpoints.length} titik rute tersedia. Periksa rute sebelum berangkat.'
                      : 'Titik awal dan tujuan belum lengkap. Ketua perlu melengkapi rute sebelum mulai.',
                ),
                _TouringActionCard(
                  icon: Icons.map_outlined,
                  label: 'Lihat Peta & Checkpoint',
                  onTap: _openMap,
                ),
                if (_role == 'ketua' && !widget.readOnly)
                  _TouringActionCard(
                    icon: Icons.edit_location_alt_outlined,
                    label: 'Lengkapi Rute',
                    onTap: _openPlan,
                  ),
                if (!widget.readOnly)
                  _TouringActionCard(
                    icon: Icons.chat_bubble_outline,
                    label: 'Chat persiapan',
                    onTap: _openChat,
                  ),
              ],
              if (_preparationSection == 1) ...[
                if (!widget.readOnly)
                  _TouringActionCard(
                    icon: Icons.qr_code,
                    label: 'Undang peserta',
                    onTap: _showInvitation,
                  ),
                ..._participantContent(confirmed, waiting, status),
              ],
              if (_preparationSection == 2) ...[
                _ReadinessCard(
                  approved: _readinessApproved,
                  total: _readinessTotal,
                  showChecklist:
                      !widget.readOnly && own?['status'] == 'confirmed',
                  onChecklist: _openReadinessChecklist,
                ),
                if (_readinessApproved < _readinessTotal)
                  const _InlineNotice(
                    text: 'Lengkapi checklist yang kurang. Persetujuan dilakukan oleh Panitia sebelum Ketua memulai touring.',
                  ),
                if (_role == 'panitia' && !widget.readOnly) ...[
                  const SizedBox(height: 10),
                  _TouringActionCard(
                    icon: Icons.rule_outlined,
                    label: 'Syarat & template kesiapan',
                    onTap: _openManageRequirements,
                  ),
                  _TouringActionCard(
                    icon: Icons.fact_check_outlined,
                    label: 'Review Kesiapan Peserta',
                    onTap: () => _openReviewReadiness(),
                  ),
                ],
                const SizedBox(height: 12),
                ..._participantContent(
                  confirmed,
                  const [],
                  status,
                  readinessOnly: true,
                ),
              ],
            ],
            if (status == 'RUNNING') ...[
              const _InlineNotice(
                text: 'Peta, rute, checkpoint, anggota, komunikasi, dan SOS tersedia di Live Tracking.',
              ),
              if (own?['status'] != 'confirmed')
                const _InlineNotice(
                  text: 'Live Tracking hanya tersedia untuk peserta terkonfirmasi.',
                ),
              if (!widget.readOnly && _canManageSos)
                _TouringActionCard(
                  icon: Icons.emergency_outlined,
                  label: 'Pantau SOS',
                  badgeCount: _openSosCount,
                  onTap: _openSosList,
                ),
              if (!widget.readOnly &&
                  own?['status'] == 'confirmed' &&
                  own?['attendance'] != true)
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _checkIn(own!),
                  icon: const Icon(Icons.how_to_reg),
                  label: const Text('Check-in kehadiran'),
                ),
              ExpansionTile(
                title: Text('Peserta (${confirmed.length})'),
                children: _participantContent(confirmed, const [], status),
              ),
            ],
            if (status == 'COMPLETED') ...[
              const _InlineNotice(
                text: 'Perjalanan selesai. Lihat rute dan hasil perjalanan di bawah ini.',
              ),
              _TouringActionCard(
                icon: Icons.map_outlined,
                label: 'Lihat Rute & Checkpoint',
                onTap: _openMap,
              ),
              _TouringActionCard(
                icon: Icons.photo_library_outlined,
                label: 'Foto perjalanan',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        TouringPhotosPage(touringId: widget.touringId),
                  ),
                ),
              ),
              _TouringActionCard(
                icon: Icons.picture_as_pdf_outlined,
                label: 'Ekspor laporan PDF',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => ExportPdfPage(touringId: widget.touringId),
                  ),
                ),
              ),
              ExpansionTile(
                title: const Text('Progres checkpoint'),
                children: [
                  CheckpointProgressWidget(
                    key: ValueKey(_progressVersion),
                    touringId: widget.touringId,
                  ),
                ],
              ),
              ExpansionTile(
                title: Text('Peserta (${confirmed.length})'),
                children: _participantContent(confirmed, const [], status),
              ),
            ],
            if (status == 'CANCELLED')
              const _InlineNotice(
                text: 'Touring dibatalkan. Pendaftaran dan perjalanan tidak tersedia.',
              ),
            if (own?['status'] == 'waiting_list')
              const _InlineNotice(
                text: 'Anda berada di waiting list. Kuota dan persetujuan Ketua tetap berlaku.',
              ),
            if (own?['attendance'] == true)
              const _InlineNotice(text: 'Anda sudah check-in.'),
            if (!widget.readOnly &&
                status == 'OPEN' &&
                _role != 'ketua' &&
                (own?['status'] == 'confirmed' ||
                    own?['status'] == 'waiting_list'))
              TextButton(
                onPressed: _busy ? null : () => _cancelParticipation(own!),
                child: const Text('Batalkan keikutsertaan'),
              ),
          ],
        ),
      ),
    );
  }

  Widget? _primaryAction(TouringNextAction action, Map<String, dynamic>? own) {
    if (action == TouringNextAction.none) return null;
    Widget button;
    if (action == TouringNextAction.join) {
      button = JoinTouringButton(
        touringId: widget.touringId,
        groupId: widget.groupId,
        onJoined: _refresh,
      );
    } else {
      final (label, callback) = switch (action) {
        TouringNextAction.route => ('Lengkapi Rute', _openPlan),
        TouringNextAction.participants => (
          'Tetapkan Leader',
          () async {
            setState(() => _preparationSection = 1);
          },
        ),
        TouringNextAction.readiness => (
          'Lihat Kesiapan Peserta',
          () async {
            setState(() => _preparationSection = 2);
          },
        ),
        TouringNextAction.checklist => (
          'Lengkapi Kesiapan',
          _openReadinessChecklist,
        ),
        TouringNextAction.start => (
          'Mulai Touring',
          () => _changeStatus('RUNNING'),
        ),
        TouringNextAction.travel => (
          'Buka Perjalanan / Live Tracking',
          _openLiveTracking,
        ),
        _ => (
          own?['status'] == 'waiting_list'
              ? 'Menunggu kuota peserta'
              : 'Menunggu Ketua memulai',
          null,
        ),
      };
      button = FilledButton(
        onPressed: _busy ? null : callback,
        child: Text(label, textAlign: TextAlign.center),
      );
    }
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: SizedBox(width: double.infinity, child: button),
        ),
      ),
    );
  }

  List<Widget> _participantContent(
    List<Map<String, dynamic>> confirmed,
    List<Map<String, dynamic>> waiting,
    String status, {
    bool readinessOnly = false,
  }) => [
    if (confirmed.isEmpty)
      const _InlineNotice(text: 'Belum ada peserta terkonfirmasi.'),
    for (final participant in confirmed) ...[
      if (!readinessOnly)
        _ParticipantTile(
          participant: participant,
          name: _name(participant),
          showMenu: !widget.readOnly && _role == 'ketua' && status == 'OPEN',
          busy: _busy,
          onSetLeader: () => _setLeader(participant),
          onToggleSweeper: () => _toggleSweeper(participant),
          onRemove:
              participant['user_id'] !=
                  Supabase.instance.client.auth.currentUser?.id
              ? () => _removeParticipant(participant)
              : null,
        ),
      ListTile(
        title: Text(readinessOnly ? _name(participant) : 'Kesiapan'),
        subtitle: Text(
          '${_readiness.approvedByUser[participant['user_id']] ?? 0}/${_readiness.requirements} disetujui',
        ),
        trailing: _role == 'panitia' && status == 'OPEN' && !widget.readOnly
            ? TextButton(
                onPressed: () =>
                    _openReviewReadiness(participant['user_id'].toString()),
                child: const Text('Tinjau'),
              )
            : Icon(
                _readiness.readyFor(participant['user_id'].toString())
                    ? Icons.check_circle_outline
                    : Icons.pending_outlined,
              ),
      ),
    ],
    if (_role == 'ketua' && status == 'OPEN' && waiting.isNotEmpty) ...[
      Text(
        'Waiting list (${waiting.length})',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      for (final participant in waiting)
        ListTile(
          title: Text(_name(participant)),
          trailing: TextButton(
            onPressed: _busy || widget.readOnly
                ? null
                : () => _approve(participant),
            child: const Text('Setujui'),
          ),
        ),
    ],
  ];
}

class _TouringHeaderCard extends StatelessWidget {
  const _TouringHeaderCard({
    required this.touring,
    required this.status,
    required this.confirmedCount,
  });

  final Map<String, dynamic> touring;
  final String status;
  final int confirmedCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    touring['nama_perjalanan']?.toString() ?? 'Touring',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                _StatusBadge(status: status),
              ],
            ),
            const SizedBox(height: 16),
            _DetailLine(
              icon: Icons.alt_route_outlined,
              text:
                  '${touring['titik_awal'] ?? '-'} → ${touring['titik_tujuan'] ?? '-'}',
            ),
            const SizedBox(height: 10),
            _DetailLine(
              icon: Icons.calendar_today_outlined,
              text: touring['tanggal']?.toString() ?? '-',
            ),
            if (status == 'CANCELLED') ...[
              const SizedBox(height: 10),
              Text(
                'Touring ini telah dibatalkan.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.error,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 22),
            Row(
              children: [
                Expanded(
                  child: _HeaderMetric(
                    icon: Icons.route_outlined,
                    value: _formatDistance(touring['total_jarak_meter']),
                    label: 'Jarak',
                  ),
                ),
                Expanded(
                  child: _HeaderMetric(
                    icon: Icons.schedule_outlined,
                    value: _formatDuration(touring['total_durasi_detik']),
                    label: 'Estimasi',
                  ),
                ),
                Expanded(
                  child: _HeaderMetric(
                    icon: Icons.groups_outlined,
                    value: '$confirmedCount/${touring['kuota_peserta'] ?? '-'}',
                    label: 'Kuota',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (background, foreground) = switch (status) {
      'OPEN' => (const Color(0xFFDDF7E8), const Color(0xFF177245)),
      'RUNNING' => (const Color(0xFFDCEEFF), const Color(0xFF155A96)),
      'CANCELLED' => (const Color(0xFFFFE3E7), const Color(0xFFB3263E)),
      _ => (const Color(0xFFE9ECEF), const Color(0xFF5F686E)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        touringStatusLabel(status),
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: foreground, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 19, color: Theme.of(context).colorScheme.primary),
      const SizedBox(width: 10),
      Expanded(
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      ),
    ],
  );
}

class _HeaderMetric extends StatelessWidget {
  const _HeaderMetric({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Icon(icon, size: 22, color: theme.colorScheme.primary),
        const SizedBox(height: 6),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _TouringActionCard extends StatelessWidget {
  const _TouringActionCard({
    required this.icon,
    required this.label,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    child: ListTile(
      onTap: onTap,
      leading: Badge.count(
        count: badgeCount,
        isLabelVisible: badgeCount > 0,
        backgroundColor: Theme.of(context).colorScheme.error,
        child: Icon(icon, color: Theme.of(context).colorScheme.primary),
      ),
      title: Text(
        label,
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
      trailing: const Icon(Icons.chevron_right),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
  );
}

class _ReadinessCard extends StatelessWidget {
  const _ReadinessCard({
    required this.approved,
    required this.total,
    required this.showChecklist,
    required this.onChecklist,
  });

  final int approved;
  final int total;
  final bool showChecklist;
  final VoidCallback onChecklist;

  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                total == 0 || approved >= total
                    ? Icons.verified_outlined
                    : Icons.pending_actions_outlined,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  total == 0
                      ? 'Tidak ada syarat tambahan'
                      : '$approved/$total disetujui',
                  style: Theme.of(context).textTheme.titleSmall
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (total > 0) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: total == 0 ? 1 : approved / total),
          ],
          if (showChecklist) ...[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onChecklist,
              icon: const Icon(Icons.checklist_outlined),
              label: const Text('Isi Checklist Kesiapan'),
            ),
          ],
        ],
      ),
    ),
  );
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 8),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Icon(
            Icons.info_outline,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    ),
  );
}

class _ParticipantTile extends StatelessWidget {
  const _ParticipantTile({
    required this.participant,
    required this.name,
    required this.showMenu,
    required this.busy,
    required this.onSetLeader,
    required this.onToggleSweeper,
    this.onRemove,
  });

  final Map<String, dynamic> participant;
  final String name;
  final bool showMenu;
  final bool busy;
  final VoidCallback onSetLeader;
  final VoidCallback onToggleSweeper;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: CircleAvatar(
      backgroundColor: Theme.of(context).colorScheme.primary
          .withValues(alpha: 0.12),
      foregroundColor: Theme.of(context).colorScheme.primary,
      child: const Icon(Icons.person_outline),
    ),
    title: Text(name),
    subtitle: Text(
      [
        if (participant['is_leader'] == true) 'Leader',
        if (participant['is_sweeper'] == true) 'Sweeper',
        if (participant['attendance'] == true) 'Hadir',
      ].join(' • '),
    ),
    trailing: showMenu
        ? PopupMenuButton<String>(
            enabled: !busy,
            tooltip: 'Atur peserta',
            onSelected: (value) {
              switch (value) {
                case 'leader':
                  onSetLeader();
                case 'sweeper':
                  onToggleSweeper();
                case 'remove':
                  onRemove?.call();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'leader',
                child: Text('Jadikan Leader'),
              ),
              PopupMenuItem(
                value: 'sweeper',
                child: Text(
                  participant['is_sweeper'] == true
                      ? 'Hapus Sweeper'
                      : 'Jadikan Sweeper',
                ),
              ),
              if (onRemove != null)
                const PopupMenuItem(
                  value: 'remove',
                  child: Text('Keluarkan dari touring'),
                ),
            ],
          )
        : null,
  );
}

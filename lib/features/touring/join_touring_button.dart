import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'touring_common.dart';

class JoinTouringButton extends StatefulWidget {
  const JoinTouringButton({
    super.key,
    required this.touringId,
    required this.groupId,
    required this.onJoined,
  });
  final String touringId;
  final String groupId;
  final VoidCallback onJoined;

  @override
  State<JoinTouringButton> createState() => _JoinTouringButtonState();
}

class _JoinTouringButtonState extends State<JoinTouringButton> {
  bool _loading = false;

  Future<void> _join() async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return;
    setState(() {
      _loading = true;
    });
    try {
      final role = await groupRole(widget.groupId);
      if (role == null) throw StateError('Bukan anggota grup');
      final touring = await client
          .from('tourings')
          .select('status, kuota_peserta')
          .eq('id', widget.touringId)
          .single();
      if (touring['status'] != 'OPEN') throw StateError('Touring tidak dibuka');
      final existing = await client
          .from('touring_participants')
          .select('id, status')
          .eq('touring_id', widget.touringId)
          .eq('user_id', userId)
          .maybeSingle();
      if (existing != null && existing['status'] != 'cancelled') {
        throw StateError('Sudah terdaftar');
      }
      final count = await confirmedCount(widget.touringId);
      final confirmed = count < (touring['kuota_peserta'] as num).toInt();
      await client.from('touring_participants').upsert({
        'touring_id': widget.touringId,
        'user_id': userId,
        'status': confirmed ? 'confirmed' : 'waiting_list',
        'is_leader': false,
        'is_sweeper': false,
        'attendance': false,
      }, onConflict: 'touring_id,user_id');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            confirmed
                ? 'Berhasil join'
                : 'Kuota penuh, kamu masuk waiting list',
          ),
        ),
      );
      widget.onJoined();
    } on PostgrestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.code == '23505'
                  ? 'Anda sudah terdaftar.'
                  : 'Gagal bergabung. Silakan coba lagi.',
            ),
          ),
        );
      }
    } on StateError catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e.message == 'Sudah terdaftar'
                  ? 'Anda sudah terdaftar.'
                  : e.message == 'Bukan anggota grup'
                  ? 'Anda belum menjadi anggota grup.'
                  : 'Touring sudah tidak dibuka.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gagal bergabung. Silakan coba lagi.')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: _loading ? null : _join,
    child: _loading
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Text('Join Touring'),
  );
}

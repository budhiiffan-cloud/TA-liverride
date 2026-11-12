import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/touring/create_touring_page.dart';
import 'package:liverride/features/touring/touring_common.dart';
import 'package:liverride/features/touring/touring_detail_page.dart';
import 'package:liverride/features/touring/touring_list_page.dart';

import 'edit_group_page.dart';
import 'delete_group_dialog.dart';
import 'manage_roles_page.dart';

class GroupDetailPage extends StatefulWidget {
  const GroupDetailPage({super.key, required this.groupId});
  final String groupId;

  @override
  State<GroupDetailPage> createState() => _GroupDetailPageState();
}

class _GroupDetailPageState extends State<GroupDetailPage> {
  _GroupDetail? _detail;
  bool _loading = true;
  bool _loadFailed = false;
  String? _loadError;
  String? _updatingId;
  bool _leaving = false;
  bool _deleting = false;
  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
      _loadError = null;
    });
    try {
      final detail = await _load();
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loadError = e.toString();
        _loading = false;
      });
    }
  }

  Future<_GroupDetail> _load() async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) throw StateError('Sesi berakhir');
    debugPrint('Memuat detail grup dan kode undangan: ${widget.groupId}');
    final ownMembership = await client
        .from('group_members')
        .select('role, status')
        .eq('group_id', widget.groupId)
        .eq('user_id', userId)
        .maybeSingle()
        .timeout(const Duration(seconds: 15));
    if (ownMembership == null || ownMembership['status'] != 'approved') {
      throw StateError('Tidak memiliki akses');
    }
    final canSeeCode =
        ownMembership['role'] == 'ketua' || ownMembership['role'] == 'panitia';
    debugPrint('Mengambil kode undangan. canSeeCode=$canSeeCode');
    final group = await client
        .from('groups')
        .select(
          canSeeCode
              ? 'nama_grup, deskripsi, is_private, kode_undangan, '
                    'foto_banner_url, foto_avatar_url'
              : 'nama_grup, deskripsi, is_private, '
                    'foto_banner_url, foto_avatar_url',
        )
        .eq('id', widget.groupId)
        .single()
        .timeout(const Duration(seconds: 15));
    final invitationCode = group['kode_undangan']?.toString();
    debugPrint(
      canSeeCode
          ? 'Kode undangan selesai dimuat: $invitationCode'
          : 'Detail grup selesai dimuat tanpa kode undangan.',
    );
    if (canSeeCode && !_isValidCode(invitationCode)) {
      throw StateError('Kode undangan grup kosong atau tidak valid');
    }
    final rows = await client
        .from('group_members')
        .select(
          'id, user_id, role, status, profiles!group_members_user_id_fkey(nama, foto_profil_url)',
        )
        .eq('group_id', widget.groupId)
        .timeout(const Duration(seconds: 15));
    final tourings = await client
        .from('tourings')
        .select(
          'id, nama_perjalanan, titik_awal, titik_tujuan, tanggal, status',
        )
        .eq('group_id', widget.groupId)
        .order('tanggal', ascending: false)
        .timeout(const Duration(seconds: 15));
    return _GroupDetail(
      group: group,
      role: ownMembership['role'] as String,
      members: rows,
      tourings: tourings,
    );
  }

  Future<void> _createTouring() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CreateTouringPage(groupId: widget.groupId),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _openTouring(String touringId) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            TouringDetailPage(touringId: touringId, groupId: widget.groupId),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _openEditGroup() async {
    final detail = _detail;
    if (detail == null) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            EditGroupPage(groupId: widget.groupId, initialGroup: detail.group),
      ),
    );
    if (changed == true && mounted) await _reload();
  }

  Future<void> _kickMember(Map<String, dynamic> member) async {
    final detail = _detail;
    final currentUserId = Supabase.instance.client.auth.currentUser?.id;
    final memberId = member['id']?.toString();
    final memberUserId = member['user_id']?.toString();
    if (detail?.role != 'ketua' ||
        currentUserId == null ||
        memberId == null ||
        memberUserId == currentUserId ||
        member['role'] == 'ketua') {
      return;
    }
    final name = _memberName(member);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Keluarkan Anggota?'),
        content: Text('Keluarkan $name dari grup ini?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Keluarkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _updatingId = memberId);
    try {
      final deleted = await Supabase.instance.client
          .from('group_members')
          .delete()
          .eq('id', memberId)
          .eq('group_id', widget.groupId)
          .neq('role', 'ketua')
          .select('id');
      if (deleted.isEmpty) throw StateError('Anggota tidak dapat dikeluarkan');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$name berhasil dikeluarkan dari grup.')),
      );
      await _reload();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal mengeluarkan anggota. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  Future<void> _decide(String memberId, String status) async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;
    setState(() => _updatingId = memberId);
    try {
      final updated = await Supabase.instance.client
          .from('group_members')
          .update({
            'status': status,
            'approved_by': userId,
            'approved_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('id', memberId)
          .eq('group_id', widget.groupId)
          .eq('status', 'pending')
          .select('id, user_id');
      if (updated.isEmpty) throw StateError('Tidak ada baris yang diperbarui');
      if (status == 'approved') {
        final groupName =
            _detail?.group['nama_grup']?.toString() ?? 'grup Liverride';
        try {
          await Supabase.instance.client.from('notifications').insert({
            'user_id': updated.first['user_id'],
            'tipe': 'approval',
            'judul': 'Permintaan Bergabung Disetujui',
            'isi': 'Kamu telah diterima di grup $groupName',
            'related_id': widget.groupId,
          });
        } catch (_) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'Anggota disetujui, tetapi notifikasi gagal dikirim.',
                ),
              ),
            );
          }
        }
      }
      if (mounted) _reload();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal memproses permintaan. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Kode undangan disalin.')));
    }
  }

  bool _isValidCode(String? code) =>
      code != null && RegExp(r'^[A-Z0-9]{6}$').hasMatch(code);

  String _generateInvitationCode() {
    const characters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final random = Random.secure();
    return List.generate(
      6,
      (_) => characters[random.nextInt(characters.length)],
    ).join();
  }

  Future<void> _regenerateInvitationCode() async {
    final detail = _detail;
    if (detail == null ||
        (detail.role != 'ketua' && detail.role != 'panitia')) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Buat Ulang Kode Undangan?'),
        content: const Text(
          'Kode undangan lama akan tidak berlaku lagi. Anggota yang mau join harus pakai kode baru. Lanjutkan?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Lanjutkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      String? newCode;
      for (var attempt = 0; attempt < 5; attempt++) {
        final candidate = _generateInvitationCode();
        try {
          final updated = await Supabase.instance.client
              .from('groups')
              .update({'kode_undangan': candidate})
              .eq('id', widget.groupId)
              .select('id');
          if (updated.isEmpty) throw StateError('Akses ditolak');
          newCode = candidate;
          break;
        } on PostgrestException catch (error) {
          if (error.code != '23505' || attempt == 4) rethrow;
        }
      }
      if (!_isValidCode(newCode)) throw StateError('Kode gagal dibuat');
      await _reload();
      if (!mounted) return;
      await _showQrCode(newCode!);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal membuat ulang kode. Silakan coba lagi.'),
          ),
        );
      }
    }
  }

  Future<void> _showQrCode(String code) async {
    if (!_isValidCode(code)) {
      debugPrint('QR tidak dibuka karena kode undangan tidak valid: "$code"');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Kode undangan kosong atau tidak valid.'),
          ),
        );
      }
      return;
    }
    debugPrint('Membuka QR Code untuk kode undangan: $code');
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('QR Code Grup'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(16),
              child: SizedBox.square(
                dimension: 220,
                child: QrImageView(
                  key: ValueKey(code),
                  data: code,
                  size: 220,
                  backgroundColor: Colors.white,
                  errorStateBuilder: (context, error) {
                    debugPrint('QR gagal dirender di Detail Grup: $error');
                    return const Center(
                      child: Text(
                        'QR Code gagal dibuat.\nSilakan gunakan kode teks.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.red),
                      ),
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            SelectableText(code, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () => _copyCode(code),
            icon: const Icon(Icons.copy),
            label: const Text('Salin Kode'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Future<void> _openManageRoles() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ManageRolesPage(groupId: widget.groupId),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _leaveGroup() async {
    final detail = _detail;
    if (detail == null || _leaving) return;
    if (detail.role == 'ketua') {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Tidak Dapat Keluar'),
          content: const Text(
            'Kamu adalah Ketua grup ini. Alihkan kepemimpinan ke anggota lain dulu lewat Kelola Role sebelum keluar.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Mengerti'),
            ),
          ],
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Keluar dari Grup?'),
        content: const Text('Yakin ingin keluar dari grup ini?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Keluar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _leaving = true);
    try {
      final userId = Supabase.instance.client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final deleted = await Supabase.instance.client
          .from('group_members')
          .delete()
          .eq('group_id', widget.groupId)
          .eq('user_id', userId)
          .neq('role', 'ketua')
          .select('id');
      if (deleted.isEmpty) throw StateError('Keanggotaan tidak ditemukan');
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal keluar dari grup. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _leaving = false);
    }
  }

  Future<void> _deleteGroup() async {
    final detail = _detail;
    if (_deleting || detail?.role != 'ketua') return;
    setState(() => _deleting = true);
    try {
      if (detail!.tourings.any((touring) => touring['status'] == 'RUNNING')) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Grup tidak dapat dihapus saat ada touring berlangsung.',
            ),
          ),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => DeleteGroupDialog(
          groupName: detail.group['nama_grup']?.toString() ?? 'Grup',
        ),
      );
      if (confirmed != true || !mounted) return;
      // The server rechecks membership and locks touring rows before deleting.
      final deleted = await Supabase.instance.client.rpc(
        'delete_touring_group',
        params: {'p_group_id': widget.groupId},
      );
      if (deleted != true) throw StateError('Grup belum dihapus');
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Grup berhasil dihapus.')));
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final message =
          error is PostgrestException && error.message == 'ACTIVE_TOURING'
          ? 'Grup tidak dapat dihapus saat ada touring berlangsung.'
          : error is PostgrestException && error.code == '42501'
          ? 'Hanya Ketua grup yang dapat menghapus grup.'
          : 'Grup belum berhasil dihapus. Periksa koneksi dan akses Anda lalu coba lagi.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _handleMenuAction(String action) {
    final detail = _detail;
    if (detail == null) return;
    if (action == 'qr') {
      _showQrCode(detail.group['kode_undangan']?.toString() ?? '');
    } else if (action == 'edit') {
      _openEditGroup();
    } else if (action == 'regenerate_code') {
      _regenerateInvitationCode();
    } else if (action == 'roles') {
      _openManageRoles();
    } else if (action == 'delete') {
      _deleteGroup();
    } else if (action == 'leave') {
      _leaveGroup();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        _detail?.group['nama_grup']?.toString() ?? 'Detail Grup',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      actions: [
        if (_detail != null)
          PopupMenuButton<String>(
            tooltip: 'Menu grup',
            icon: const Icon(Icons.more_vert),
            onSelected: _handleMenuAction,
            itemBuilder: (_) => [
              if (_detail!.role == 'ketua' || _detail!.role == 'panitia')
                const PopupMenuItem(
                  value: 'edit',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.edit_outlined),
                    title: Text('Edit Grup'),
                  ),
                ),
              if (_detail!.role == 'ketua' || _detail!.role == 'panitia')
                const PopupMenuItem(
                  value: 'regenerate_code',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.refresh_outlined),
                    title: Text('Buat Ulang Kode Undangan'),
                  ),
                ),
              if (_detail!.role == 'ketua' || _detail!.role == 'panitia')
                const PopupMenuItem(
                  value: 'qr',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.qr_code_outlined),
                    title: Text('Tampilkan QR'),
                  ),
                ),
              if (_detail!.role == 'ketua')
                const PopupMenuItem(
                  value: 'roles',
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.manage_accounts_outlined),
                    title: Text('Kelola Role'),
                  ),
                ),
              if (_detail!.role == 'ketua')
                PopupMenuItem(
                  value: 'delete',
                  enabled: !_deleting,
                  child: const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.delete_outline),
                    title: Text('Hapus Grup'),
                  ),
                ),
              if (_detail!.role != 'ketua')
                PopupMenuItem(
                  value: 'leave',
                  enabled: !_leaving,
                  child: const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.logout_outlined),
                    title: Text('Keluar dari Grup'),
                  ),
                ),
            ],
          ),
      ],
    ),
    floatingActionButton: _detail?.role == 'ketua'
        ? FloatingActionButton.extended(
            onPressed: _createTouring,
            icon: const Icon(Icons.add),
            label: const Text('Touring'),
          )
        : null,
    body: Builder(
      builder: (context) {
        if (_loading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (_loadFailed || _detail == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Gagal memuat detail grup. Silakan coba lagi.'),
                if (_loadError != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Text(_loadError!, textAlign: TextAlign.center),
                  ),
                TextButton(onPressed: _reload, child: const Text('Coba lagi')),
              ],
            ),
          );
        }
        final detail = _detail!;
        final approved = detail.members
            .where((member) => member['status'] == 'approved')
            .toList();
        final pending = detail.members
            .where((member) => member['status'] == 'pending')
            .toList();
        final canSeeCode = detail.role == 'ketua' || detail.role == 'panitia';
        return RefreshIndicator(
          onRefresh: _reload,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
                  child: Column(
                    children: [
                      _GroupHeaderCard(
                        group: detail.group,
                        memberCount: approved.length,
                        showInvitationCode: canSeeCode,
                        onCopyCode: _copyCode,
                      ),
                      const SizedBox(height: 20),
                      _GroupTabs(
                        selectedIndex: _selectedTab,
                        onChanged: (index) =>
                            setState(() => _selectedTab = index),
                      ),
                    ],
                  ),
                ),
              ),
              if (_selectedTab == 0)
                _MembersSliver(
                  approved: approved,
                  pending: detail.role == 'ketua' ? pending : const [],
                  updatingId: _updatingId,
                  memberName: _memberName,
                  roleLabel: _roleLabel,
                  onDecision: _decide,
                  canKick: detail.role == 'ketua',
                  currentUserId: Supabase.instance.client.auth.currentUser?.id,
                  onKick: _kickMember,
                )
              else
                _TouringsSliver(
                  tourings: detail.tourings,
                  onOpen: _openTouring,
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 96)),
            ],
          ),
        );
      },
    ),
  );

  // ignore: unused_element
  Widget _buildLegacy(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Detail Grup')),
    body: Builder(
      builder: (context) {
        if (_loading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (_loadFailed || _detail == null) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Gagal memuat detail grup. Silakan coba lagi.'),
                if (_loadError != null)
                  Text(_loadError!, textAlign: TextAlign.center),
                TextButton(onPressed: _reload, child: const Text('Coba lagi')),
              ],
            ),
          );
        }
        final detail = _detail!;
        final approved = detail.members
            .where((m) => m['status'] == 'approved')
            .toList();
        final pending = detail.members
            .where((m) => m['status'] == 'pending')
            .toList();
        final canSeeCode = detail.role == 'ketua' || detail.role == 'panitia';
        final code = detail.group['kode_undangan']?.toString() ?? '';
        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                detail.group['nama_grup']?.toString() ?? 'Grup tanpa nama',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              Text(
                detail.group['deskripsi']?.toString().isNotEmpty == true
                    ? detail.group['deskripsi'].toString()
                    : 'Belum ada deskripsi.',
              ),
              if (canSeeCode) ...[
                const SizedBox(height: 16),
                ListTile(
                  title: const Text('Kode Undangan'),
                  subtitle: SelectableText(code),
                  trailing: Wrap(
                    children: [
                      IconButton(
                        tooltip: 'Tampilkan QR',
                        icon: const Icon(Icons.qr_code),
                        onPressed: () => _showQrCode(code),
                      ),
                      IconButton(
                        tooltip: 'Salin kode',
                        icon: const Icon(Icons.copy),
                        onPressed: () => _copyCode(code),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => TouringListPage(groupId: widget.groupId),
                  ),
                ),
                icon: const Icon(Icons.route),
                label: const Text('Lihat Touring'),
              ),
              if (detail.role == 'ketua')
                OutlinedButton.icon(
                  onPressed: _openManageRoles,
                  icon: const Icon(Icons.manage_accounts_outlined),
                  label: const Text('Kelola Role'),
                ),
              const SizedBox(height: 24),
              Text(
                'Anggota (${approved.length})',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              for (final member in approved)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(_memberName(member)),
                  subtitle: Text(_roleLabel(member['role']?.toString())),
                ),
              if (detail.role == 'ketua' && pending.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  'Menunggu Persetujuan (${pending.length})',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                for (final member in pending)
                  ListTile(
                    title: Text(_memberName(member)),
                    subtitle: const Text('Permintaan bergabung'),
                    trailing: _updatingId == member['id']
                        ? const CircularProgressIndicator()
                        : Wrap(
                            spacing: 4,
                            children: [
                              IconButton(
                                tooltip: 'Setuju',
                                icon: const Icon(Icons.check),
                                onPressed: () => _decide(
                                  member['id'].toString(),
                                  'approved',
                                ),
                              ),
                              IconButton(
                                tooltip: 'Tolak',
                                icon: const Icon(Icons.close),
                                onPressed: () => _decide(
                                  member['id'].toString(),
                                  'rejected',
                                ),
                              ),
                            ],
                          ),
                  ),
              ],
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: _leaving ? null : _leaveGroup,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                icon: _leaving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.exit_to_app),
                label: Text(_leaving ? 'Sedang keluar...' : 'Keluar dari Grup'),
              ),
            ],
          ),
        );
      },
    ),
  );

  String _memberName(Map<String, dynamic> member) {
    final profile = member['profiles'];
    if (profile is Map<String, dynamic>) {
      final name = profile['nama']?.toString();
      if (name != null && name.isNotEmpty) return name;
    }
    return 'Anggota';
  }

  String _roleLabel(String? role) => switch (role) {
    'ketua' => 'Ketua',
    'panitia' => 'Panitia',
    _ => 'Anggota',
  };
}

class _GroupDetail {
  const _GroupDetail({
    required this.group,
    required this.role,
    required this.members,
    required this.tourings,
  });
  final Map<String, dynamic> group;
  final String role;
  final List<Map<String, dynamic>> members;
  final List<Map<String, dynamic>> tourings;
}

class _GroupHeaderCard extends StatelessWidget {
  const _GroupHeaderCard({
    required this.group,
    required this.memberCount,
    required this.showInvitationCode,
    required this.onCopyCode,
  });

  final Map<String, dynamic> group;
  final int memberCount;
  final bool showInvitationCode;
  final ValueChanged<String> onCopyCode;

  static const _gradients = <List<Color>>[
    [Color(0xFF0D1B2A), Color(0xFF1B6374)],
    [Color(0xFF183A37), Color(0xFF2E6F65)],
    [Color(0xFF312E52), Color(0xFF56518A)],
    [Color(0xFF3D2C2E), Color(0xFF855E61)],
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final name = group['nama_grup']?.toString() ?? 'Grup tanpa nama';
    final description = group['deskripsi']?.toString().trim() ?? '';
    final code = group['kode_undangan']?.toString() ?? '';
    final bannerUrl = group['foto_banner_url']?.toString().trim() ?? '';
    final avatarUrl = group['foto_avatar_url']?.toString().trim() ?? '';
    final initial = name.trim().isEmpty
        ? 'G'
        : name.trim().substring(0, 1).toUpperCase();
    final colorIndex =
        name.codeUnits.fold<int>(0, (sum, value) => sum + value) %
        _gradients.length;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 160,
            child: Stack(
              children: [
                Positioned.fill(
                  bottom: 28,
                  child: bannerUrl.isEmpty
                      ? _DetailBannerFallback(gradient: _gradients[colorIndex])
                      : Image.network(
                          bannerUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _DetailBannerFallback(
                            gradient: _gradients[colorIndex],
                          ),
                        ),
                ),
                Positioned(
                  left: 20,
                  bottom: 0,
                  child: CircleAvatar(
                    radius: 31,
                    backgroundColor: colors.surface,
                    child: avatarUrl.isEmpty
                        ? CircleAvatar(
                            radius: 27,
                            backgroundColor: colors.primary,
                            foregroundColor: colors.onPrimary,
                            child: Text(initial),
                          )
                        : ClipOval(
                            child: Image.network(
                              avatarUrl,
                              width: 54,
                              height: 54,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => CircleAvatar(
                                radius: 27,
                                backgroundColor: colors.primary,
                                foregroundColor: colors.onPrimary,
                                child: Text(initial),
                              ),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(
                  description.isEmpty ? 'Belum ada deskripsi.' : description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.people_outline,
                          size: 18,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 6),
                        Text('$memberCount anggota'),
                      ],
                    ),
                    if (group['is_private'] == true)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_outline, size: 15),
                            SizedBox(width: 4),
                            Text('Privat'),
                          ],
                        ),
                      ),
                  ],
                ),
                if (showInvitationCode) ...[
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Kode Undangan',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              SelectableText(
                                code,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 2,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Salin kode',
                          onPressed: () => onCopyCode(code),
                          icon: const Icon(Icons.copy_outlined),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailBannerFallback extends StatelessWidget {
  const _DetailBannerFallback({required this.gradient});

  final List<Color> gradient;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: gradient,
      ),
    ),
    child: Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.only(right: 24),
        child: Icon(
          Icons.landscape_outlined,
          size: 82,
          color: Colors.white.withValues(alpha: 0.34),
        ),
      ),
    ),
  );
}

class _GroupTabs extends StatelessWidget {
  const _GroupTabs({required this.selectedIndex, required this.onChanged});

  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (var index = 0; index < 2; index++)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () => onChanged(index),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: selectedIndex == index
                        ? colors.primary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    index == 0 ? 'Anggota' : 'Touring',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: selectedIndex == index
                          ? colors.onPrimary
                          : colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _MembersSliver extends StatelessWidget {
  const _MembersSliver({
    required this.approved,
    required this.pending,
    required this.updatingId,
    required this.memberName,
    required this.roleLabel,
    required this.onDecision,
    required this.canKick,
    required this.currentUserId,
    required this.onKick,
  });

  final List<Map<String, dynamic>> approved;
  final List<Map<String, dynamic>> pending;
  final String? updatingId;
  final String Function(Map<String, dynamic>) memberName;
  final String Function(String?) roleLabel;
  final Future<void> Function(String, String) onDecision;
  final bool canKick;
  final String? currentUserId;
  final Future<void> Function(Map<String, dynamic>) onKick;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: SliverList(
      delegate: SliverChildListDelegate([
        if (pending.isNotEmpty) ...[
          Text(
            'Menunggu Persetujuan (${pending.length})',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Card(
            margin: EdgeInsets.zero,
            child: Column(
              children: [
                for (final member in pending)
                  _PendingMemberTile(
                    member: member,
                    name: memberName(member),
                    busy: updatingId == member['id'].toString(),
                    onDecision: onDecision,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 22),
        ],
        Text(
          'Anggota (${approved.length})',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 10),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (var index = 0; index < approved.length; index++) ...[
                _MemberTile(
                  member: approved[index],
                  name: memberName(approved[index]),
                  role: roleLabel(approved[index]['role']?.toString()),
                  busy: updatingId == approved[index]['id']?.toString(),
                  onKick:
                      canKick &&
                          approved[index]['role'] != 'ketua' &&
                          approved[index]['user_id']?.toString() !=
                              currentUserId
                      ? () => onKick(approved[index])
                      : null,
                ),
                if (index != approved.length - 1)
                  const Divider(height: 1, indent: 68),
              ],
            ],
          ),
        ),
      ]),
    ),
  );
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({
    required this.member,
    required this.name,
    required this.role,
    required this.busy,
    this.onKick,
  });

  final Map<String, dynamic> member;
  final String name;
  final String role;
  final bool busy;
  final VoidCallback? onKick;

  @override
  Widget build(BuildContext context) {
    final profile = member['profiles'];
    final photoUrl = profile is Map
        ? profile['foto_profil_url']?.toString()
        : null;
    final initial = name.isEmpty ? 'A' : name.substring(0, 1).toUpperCase();
    final (background, foreground) = switch (role) {
      'Ketua' => (
        Theme.of(context).colorScheme.primary,
        Theme.of(context).colorScheme.onPrimary,
      ),
      'Panitia' => (const Color(0xFFFFE4C2), const Color(0xFF9A5400)),
      _ => (
        Theme.of(context).colorScheme.surfaceContainerHighest,
        Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    };
    return ListTile(
      leading: CircleAvatar(
        backgroundImage: photoUrl == null || photoUrl.isEmpty
            ? null
            : NetworkImage(photoUrl),
        child: photoUrl == null || photoUrl.isEmpty ? Text(initial) : null,
      ),
      title: Text(name),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              role,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: foreground, fontWeight: FontWeight.w700),
            ),
          ),
          if (onKick != null) ...[
            const SizedBox(width: 4),
            busy
                ? const SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    tooltip: 'Keluarkan',
                    onPressed: onKick,
                    color: Theme.of(context).colorScheme.error,
                    icon: const Icon(Icons.person_remove_outlined),
                  ),
          ],
        ],
      ),
    );
  }
}

class _PendingMemberTile extends StatelessWidget {
  const _PendingMemberTile({
    required this.member,
    required this.name,
    required this.busy,
    required this.onDecision,
  });

  final Map<String, dynamic> member;
  final String name;
  final bool busy;
  final Future<void> Function(String, String) onDecision;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const CircleAvatar(child: Icon(Icons.person_outline)),
    title: Text(name),
    subtitle: const Text('Permintaan bergabung'),
    trailing: busy
        ? const SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Wrap(
            spacing: 2,
            children: [
              IconButton(
                tooltip: 'Setuju',
                color: const Color(0xFF2E8B57),
                onPressed: () =>
                    onDecision(member['id'].toString(), 'approved'),
                icon: const Icon(Icons.check_circle_outline),
              ),
              IconButton(
                tooltip: 'Tolak',
                color: Theme.of(context).colorScheme.error,
                onPressed: () =>
                    onDecision(member['id'].toString(), 'rejected'),
                icon: const Icon(Icons.cancel_outlined),
              ),
            ],
          ),
  );
}

class _TouringsSliver extends StatelessWidget {
  const _TouringsSliver({required this.tourings, required this.onOpen});

  final List<Map<String, dynamic>> tourings;
  final Future<void> Function(String) onOpen;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    sliver: tourings.isEmpty
        ? const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: Text('Belum ada touring di grup ini.')),
            ),
          )
        : SliverList.separated(
            itemCount: tourings.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final touring = tourings[index];
              final status = touring['status']?.toString() ?? 'OPEN';
              return Card(
                margin: EdgeInsets.zero,
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => onOpen(touring['id'].toString()),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(
                            Icons.route_outlined,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                touring['nama_perjalanan']?.toString() ??
                                    'Touring',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${touring['titik_awal'] ?? '-'} → ${touring['titik_tujuan'] ?? '-'}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                              Text(
                                touring['tanggal']?.toString() ?? '-',
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                        TouringStatusBadge(status: status),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
  );
}

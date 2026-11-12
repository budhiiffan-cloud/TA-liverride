import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ManageRolesPage extends StatefulWidget {
  const ManageRolesPage({super.key, required this.groupId});

  final String groupId;

  @override
  State<ManageRolesPage> createState() => _ManageRolesPageState();
}

class _ManageRolesPageState extends State<ManageRolesPage> {
  List<Map<String, dynamic>> _members = [];
  bool _loading = true;
  String? _error;
  String? _updatingId;

  SupabaseClient get _client => Supabase.instance.client;
  String? get _currentUserId => _client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _ensureChairAccess() async {
    final userId = _currentUserId;
    if (userId == null) throw StateError('Sesi berakhir');
    final membership = await _client
        .from('group_members')
        .select('id')
        .eq('group_id', widget.groupId)
        .eq('user_id', userId)
        .eq('role', 'ketua')
        .eq('status', 'approved')
        .maybeSingle();
    if (membership == null) throw StateError('Bukan Ketua');
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      await _ensureChairAccess();
      final rows = await _client
          .from('group_members')
          .select(
            'id, group_id, user_id, role, status, profiles!group_members_user_id_fkey(nama, foto_profil_url)',
          )
          .eq('group_id', widget.groupId)
          .eq('status', 'approved')
          .order('joined_at');
      if (!mounted) return;
      setState(() {
        _members = List<Map<String, dynamic>>.from(rows);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Daftar role tidak dapat dimuat. Akses ini hanya untuk Ketua.';
      });
    }
  }

  Future<void> _requestRoleChange(
    Map<String, dynamic> member,
    String newRole,
  ) async {
    final oldRole = member['role']?.toString() ?? 'anggota';
    if (newRole == oldRole || _updatingId != null) return;
    final name = _memberName(member);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Ubah role anggota?'),
        content: Text('Ubah role $name menjadi ${_roleLabel(newRole)}?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Ubah Role'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final memberId = member['id'].toString();
    setState(() => _updatingId = memberId);
    try {
      await _ensureChairAccess();
      final currentUserId = _currentUserId!;
      final targetUserId = member['user_id'].toString();
      if (targetUserId == currentUserId &&
          oldRole == 'ketua' &&
          newRole != 'ketua') {
        final otherChairs = await _client
            .from('group_members')
            .select('id')
            .eq('group_id', widget.groupId)
            .eq('role', 'ketua')
            .eq('status', 'approved')
            .neq('user_id', currentUserId);
        if (otherChairs.isEmpty) {
          throw const _LastChairException();
        }
      }

      final updated = await _client
          .from('group_members')
          .update({'role': newRole})
          .eq('id', member['id'])
          .eq('group_id', widget.groupId)
          .eq('status', 'approved')
          .select('id');
      if (updated.isEmpty) throw StateError('Tidak ada data yang diperbarui');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Role $name berhasil diubah menjadi ${_roleLabel(newRole)}.',
          ),
        ),
      );

      if (targetUserId == currentUserId && newRole != 'ketua') {
        Navigator.of(context).pop(true);
        return;
      }
      await _load();
    } on _LastChairException {
      _message('Grup harus punya minimal 1 Ketua');
    } catch (_) {
      _message('Role gagal diubah. Periksa koneksi lalu coba lagi.');
    } finally {
      if (mounted) setState(() => _updatingId = null);
    }
  }

  String _memberName(Map<String, dynamic> member) {
    final profile = member['profiles'];
    if (profile is Map && profile['nama'] != null) {
      final name = profile['nama'].toString().trim();
      if (name.isNotEmpty) return name;
    }
    return 'Anggota';
  }

  String _roleLabel(String role) => switch (role) {
    'ketua' => 'Ketua',
    'panitia' => 'Panitia',
    _ => 'Anggota',
  };

  Color _roleColor(BuildContext context, String role) => switch (role) {
    'ketua' => Theme.of(context).colorScheme.primary,
    'panitia' => Colors.orange,
    _ => Theme.of(context).colorScheme.outline,
  };

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Kelola Role Anggota')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(_error!, textAlign: TextAlign.center),
                  ),
                  TextButton(onPressed: _load, child: const Text('Coba lagi')),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _members.length,
                itemBuilder: (context, index) {
                  final member = _members[index];
                  final id = member['id'].toString();
                  final role = member['role']?.toString() ?? 'anggota';
                  final isCurrentUser = member['user_id'] == _currentUserId;
                  final color = _roleColor(context, role);
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        child: Text(
                          _memberName(member).characters.first.toUpperCase(),
                        ),
                      ),
                      title: Text(
                        '${_memberName(member)}${isCurrentUser ? ' (Anda)' : ''}',
                      ),
                      subtitle: Align(
                        alignment: Alignment.centerLeft,
                        child: Chip(
                          label: Text(_roleLabel(role)),
                          backgroundColor: color.withValues(alpha: 0.15),
                          side: BorderSide(color: color),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      trailing: isCurrentUser
                          ? const Text('Akun Anda')
                          : _updatingId == id
                          ? const SizedBox.square(
                              dimension: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : DropdownButton<String>(
                              value: role,
                              underline: const SizedBox.shrink(),
                              onChanged: _updatingId != null
                                  ? null
                                  : (value) {
                                      if (value != null) {
                                        _requestRoleChange(member, value);
                                      }
                                    },
                              items: const [
                                DropdownMenuItem(
                                  value: 'ketua',
                                  child: Text('Ketua'),
                                ),
                                DropdownMenuItem(
                                  value: 'panitia',
                                  child: Text('Panitia'),
                                ),
                                DropdownMenuItem(
                                  value: 'anggota',
                                  child: Text('Anggota'),
                                ),
                              ],
                            ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

class _LastChairException implements Exception {
  const _LastChairException();
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/groups/group_detail_page.dart';
import 'package:liverride/features/touring/touring_detail_page.dart';

class NotificationListPage extends StatefulWidget {
  const NotificationListPage({super.key});

  @override
  State<NotificationListPage> createState() => _NotificationListPageState();
}

class _NotificationListPageState extends State<NotificationListPage> {
  final SupabaseClient _client = Supabase.instance.client;
  List<Map<String, dynamic>> _notifications = const [];
  RealtimeChannel? _channel;
  bool _loading = true;
  String? _error;
  final Set<String> _opening = {};
  bool _deletingRead = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Sesi berakhir. Silakan masuk kembali.';
        });
      }
      return;
    }
    await _removeChannel();
    _channel = _client
        .channel('notifications_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (_) => unawaited(_load(showLoading: false)),
        )
        .subscribe();
    await _load();
  }

  Future<void> _load({bool showLoading = true}) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    if (showLoading && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final rows = await _client
          .from('notifications')
          .select('id, tipe, judul, isi, related_id, is_read, created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _notifications = List<Map<String, dynamic>>.from(rows);
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Gagal memuat notifikasi. Silakan coba lagi.';
      });
    }
  }

  Future<void> _openNotification(Map<String, dynamic> notification) async {
    final id = notification['id'].toString();
    if (_opening.contains(id)) return;
    setState(() => _opening.add(id));
    try {
      if (notification['is_read'] != true) {
        await _client
            .from('notifications')
            .update({'is_read': true})
            .eq('id', id)
            .eq('user_id', _client.auth.currentUser!.id);
        if (mounted) {
          setState(() => notification['is_read'] = true);
        }
      }
      final relatedId = notification['related_id']?.toString();
      if (relatedId == null || !mounted) return;
      final page = await _relatedPage(
        notification['tipe']?.toString(),
        relatedId,
      );
      if (!mounted || page == null) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Notifikasi tidak dapat dibuka. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _opening.remove(id));
    }
  }

  Future<bool> _confirmDelete(Map<String, dynamic> notification) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus Notifikasi?'),
        content: const Text('Notifikasi ini akan dihapus secara permanen.'),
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
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;
    final id = notification['id']?.toString();
    final userId = _client.auth.currentUser?.id;
    if (id == null || userId == null) return false;
    try {
      await _client
          .from('notifications')
          .delete()
          .eq('id', id)
          .eq('user_id', userId);
      if (mounted) {
        setState(() => _notifications = _notifications
            .where((item) => item['id']?.toString() != id)
            .toList());
      }
      // Item sudah dihapus dari state; false mencegah Dismissible mencoba
      // menghapus item yang mungkin juga sudah hilang lewat event Realtime.
      return false;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Notifikasi gagal dihapus. Silakan coba lagi.'),
          ),
        );
      }
      return false;
    }
  }

  Future<void> _deleteAllRead() async {
    if (_deletingRead || !_notifications.any((item) => item['is_read'] == true)) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus Notifikasi yang Sudah Dibaca?'),
        content: const Text(
          'Semua notifikasi yang sudah dibaca akan dihapus permanen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Hapus Semua'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    setState(() => _deletingRead = true);
    try {
      await _client
          .from('notifications')
          .delete()
          .eq('user_id', userId)
          .eq('is_read', true);
      if (!mounted) return;
      setState(() => _notifications = _notifications
          .where((item) => item['is_read'] != true)
          .toList());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Notifikasi yang sudah dibaca berhasil dihapus.'),
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal menghapus notifikasi. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _deletingRead = false);
    }
  }

  Future<Widget?> _relatedPage(String? type, String relatedId) async {
    if (type == 'invite_grup') return GroupDetailPage(groupId: relatedId);
    if (type == 'invite_touring' || type == 'status_touring' || type == 'sos') {
      return _touringPage(relatedId);
    }
    if (type == 'approval') {
      final touring = await _client
          .from('tourings')
          .select('id, group_id')
          .eq('id', relatedId)
          .maybeSingle();
      if (touring != null) {
        return TouringDetailPage(
          touringId: relatedId,
          groupId: touring['group_id'].toString(),
        );
      }
      return GroupDetailPage(groupId: relatedId);
    }
    return null;
  }

  Future<Widget?> _touringPage(String touringId) async {
    final touring = await _client
        .from('tourings')
        .select('group_id')
        .eq('id', touringId)
        .maybeSingle();
    if (touring == null) return null;
    return TouringDetailPage(
      touringId: touringId,
      groupId: touring['group_id'].toString(),
    );
  }

  Future<void> _removeChannel() async {
    final channel = _channel;
    _channel = null;
    if (channel != null) await _client.removeChannel(channel);
  }

  @override
  void dispose() {
    final channel = _channel;
    if (channel != null) unawaited(_client.removeChannel(channel));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifikasi'),
        actions: [
          IconButton(
            tooltip: 'Hapus Semua yang Sudah Dibaca',
            onPressed: _deletingRead ||
                    !_notifications.any((item) => item['is_read'] == true)
                ? null
                : _deleteAllRead,
            icon: _deletingRead
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.cleaning_services_outlined),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!, textAlign: TextAlign.center),
                  TextButton(
                    onPressed: _initialize,
                    child: const Text('Coba lagi'),
                  ),
                ],
              ),
            )
          : _notifications.isEmpty
          ? const Center(child: Text('Tidak ada notifikasi'))
          : RefreshIndicator(
              onRefresh: () => _load(showLoading: false),
              child: ListView.separated(
                itemCount: _notifications.length,
                padding: const EdgeInsets.all(16),
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final notification = _notifications[index];
                  final unread = notification['is_read'] != true;
                  final date = DateTime.tryParse(
                    notification['created_at']?.toString() ?? '',
                  );
                  return Dismissible(
                    key: ValueKey(notification['id']),
                    direction: DismissDirection.endToStart,
                    confirmDismiss: (_) => _confirmDelete(notification),
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.error,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.delete_outline, color: Colors.white),
                    ),
                    child: Card(
                      margin: EdgeInsets.zero,
                      color: unread
                          ? Theme.of(context).colorScheme.primaryContainer
                                .withValues(alpha: 0.35)
                          : Theme.of(context).colorScheme.surface,
                      child: ListTile(
                      leading: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Icon(_iconFor(notification['tipe']?.toString())),
                          if (unread)
                            Positioned(
                              right: -2,
                              top: -2,
                              child: Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  color: Theme.of(context).colorScheme.error,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                        ],
                      ),
                      title: Text(
                        notification['judul']?.toString() ?? 'Notifikasi',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(
                              fontWeight: unread
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                            ),
                      ),
                      subtitle: Text(
                        '${notification['isi']?.toString() ?? ''}\n${_formatDate(date)}',
                      ),
                      isThreeLine: true,
                      trailing: _opening.contains(notification['id'].toString())
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right),
                        onTap: () => _openNotification(notification),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

IconData _iconFor(String? type) => switch (type) {
  'sos' => Icons.emergency_outlined,
  'approval' => Icons.check_circle_outline,
  'status_touring' => Icons.route_outlined,
  'invite_grup' => Icons.group_add_outlined,
  'invite_touring' => Icons.directions_bike_outlined,
  _ => Icons.info_outline,
};

String _formatDate(DateTime? date) {
  if (date == null) return '-';
  final local = date.toLocal();
  return '${local.day.toString().padLeft(2, '0')}/'
      '${local.month.toString().padLeft(2, '0')}/${local.year} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

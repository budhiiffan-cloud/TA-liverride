import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/core/theme/app_theme.dart';
import 'package:liverride/features/groups/group_list_page.dart';
import 'package:liverride/features/history_stats/riwayat_touring_page.dart';
import 'package:liverride/features/history_stats/statistik_page.dart';
import 'package:liverride/features/notifications/notification_list_page.dart';

import 'settings_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _unreadCount = 0;
  String _userName = 'Rider';
  RealtimeChannel? _notificationChannel;

  @override
  void initState() {
    super.initState();
    unawaited(_initializeNotifications());
    unawaited(_loadProfile());
  }

  Future<void> _loadProfile() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    try {
      final profile = await Supabase.instance.client
          .from('profiles')
          .select('nama')
          .eq('id', user.id)
          .maybeSingle();
      final profileName = profile?['nama']?.toString().trim();
      final metadataName = user.userMetadata?['nama']?.toString().trim();
      final name = profileName?.isNotEmpty == true
          ? profileName!
          : metadataName?.isNotEmpty == true
          ? metadataName!
          : 'Rider';
      if (mounted) setState(() => _userName = name);
    } catch (_) {
      // Sapaan tetap memakai nama fallback jika profil belum dapat dimuat.
    }
  }

  Future<void> _initializeNotifications() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;
    _notificationChannel = Supabase.instance.client
        .channel('home_notifications_$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (_) => unawaited(_loadUnreadCount()),
        )
        .subscribe();
    await _loadUnreadCount();
  }

  Future<void> _loadUnreadCount() async {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) return;
    try {
      final rows = await Supabase.instance.client
          .from('notifications')
          .select('id')
          .eq('user_id', userId)
          .eq('is_read', false);
      if (mounted) setState(() => _unreadCount = rows.length);
    } catch (_) {
      // Badge dicoba kembali ketika ada event Realtime berikutnya.
    }
  }

  Future<void> _openNotifications() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const NotificationListPage()));
    if (mounted) await _loadUnreadCount();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const SettingsPage()));
    if (mounted) await _loadProfile();
  }

  void _openPage(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('LiveRide'),
        actions: [
          IconButton(
            tooltip: 'Notifikasi',
            onPressed: _openNotifications,
            icon: Badge.count(
              count: _unreadCount,
              isLabelVisible: _unreadCount > 0,
              child: const Icon(Icons.notifications_outlined),
            ),
          ),
          IconButton(
            tooltip: 'Pengaturan',
            onPressed: _openSettings,
            icon: const Icon(Icons.settings_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Halo, $_userName! 👋',
                style: theme.textTheme.headlineMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'Siap untuk petualangan baru hari ini?',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 24),
              _HeroBanner(onOpenGroups: () => _openPage(const GroupListPage())),
              const SizedBox(height: 28),
              Text('Menu Cepat', style: theme.textTheme.titleLarge),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final columnCount = constraints.maxWidth < 280 ? 1 : 2;
                  return GridView.count(
                    crossAxisCount: columnCount,
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    mainAxisExtent: 190,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      _QuickMenuCard(
                        icon: Icons.groups_outlined,
                        title: 'Grup Touring',
                        subtitle: 'Temukan dan gabung dengan komunitas',
                        onTap: () => _openPage(const GroupListPage()),
                      ),
                      _QuickMenuCard(
                        icon: Icons.list_alt_outlined,
                        title: 'Riwayat',
                        subtitle: 'Lihat perjalanan yang pernah diikuti',
                        onTap: () => _openPage(const RiwayatTouringPage()),
                      ),
                      _QuickMenuCard(
                        icon: Icons.bar_chart_outlined,
                        title: 'Statistik',
                        subtitle: 'Pantau jarak, waktu dan pencapaian',
                        onTap: () => _openPage(const StatistikPage()),
                      ),
                      _QuickMenuCard(
                        icon: Icons.two_wheeler_outlined,
                        title: 'Akun & Kendaraan',
                        subtitle: 'Kelola profil dan kendaraan kamu',
                        onTap: _openSettings,
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    final channel = _notificationChannel;
    if (channel != null) {
      unawaited(Supabase.instance.client.removeChannel(channel));
    }
    super.dispose();
  }
}

class _HeroBanner extends StatelessWidget {
  const _HeroBanner({required this.onOpenGroups});

  final VoidCallback onOpenGroups;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTheme.heroNavy, AppTheme.heroNavyLight],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppTheme.heroNavy.withValues(alpha: 0.24),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Jalan bareng,\nlebih seru.',
            style: Theme.of(context).textTheme.headlineMedium
                ?.copyWith(color: Colors.white, height: 1.2),
          ),
          const SizedBox(height: 12),
          Text(
            'Temukan grup touring, jelajahi rute baru, dan tetap terhubung '
            'dengan rider lainnya.',
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: const Color(0xFFD7E2E7), height: 1.55),
          ),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: onOpenGroups,
            child: const Text('Lihat Grup Touring  →'),
          ),
        ],
      ),
    );
  }
}

class _QuickMenuCard extends StatelessWidget {
  const _QuickMenuCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Icon(icon, color: colors.primary, size: 25),
              ),
              const Spacer(),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 5),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

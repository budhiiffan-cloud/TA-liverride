import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'create_group_page.dart';
import 'group_detail_page.dart';
import 'join_group_page.dart';

class GroupListPage extends StatefulWidget {
  const GroupListPage({super.key});

  @override
  State<GroupListPage> createState() => _GroupListPageState();
}

class _GroupListPageState extends State<GroupListPage> {
  List<_GroupItem> _groups = [];
  bool _loading = true;
  bool _loadFailed = false;
  bool _isSearching = false;
  String _searchQuery = '';
  _GroupFilter _selectedFilter = _GroupFilter.all;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final groups = await _loadGroups();
      if (!mounted) return;
      setState(() {
        _groups = groups;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
    }
  }

  Future<List<_GroupItem>> _loadGroups() async {
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) return [];
    final rows = await client
        .from('group_members')
        .select(
          'group_id, status, '
          'groups(id, nama_grup, deskripsi, foto_banner_url, foto_avatar_url)',
        )
        .eq('user_id', userId)
        .inFilter('status', ['approved', 'pending']);
    final items = <_GroupItem>[];
    for (final row in rows) {
      final group = row['groups'];
      if (group is! Map<String, dynamic>) continue;
      final groupId = group['id']?.toString();
      if (groupId == null) continue;
      final members = await client
          .from('group_members')
          .select('id')
          .eq('group_id', groupId)
          .eq('status', 'approved');
      items.add(
        _GroupItem(
          id: groupId,
          name: group['nama_grup']?.toString() ?? 'Grup tanpa nama',
          description: group['deskripsi']?.toString().trim() ?? '',
          status: row['status']?.toString() ?? 'pending',
          memberCount: members.length,
          bannerUrl: group['foto_banner_url']?.toString(),
          avatarUrl: group['foto_avatar_url']?.toString(),
        ),
      );
    }
    return items;
  }

  Future<void> _openPage(Widget page) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted) _refresh();
  }

  void _showActions() {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('Buat Grup'),
              onTap: () {
                Navigator.pop(sheetContext);
                _openPage(const CreateGroupPage());
              },
            ),
            ListTile(
              leading: const Icon(Icons.group_add_outlined),
              title: const Text('Join Grup'),
              onTap: () {
                Navigator.pop(sheetContext);
                _openPage(const JoinGroupPage());
              },
            ),
          ],
        ),
      ),
    );
  }

  List<_GroupItem> get _visibleGroups {
    final query = _searchQuery.trim().toLowerCase();
    final groups = _groups
        .where(
          (group) => query.isEmpty || group.name.toLowerCase().contains(query),
        )
        .toList();
    if (_selectedFilter == _GroupFilter.popular) {
      groups.sort((a, b) => b.memberCount.compareTo(a.memberCount));
    }
    // Lokasi grup belum terstruktur, jadi filter daerah mempertahankan semua.
    return groups;
  }

  void _toggleSearch() {
    setState(() {
      _isSearching = !_isSearching;
      if (!_isSearching) {
        _searchController.clear();
        _searchQuery = '';
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: _isSearching
          ? TextField(
              controller: _searchController,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: 'Cari nama grup...',
                border: InputBorder.none,
              ),
              onChanged: (value) => setState(() => _searchQuery = value),
            )
          : const Text('Grup Touring'),
      actions: [
        IconButton(
          tooltip: _isSearching ? 'Tutup pencarian' : 'Cari grup',
          onPressed: _toggleSearch,
          icon: Icon(_isSearching ? Icons.close : Icons.search_outlined),
        ),
        const SizedBox(width: 8),
      ],
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _showActions,
      icon: const Icon(Icons.add),
      label: const Text('Grup'),
    ),
    body: Builder(
      builder: (context) {
        if (_loading) {
          return const Center(child: CircularProgressIndicator());
        }
        if (_loadFailed) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Gagal memuat grup. Silakan coba lagi.'),
                TextButton(onPressed: _refresh, child: const Text('Coba lagi')),
              ],
            ),
          );
        }
        final items = _visibleGroups;
        return RefreshIndicator(
          onRefresh: _refresh,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Komunitasmu',
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Temukan dan gabung dengan grup touring dari berbagai daerah.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: _GroupFilter.values
                              .map(
                                (filter) => Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text(filter.label),
                                    selected: _selectedFilter == filter,
                                    selectedColor: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                    backgroundColor: Colors.transparent,
                                    side: BorderSide(
                                      color: _selectedFilter == filter
                                          ? Theme.of(context)
                                                .colorScheme
                                                .primary
                                          : Theme.of(context)
                                                .colorScheme
                                                .outlineVariant,
                                    ),
                                    labelStyle: TextStyle(
                                      color: _selectedFilter == filter
                                          ? Theme.of(context)
                                                .colorScheme
                                                .onPrimary
                                          : Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                      fontWeight: _selectedFilter == filter
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                    ),
                                    onSelected: (_) => setState(
                                      () => _selectedFilter = filter,
                                    ),
                                    showCheckmark: false,
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _searchQuery.isEmpty
                            ? 'Belum ada grup. Buat atau join grup untuk mulai touring.'
                            : 'Grup dengan nama tersebut tidak ditemukan.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 96),
                  sliver: SliverList.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 18),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return _GroupCard(
                        item: item,
                        onTap: item.status == 'approved'
                            ? () => _openPage(GroupDetailPage(groupId: item.id))
                            : null,
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

enum _GroupFilter { all, local, popular }

extension on _GroupFilter {
  String get label => switch (this) {
    _GroupFilter.all => 'Semua',
    _GroupFilter.local => 'Daerah Saya',
    _GroupFilter.popular => 'Populer',
  };
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.item, required this.onTap});

  final _GroupItem item;
  final VoidCallback? onTap;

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
    final colorIndex =
        item.name.codeUnits.fold<int>(0, (sum, value) => sum + value) %
        _gradients.length;
    final initial = item.name.trim().isEmpty
        ? 'G'
        : item.name.trim().substring(0, 1).toUpperCase();

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                _GroupBanner(
                  imageUrl: item.bannerUrl,
                  gradient: _gradients[colorIndex],
                ),
                Positioned(
                  left: 20,
                  bottom: -25,
                  child: CircleAvatar(
                    radius: 27,
                    backgroundColor: colors.surface,
                    child: _GroupAvatar(
                      imageUrl: item.avatarUrl,
                      initial: initial,
                    ),
                  ),
                ),
                if (item.status == 'pending')
                  Positioned(
                    right: 14,
                    bottom: 12,
                    child: _Tag(
                      label: 'Menunggu persetujuan',
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.black.withValues(alpha: 0.35),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 36, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(item.name, style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.people_outline,
                        size: 17,
                        color: colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${item.memberCount} anggota',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    item.description.isEmpty
                        ? 'Komunitas rider untuk berbagi perjalanan dan pengalaman touring.'
                        : item.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const _Tag(label: 'Touring'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, this.foregroundColor, this.backgroundColor});

  final String label;
  final Color? foregroundColor;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: backgroundColor ?? colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foregroundColor ?? colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _GroupBanner extends StatelessWidget {
  const _GroupBanner({required this.imageUrl, required this.gradient});

  final String? imageUrl;
  final List<Color> gradient;

  Widget _fallback() => Container(
    height: 116,
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: gradient,
      ),
    ),
    child: Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Icon(
          Icons.landscape_outlined,
          color: Colors.white.withValues(alpha: 0.38),
          size: 68,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final url = imageUrl?.trim() ?? '';
    if (url.isEmpty) return _fallback();
    return SizedBox(
      height: 116,
      width: double.infinity,
      child: Image.network(
        url,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallback(),
      ),
    );
  }
}

class _GroupAvatar extends StatelessWidget {
  const _GroupAvatar({required this.imageUrl, required this.initial});

  final String? imageUrl;
  final String initial;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fallback = CircleAvatar(
      radius: 23,
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
      child: Text(initial),
    );
    final url = imageUrl?.trim() ?? '';
    if (url.isEmpty) return fallback;
    return ClipOval(
      child: Image.network(
        url,
        width: 46,
        height: 46,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}

class _GroupItem {
  const _GroupItem({
    required this.id,
    required this.name,
    required this.description,
    required this.status,
    required this.memberCount,
    required this.bannerUrl,
    required this.avatarUrl,
  });

  final String id;
  final String name;
  final String description;
  final String status;
  final int memberCount;
  final String? bannerUrl;
  final String? avatarUrl;
}

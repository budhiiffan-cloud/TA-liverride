import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'create_touring_page.dart';
import 'touring_common.dart';
import 'touring_detail_page.dart';

class TouringListPage extends StatefulWidget {
  const TouringListPage({super.key, required this.groupId});
  final String groupId;

  @override
  State<TouringListPage> createState() => _TouringListPageState();
}

class _TouringListPageState extends State<TouringListPage> {
  bool _loading = true;
  bool _failed = false;
  String? _role;
  List<Map<String, dynamic>> _rows = [];
  final TextEditingController _searchController = TextEditingController();
  bool _showSearch = false;
  String _query = '';
  String? _statusFilter;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _filteredRows {
    final query = _query.trim().toLowerCase();
    return _rows.where((row) {
      final name = row['nama_perjalanan']?.toString().toLowerCase() ?? '';
      final status = row['status']?.toString();
      return (query.isEmpty || name.contains(query)) &&
          (_statusFilter == null || status == _statusFilter);
    }).toList();
  }

  void _toggleSearch() {
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) {
        _searchController.clear();
        _query = '';
      }
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final role = await groupRole(widget.groupId);
      if (role == null) throw StateError('Bukan anggota');
      final rows = await Supabase.instance.client
          .from('tourings')
          .select('id, nama_perjalanan, tanggal, status')
          .eq('group_id', widget.groupId)
          .order('tanggal', ascending: false);
      if (!mounted) return;
      setState(() {
        _role = role;
        _rows = rows;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _create() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CreateTouringPage(groupId: widget.groupId),
      ),
    );
    if (mounted) _refresh();
  }

  Future<void> _open(String id) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            TouringDetailPage(touringId: id, groupId: widget.groupId),
      ),
    );
    if (mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final filteredRows = _filteredRows;
    return Scaffold(
      appBar: AppBar(
        title: _showSearch
            ? TextField(
                controller: _searchController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Cari nama perjalanan...',
                  border: InputBorder.none,
                ),
                onChanged: (value) => setState(() => _query = value),
              )
            : const Text('Touring'),
        actions: [
          IconButton(
            tooltip: _showSearch ? 'Tutup pencarian' : 'Cari touring',
            onPressed: _toggleSearch,
            icon: Icon(_showSearch ? Icons.close : Icons.search),
          ),
        ],
      ),
      floatingActionButton: _role == 'ketua'
          ? FloatingActionButton.extended(
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: const Text('Buat Touring'),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _failed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Gagal memuat touring. Silakan coba lagi.'),
                  TextButton(
                    onPressed: _refresh,
                    child: const Text('Coba lagi'),
                  ),
                ],
              ),
            )
          : Column(
              children: [
                SizedBox(
                  height: 58,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    children: [
                      _statusChip('Semua', null),
                      _statusChip('Dibuka', 'OPEN'),
                      _statusChip('Berjalan', 'RUNNING'),
                      _statusChip('Selesai', 'COMPLETED'),
                      _statusChip('Dibatalkan', 'CANCELLED'),
                    ],
                  ),
                ),
                Expanded(
                  child: filteredRows.isEmpty
                      ? RefreshIndicator(
                          onRefresh: _refresh,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [
                              SizedBox(
                                height:
                                    MediaQuery.sizeOf(context).height * 0.25,
                              ),
                              Center(
                                child: Text(
                                  _rows.isEmpty
                                      ? 'Belum ada touring di grup ini.'
                                      : 'Touring tidak ditemukan.',
                                ),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          onRefresh: _refresh,
                          child: ListView.builder(
                            itemCount: filteredRows.length,
                            itemBuilder: (context, index) {
                              final row = filteredRows[index];
                              final status =
                                  row['status']?.toString() ?? 'OPEN';
                              return ListTile(
                                title: Text(
                                  row['nama_perjalanan']?.toString() ??
                                      'Touring',
                                ),
                                subtitle: Text(
                                  row['tanggal']?.toString() ?? '-',
                                ),
                                trailing: TouringStatusBadge(status: status),
                                onTap: () => _open(row['id'].toString()),
                              );
                            },
                          ),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _statusChip(String label, String? status) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: FilterChip(
      label: Text(label),
      selected: _statusFilter == status,
      onSelected: (_) => setState(() => _statusFilter = status),
    ),
  );
}

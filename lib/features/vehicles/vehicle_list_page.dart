import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'vehicle_form_page.dart';

class VehicleListPage extends StatefulWidget {
  const VehicleListPage({super.key});

  @override
  State<VehicleListPage> createState() => _VehicleListPageState();
}

class _VehicleListPageState extends State<VehicleListPage> {
  List<Map<String, dynamic>> _vehicles = const [];
  bool _loading = true;
  String? _error;
  final Set<String> _deleting = {};

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _loadVehicles();
  }

  Future<void> _loadVehicles({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final rows = await _client
          .from('vehicles')
          .select('id, merk, model, tahun, plat_nomor, foto_url, created_at')
          .eq('user_id', userId)
          .order('created_at', ascending: false);
      if (!mounted) return;
      setState(() {
        _vehicles = List<Map<String, dynamic>>.from(rows);
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Gagal memuat kendaraan. Silakan coba lagi.';
      });
    }
  }

  Future<void> _openForm({String? vehicleId}) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => VehicleFormPage(vehicleId: vehicleId)),
    );
    if (changed == true && mounted) await _loadVehicles();
  }

  Future<void> _delete(Map<String, dynamic> vehicle) async {
    final id = vehicle['id'].toString();
    if (_deleting.contains(id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hapus Kendaraan?'),
        content: Text(
          'Kendaraan ${_vehicleName(vehicle)} akan dihapus permanen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            // Warna error dipertahankan untuk aksi destruktif.
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting.add(id));
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final deleted = await _client
          .from('vehicles')
          .delete()
          .eq('id', id)
          .eq('user_id', userId)
          .select('id');
      if (deleted.isEmpty) throw StateError('Kendaraan tidak ditemukan');
      if (!mounted) return;
      setState(
        () => _vehicles.removeWhere((item) => item['id'].toString() == id),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kendaraan berhasil dihapus.')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Gagal menghapus kendaraan. Silakan coba lagi.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _deleting.remove(id));
    }
  }

  String _vehicleName(Map<String, dynamic> vehicle) {
    final brand = vehicle['merk']?.toString().trim() ?? '';
    final model = vehicle['model']?.toString().trim() ?? '';
    return [brand, model].where((value) => value.isNotEmpty).join(' ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Kelola Kendaraan')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(),
        icon: const Icon(Icons.add),
        label: const Text('Tambah'),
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
                    onPressed: _loadVehicles,
                    child: const Text('Coba lagi'),
                  ),
                ],
              ),
            )
          : _vehicles.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Belum ada kendaraan, tambahkan sekarang',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: () => _loadVehicles(showLoading: false),
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                itemCount: _vehicles.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final vehicle = _vehicles[index];
                  final id = vehicle['id'].toString();
                  final year = vehicle['tahun']?.toString();
                  final plate = vehicle['plat_nomor']?.toString() ?? '-';
                  return Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.two_wheeler_outlined),
                      ),
                      title: Text(_vehicleName(vehicle)),
                      subtitle: Text(
                        '${year == null || year.isEmpty ? 'Tahun -' : 'Tahun $year'} • $plate',
                      ),
                      onTap: _deleting.contains(id)
                          ? null
                          : () => _openForm(vehicleId: id),
                      trailing: _deleting.contains(id)
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : IconButton(
                              tooltip: 'Hapus kendaraan',
                              icon: const Icon(Icons.delete_outline),
                              onPressed: () => _delete(vehicle),
                            ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

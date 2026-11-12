import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class VehicleFormPage extends StatefulWidget {
  const VehicleFormPage({super.key, this.vehicleId});

  final String? vehicleId;

  bool get isEditing => vehicleId != null;

  @override
  State<VehicleFormPage> createState() => _VehicleFormPageState();
}

class _VehicleFormPageState extends State<VehicleFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _brand = TextEditingController();
  final _model = TextEditingController();
  final _year = TextEditingController();
  final _plateNumber = TextEditingController();

  bool _loading = false;
  bool _saving = false;
  String? _error;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    if (widget.isEditing) _loadVehicle();
  }

  Future<void> _loadVehicle() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final vehicle = await _client
          .from('vehicles')
          .select('id, merk, model, tahun, plat_nomor')
          .eq('id', widget.vehicleId!)
          .eq('user_id', userId)
          .single();
      if (!mounted) return;
      _brand.text = vehicle['merk']?.toString() ?? '';
      _model.text = vehicle['model']?.toString() ?? '';
      _year.text = vehicle['tahun']?.toString() ?? '';
      _plateNumber.text = vehicle['plat_nomor']?.toString() ?? '';
      setState(() => _loading = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Gagal memuat data kendaraan. Silakan coba lagi.';
      });
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final yearText = _year.text.trim();
      final values = <String, dynamic>{
        'merk': _brand.text.trim(),
        'model': _model.text.trim(),
        'tahun': yearText.isEmpty ? null : int.parse(yearText),
        'plat_nomor': _plateNumber.text.trim().toUpperCase(),
      };

      if (widget.isEditing) {
        final updated = await _client
            .from('vehicles')
            .update(values)
            .eq('id', widget.vehicleId!)
            .eq('user_id', userId)
            .select('id');
        if (updated.isEmpty) throw StateError('Kendaraan tidak ditemukan');
      } else {
        await _client.from('vehicles').insert({
          ...values,
          'user_id': userId,
          'foto_url': null,
        });
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.isEditing
                ? 'Kendaraan berhasil diperbarui.'
                : 'Kendaraan berhasil ditambahkan.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = widget.isEditing
            ? 'Gagal memperbarui kendaraan. Silakan coba lagi.'
            : 'Gagal menambahkan kendaraan. Silakan coba lagi.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _brand.dispose();
    _model.dispose();
    _year.dispose();
    _plateNumber.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.isEditing ? 'Edit Kendaraan' : 'Tambah Kendaraan'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && widget.isEditing && _brand.text.isEmpty
          ? _LoadError(message: _error!, onRetry: _loadVehicle)
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextFormField(
                      controller: _brand,
                      decoration: const InputDecoration(labelText: 'Merk'),
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Merk wajib diisi.'
                          : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _model,
                      decoration: const InputDecoration(labelText: 'Model'),
                      textCapitalization: TextCapitalization.words,
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _year,
                      decoration: const InputDecoration(labelText: 'Tahun'),
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      textInputAction: TextInputAction.next,
                      validator: (value) {
                        final text = value?.trim() ?? '';
                        if (text.isEmpty) return null;
                        final year = int.tryParse(text);
                        if (year == null || year < 1900 || year > 2100) {
                          return 'Masukkan tahun yang valid.';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: _plateNumber,
                      decoration: const InputDecoration(
                        labelText: 'Plat Nomor',
                      ),
                      textCapitalization: TextCapitalization.characters,
                      onFieldSubmitted: (_) {
                        if (!_saving) _save();
                      },
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                          ? 'Plat nomor wajib diisi.'
                          : null,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _error!,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(_saving ? 'Menyimpan...' : 'Simpan'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: onRetry, child: const Text('Coba lagi')),
          ],
        ),
      ),
    );
  }
}

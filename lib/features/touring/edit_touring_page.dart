import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'touring_common.dart';

class EditTouringPage extends StatefulWidget {
  const EditTouringPage({
    super.key,
    required this.touringId,
    required this.initialTouring,
  });

  final String touringId;
  final Map<String, dynamic> initialTouring;

  @override
  State<EditTouringPage> createState() => _EditTouringPageState();
}

class _EditTouringPageState extends State<EditTouringPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _start;
  late final TextEditingController _destination;
  late final TextEditingController _quota;
  DateTime? _date;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final touring = widget.initialTouring;
    _name = TextEditingController(
      text: touring['nama_perjalanan']?.toString() ?? '',
    );
    _start = TextEditingController(
      text: touring['titik_awal']?.toString() ?? '',
    );
    _destination = TextEditingController(
      text: touring['titik_tujuan']?.toString() ?? '',
    );
    _quota = TextEditingController(
      text: touring['kuota_peserta']?.toString() ?? '',
    );
    _date = DateTime.tryParse(touring['tanggal']?.toString() ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _start.dispose();
    _destination.dispose();
    _quota.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final selected = await showDatePicker(
      context: context,
      initialDate: _date ?? today,
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 10),
    );
    if (mounted && selected != null) setState(() => _date = selected);
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_date == null) {
      setState(() => _error = 'Tanggal wajib dipilih.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final client = Supabase.instance.client;
      final participants = await client
          .from('touring_participants')
          .select('id')
          .eq('touring_id', widget.touringId)
          .eq('status', 'confirmed');
      final confirmedCount = participants.length;
      final quota = int.parse(_quota.text);
      if (quota < confirmedCount) {
        if (mounted) {
          setState(() {
            _error =
                'Kuota tidak boleh kurang dari jumlah peserta yang sudah bergabung: $confirmedCount orang';
          });
        }
        return;
      }
      final updated = await client
          .from('tourings')
          .update({
            'nama_perjalanan': _name.text.trim(),
            'titik_awal': _start.text.trim(),
            'titik_tujuan': _destination.text.trim(),
            'tanggal': touringDate(_date!),
            'kuota_peserta': quota,
          })
          .eq('id', widget.touringId)
          .eq('status', 'OPEN')
          .select('id');
      if (updated.isEmpty) throw StateError('Touring sudah tidak dapat diedit');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Informasi touring berhasil diperbarui.')),
      );
      Navigator.of(context).pop(true);
    } on FormatException {
      if (mounted) setState(() => _error = 'Kuota peserta tidak valid.');
    } catch (_) {
      if (mounted && _error == null) {
        setState(
          () => _error = 'Gagal memperbarui touring. Pastikan status masih OPEN lalu coba lagi.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit Touring')),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Nama Perjalanan',
                  ),
                  validator: _required('Nama perjalanan'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _start,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Titik Awal'),
                  validator: _required('Titik awal'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _destination,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Titik Tujuan'),
                  validator: _required('Titik tujuan'),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _saving ? null : _pickDate,
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(
                    _date == null ? 'Pilih Tanggal' : touringDate(_date!),
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _quota,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Kuota Peserta'),
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  validator: (value) => (int.tryParse(value ?? '') ?? 0) < 1
                      ? 'Kuota minimal 1 peserta.'
                      : null,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Simpan Perubahan'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  String? Function(String?) _required(String label) =>
      (value) =>
          value == null || value.trim().isEmpty ? '$label wajib diisi.' : null;
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/touring/touring_common.dart';

import 'checkpoint_ordering.dart';

class AddCheckpointFormPage extends StatefulWidget {
  const AddCheckpointFormPage({
    super.key,
    required this.touringId,
    required this.groupId,
    required this.latitude,
    required this.longitude,
    required this.initialOrder,
    required this.usedOrders,
    this.checkpoint,
    this.insertBeforeDestination = false,
  });

  final String touringId;
  final String groupId;
  final double latitude;
  final double longitude;
  final int initialOrder;
  final Set<int> usedOrders;
  final Map<String, dynamic>? checkpoint;
  final bool insertBeforeDestination;

  @override
  State<AddCheckpointFormPage> createState() => _AddCheckpointFormPageState();
}

class _AddCheckpointFormPageState extends State<AddCheckpointFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _order;
  late String _type;
  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.checkpoint != null;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(
      text: widget.checkpoint?['nama_titik']?.toString() ?? '',
    );
    _order = TextEditingController(
      text:
          widget.checkpoint?['urutan']?.toString() ??
          widget.initialOrder.toString(),
    );
    _type = widget.checkpoint?['tipe']?.toString() ?? 'waypoint';
  }

  @override
  void dispose() {
    _name.dispose();
    _order.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (await groupRole(widget.groupId) != 'ketua') {
        throw StateError('Akses ditolak');
      }
      final data = <String, dynamic>{
        'nama_titik': _name.text.trim(),
        'tipe': _type,
        'urutan': int.parse(_order.text),
      };
      final checkpoint = widget.checkpoint;
      if (checkpoint == null) {
        data['touring_id'] = widget.touringId;
        data['latitude'] = widget.latitude;
        data['longitude'] = widget.longitude;
        debugPrint('[CheckpointForm] Sebelum insert checkpoint: $data');
        if (widget.insertBeforeDestination) {
          await insertTouringStop(
            client: Supabase.instance.client,
            touringId: widget.touringId,
            groupId: widget.groupId,
            values: data,
          );
        } else {
          await Supabase.instance.client.from('checkpoints').insert(data);
        }
        debugPrint('[CheckpointForm] Insert checkpoint BERHASIL');
      } else {
        debugPrint(
          '[CheckpointForm] Sebelum update checkpoint '
          'id=${checkpoint['id']}: $data',
        );
        await Supabase.instance.client
            .from('checkpoints')
            .update(data)
            .eq('id', checkpoint['id'])
            .eq('touring_id', widget.touringId);
        debugPrint('[CheckpointForm] Update checkpoint BERHASIL');
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error, stackTrace) {
      debugPrint('[CheckpointForm] Gagal menyimpan checkpoint: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        setState(() => _error = 'Gagal menyimpan checkpoint: $error');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal menyimpan checkpoint: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: 'Batal',
        onPressed: _saving ? null : () => Navigator.of(context).pop(false),
        icon: const Icon(Icons.close),
      ),
      title: Text(_isEditing ? 'Edit Checkpoint' : 'Tambah Checkpoint'),
    ),
    body: SafeArea(
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  'Lokasi: ${widget.latitude.toStringAsFixed(6)}, '
                  '${widget.longitude.toStringAsFixed(6)}',
                ),
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _name,
                autofocus: !_isEditing,
                enabled: !_saving,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(labelText: 'Nama Titik'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Nama titik wajib diisi.'
                    : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Tipe'),
                items: [
                  const DropdownMenuItem(
                    value: 'waypoint',
                    child: Text('Titik Rute'),
                  ),
                  const DropdownMenuItem(
                    value: 'rest_area',
                    child: Text('Tempat Istirahat'),
                  ),
                  const DropdownMenuItem(
                    value: 'checkpoint',
                    child: Text('Checkpoint'),
                  ),
                  if (!widget.insertBeforeDestination)
                    const DropdownMenuItem(
                      value: 'tujuan',
                      child: Text('Tujuan'),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) {
                        if (value != null) setState(() => _type = value);
                      },
              ),
              const SizedBox(height: 16),
              if (widget.insertBeforeDestination)
                const Text(
                  'Checkpoint ini akan ditempatkan sebelum tujuan. Urutan diatur otomatis.',
                )
              else
                TextFormField(
                  controller: _order,
                  enabled: !_saving,
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Urutan'),
                  validator: (value) {
                    final number = int.tryParse(value ?? '') ?? 0;
                    if (number < 1) return 'Urutan minimal 1.';
                    final originalOrder = (widget.checkpoint?['urutan'] as num?)
                        ?.toInt();
                    if (number != originalOrder &&
                        widget.usedOrders.contains(number)) {
                      return 'Urutan sudah dipakai checkpoint lain.';
                    }
                    return null;
                  },
                  onFieldSubmitted: (_) => _save(),
                ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 28),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Simpan'),
              ),
              TextButton(
                onPressed: _saving
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Batal'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class DeleteCheckpointPage extends StatefulWidget {
  const DeleteCheckpointPage({
    super.key,
    required this.touringId,
    required this.groupId,
    required this.checkpoint,
  });

  final String touringId;
  final String groupId;
  final Map<String, dynamic> checkpoint;

  @override
  State<DeleteCheckpointPage> createState() => _DeleteCheckpointPageState();
}

class _DeleteCheckpointPageState extends State<DeleteCheckpointPage> {
  bool _deleting = false;
  String? _error;

  Future<void> _delete() async {
    if (_deleting) return;
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      if (await groupRole(widget.groupId) != 'ketua') {
        throw StateError('Akses ditolak');
      }
      await Supabase.instance.client
          .from('checkpoints')
          .delete()
          .eq('id', widget.checkpoint['id'])
          .eq('touring_id', widget.touringId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error, stackTrace) {
      debugPrint('[CheckpointForm] Gagal menghapus checkpoint: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        setState(() => _error = 'Gagal menghapus checkpoint: $error');
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      leading: IconButton(
        tooltip: 'Batal',
        onPressed: _deleting ? null : () => Navigator.of(context).pop(false),
        icon: const Icon(Icons.close),
      ),
      title: const Text('Hapus Checkpoint'),
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.delete_outline, size: 64),
            const SizedBox(height: 20),
            Text(
              'Hapus ${widget.checkpoint['nama_titik']} dari rute?',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            const Text(
              'Checkpoint yang dihapus tidak dapat dipulihkan.',
              textAlign: TextAlign.center,
            ),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const Spacer(),
            FilledButton(
              onPressed: _deleting ? null : _delete,
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              child: _deleting
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Hapus Checkpoint'),
            ),
            TextButton(
              onPressed: _deleting
                  ? null
                  : () => Navigator.of(context).pop(false),
              child: const Text('Batal'),
            ),
          ],
        ),
      ),
    ),
  );
}

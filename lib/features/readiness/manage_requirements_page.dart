import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/touring/touring_common.dart';

import 'readiness_templates.dart';

class ManageRequirementsPage extends StatefulWidget {
  const ManageRequirementsPage({
    super.key,
    required this.touringId,
    required this.groupId,
  });

  final String touringId;
  final String groupId;

  @override
  State<ManageRequirementsPage> createState() => _ManageRequirementsPageState();
}

class _ManageRequirementsPageState extends State<ManageRequirementsPage> {
  List<Map<String, dynamic>> _requirements = [];
  bool _loading = true;
  bool _busy = false;
  bool _dialogOpen = false;
  String? _error;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _ensureAccess() async {
    if (await groupRole(widget.groupId) != 'panitia') {
      throw StateError('Bukan Panitia');
    }
    final touring = await _client
        .from('tourings')
        .select('id, status')
        .eq('id', widget.touringId)
        .eq('group_id', widget.groupId)
        .single();
    if (touring['status'] != 'OPEN') {
      throw StateError('Persiapan sudah ditutup');
    }
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      await _ensureAccess();
      final rows = await _client
          .from('readiness_requirements')
          .select(
            'id, touring_id, nama_syarat, deskripsi, tipe, nilai_minimal, created_at',
          )
          .eq('touring_id', widget.touringId)
          .order('created_at');
      if (!mounted) return;
      setState(() {
        _requirements = List<Map<String, dynamic>>.from(rows);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Syarat kesiapan tidak dapat dimuat. Halaman ini hanya untuk Panitia.';
      });
    }
  }

  Future<void> _showForm([Map<String, dynamic>? requirement]) async {
    if (_dialogOpen || _busy) return;
    setState(() => _dialogOpen = true);
    Map<String, dynamic>? values;
    try {
      values = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _RequirementFormDialog(requirement: requirement),
      );
    } finally {
      if (mounted) {
        setState(() => _dialogOpen = false);
      }
    }
    if (values == null || !mounted) return;

    setState(() => _busy = true);
    try {
      await _ensureAccess();
      if (requirement == null) {
        await _client.from('readiness_requirements').insert({
          ...values,
          'touring_id': widget.touringId,
          'created_by': _client.auth.currentUser!.id,
        });
      } else {
        await _client
            .from('readiness_requirements')
            .update(values)
            .eq('id', requirement['id'])
            .eq('touring_id', widget.touringId);
      }
      await _load();
    } catch (_) {
      _message('Syarat gagal disimpan. Silakan coba lagi.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> requirement) async {
    if (_dialogOpen || _busy) return;
    setState(() => _dialogOpen = true);
    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Hapus syarat?'),
          content: Text('Syarat "${requirement['nama_syarat']}" akan dihapus.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Hapus'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _dialogOpen = false);
    }
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _ensureAccess();
      await _client
          .from('readiness_requirements')
          .delete()
          .eq('id', requirement['id'])
          .eq('touring_id', widget.touringId);
      await _load();
    } catch (_) {
      _message(
        'Syarat gagal dihapus. Hapus submission terkait terlebih dahulu bila diperlukan.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _templateAction(String action) async {
    if (_busy || _dialogOpen) return;
    setState(() => _dialogOpen = true);
    try {
      await _ensureAccess();
      final userId = _client.auth.currentUser!.id;
      if (action == 'save') {
        if (_requirements.isEmpty || !mounted) return;
        final name = await showDialog<String>(
          context: context,
          builder: (_) => const _TemplateNameDialog(),
        );
        if (name == null || !mounted) return;
        await ReadinessTemplates.save(userId, name, _requirements);
        _message('Template tersimpan untuk akun ini di perangkat ini.');
      } else {
        final templates = await ReadinessTemplates.load(userId);
        if (!mounted) return;
        if (templates.isEmpty) {
          _message(
            'Belum ada template. Buat syarat lalu simpan sebagai template.',
          );
          return;
        }
        final selected = await showModalBottomSheet<Map<String, dynamic>>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                const ListTile(
                  title: Text('Gunakan template kesiapan'),
                  subtitle: Text(
                    'Menambahkan syarat yang belum ada. Persetujuan peserta tetap diperiksa oleh Panitia.',
                  ),
                ),
                for (final template in templates)
                  ListTile(
                    title: Text(template['name'].toString()),
                    subtitle: Text(
                      '${(template['requirements'] as List).length} syarat',
                    ),
                    onTap: () => Navigator.pop(context, template),
                  ),
              ],
            ),
          ),
        );
        if (selected == null || !mounted) return;
        setState(() => _busy = true);
        await _ensureAccess();
        final names = _requirements
            .map((row) => row['nama_syarat'].toString().trim().toLowerCase())
            .toSet();
        final additions =
            ReadinessTemplates.values(selected['requirements'] as List)
                .where(
                  (row) => names.add(
                    row['nama_syarat'].toString().trim().toLowerCase(),
                  ),
                )
                .toList();
        if (additions.isNotEmpty) {
          await _client.from('readiness_requirements').insert([
            for (final row in additions)
              {...row, 'touring_id': widget.touringId, 'created_by': userId},
          ]);
        }
        await _load();
        _message(
          additions.isEmpty ? 'Semua syarat template sudah ada.' : 'Template diterapkan. Periksa kembali syarat sebelum berangkat.',
        );
      }
    } catch (_) {
      _message(
        'Template gagal diproses. Periksa akses Panitia dan status persiapan.',
      );
    } finally {
      if (mounted) {
        setState(() {
          _dialogOpen = false;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Syarat Kesiapan'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Template kesiapan',
            enabled: !_loading && !_busy && !_dialogOpen && _error == null,
            onSelected: _templateAction,
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'use',
                child: Text('Gunakan template'),
              ),
              PopupMenuItem(
                value: 'save',
                enabled: _requirements.isNotEmpty,
                child: const Text('Simpan sebagai template'),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: _error == null
          ? FloatingActionButton.extended(
              onPressed: _busy || _dialogOpen ? null : () => _showForm(),
              icon: const Icon(Icons.add),
              label: const Text('Tambah'),
            )
          : null,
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
          : _requirements.isEmpty
          ? const Center(child: Text('Belum ada syarat kesiapan.'))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
                itemCount: _requirements.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final requirement = _requirements[index];
                  final type = requirement['tipe'].toString();
                  return Card(
                    key: ValueKey(requirement['id']),
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      leading: Icon(
                        Icons.rule_outlined,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      title: Text(requirement['nama_syarat'].toString()),
                      subtitle: Text(
                        [
                          if (requirement['deskripsi'] != null)
                            requirement['deskripsi'].toString(),
                          if (type == 'nominal')
                            'Minimal: ${requirement['nilai_minimal']}',
                          'Tipe: ${type == 'boolean' ? 'Ya/Tidak' : type}',
                        ].join('\n'),
                      ),
                      trailing: PopupMenuButton<String>(
                        enabled: !_busy && !_dialogOpen,
                        onSelected: (value) => value == 'edit'
                            ? _showForm(requirement)
                            : _delete(requirement),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: Text('Edit')),
                          PopupMenuItem(value: 'delete', child: Text('Hapus')),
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

class _TemplateNameDialog extends StatefulWidget {
  const _TemplateNameDialog();
  @override
  State<_TemplateNameDialog> createState() => _TemplateNameDialogState();
}

class _TemplateNameDialogState extends State<_TemplateNameDialog> {
  final controller = TextEditingController();
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Simpan template'),
    content: TextField(
      controller: controller,
      autofocus: true,
      maxLength: 60,
      decoration: const InputDecoration(labelText: 'Nama template'),
      onChanged: (_) => setState(() {}),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Batal'),
      ),
      FilledButton(
        onPressed: controller.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, controller.text.trim()),
        child: const Text('Simpan'),
      ),
    ],
  );
}

class _RequirementFormDialog extends StatefulWidget {
  const _RequirementFormDialog({this.requirement});

  final Map<String, dynamic>? requirement;

  @override
  State<_RequirementFormDialog> createState() => _RequirementFormDialogState();
}

class _RequirementFormDialogState extends State<_RequirementFormDialog> {
  // Key dan controller dimiliki satu instance dialog dan tidak pernah dipakai
  // oleh dialog lain.
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _minimumController;
  late String _type;

  @override
  void initState() {
    super.initState();
    final requirement = widget.requirement;
    _nameController = TextEditingController(
      text: requirement?['nama_syarat']?.toString() ?? '',
    );
    _descriptionController = TextEditingController(
      text: requirement?['deskripsi']?.toString() ?? '',
    );
    _minimumController = TextEditingController(
      text: requirement?['nilai_minimal']?.toString() ?? '',
    );
    _type = requirement?['tipe']?.toString() ?? 'boolean';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _minimumController.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState?.validate() != true) return;
    final minimum = num.tryParse(_minimumController.text.trim());
    Navigator.of(context).pop({
      'nama_syarat': _nameController.text.trim(),
      'deskripsi': _descriptionController.text.trim().isEmpty
          ? null
          : _descriptionController.text.trim(),
      'tipe': _type,
      'nilai_minimal': _type == 'nominal' ? minimum : null,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.requirement == null ? 'Tambah Syarat' : 'Edit Syarat'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(labelText: 'Nama syarat'),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Nama syarat wajib diisi.'
                    : null,
              ),
              TextFormField(
                controller: _descriptionController,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Deskripsi (opsional)',
                ),
              ),
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Tipe isian'),
                items: const [
                  DropdownMenuItem(value: 'boolean', child: Text('Ya/Tidak')),
                  DropdownMenuItem(value: 'nominal', child: Text('Nominal')),
                  DropdownMenuItem(value: 'teks', child: Text('Teks')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _type = value);
                },
              ),
              if (_type == 'nominal')
                TextFormField(
                  controller: _minimumController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Nilai minimal',
                    hintText: 'Contoh: 200000',
                  ),
                  validator: (value) =>
                      num.tryParse(value?.trim() ?? '') == null
                      ? 'Nilai minimal harus berupa angka.'
                      : null,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Simpan')),
      ],
    );
  }
}

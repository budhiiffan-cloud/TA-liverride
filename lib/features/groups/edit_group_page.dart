import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'group_photo_service.dart';

class EditGroupPage extends StatefulWidget {
  const EditGroupPage({
    super.key,
    required this.groupId,
    required this.initialGroup,
  });

  final String groupId;
  final Map<String, dynamic> initialGroup;

  @override
  State<EditGroupPage> createState() => _EditGroupPageState();
}

class _EditGroupPageState extends State<EditGroupPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _description;
  late bool _isPrivate;
  bool _saving = false;
  String? _error;
  PickedGroupPhoto? _bannerPhoto;
  PickedGroupPhoto? _avatarPhoto;
  late String? _bannerUrl;
  late String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(
      text: widget.initialGroup['nama_grup']?.toString() ?? '',
    );
    _description = TextEditingController(
      text: widget.initialGroup['deskripsi']?.toString() ?? '',
    );
    _isPrivate = widget.initialGroup['is_private'] == true;
    _bannerUrl = widget.initialGroup['foto_banner_url']?.toString();
    _avatarUrl = widget.initialGroup['foto_avatar_url']?.toString();
  }

  String get _initial {
    final name = _name.text.trim();
    return name.isEmpty ? 'G' : name.substring(0, 1).toUpperCase();
  }

  Future<void> _pickPhoto(GroupPhotoKind kind) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Pilih dari Galeri'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Ambil dari Kamera'),
              onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final photo = await GroupPhotoService.pick(source: source, kind: kind);
      if (photo == null || !mounted) return;
      setState(() {
        if (kind == GroupPhotoKind.banner) {
          _bannerPhoto = photo;
        } else {
          _avatarPhoto = photo;
        }
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal memilih foto: $error')));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final values = <String, dynamic>{
        'nama_grup': _name.text.trim(),
        'deskripsi': _description.text.trim(),
        'is_private': _isPrivate,
      };
      if (_bannerPhoto case final banner?) {
        values['foto_banner_url'] = await GroupPhotoService.upload(
          groupId: widget.groupId,
          kind: GroupPhotoKind.banner,
          bytes: banner.bytes,
        );
      }
      if (_avatarPhoto case final avatar?) {
        values['foto_avatar_url'] = await GroupPhotoService.upload(
          groupId: widget.groupId,
          kind: GroupPhotoKind.avatar,
          bytes: avatar.bytes,
        );
      }
      final updated = await Supabase.instance.client
          .from('groups')
          .update(values)
          .eq('id', widget.groupId)
          .select('id');
      if (updated.isEmpty) {
        throw StateError('Grup tidak ditemukan atau akses ditolak');
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Informasi grup berhasil diperbarui.')),
      );
      Navigator.of(context).pop(true);
    } on AuthException {
      if (mounted) {
        setState(() => _error = 'Sesi berakhir. Silakan masuk kembali.');
      }
    } catch (error, stackTrace) {
      debugPrint('Gagal memperbarui grup/foto: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        setState(() => _error = 'Gagal memperbarui grup: $error');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Edit Grup')),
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
                Text(
                  'Foto Banner',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: _saving
                      ? null
                      : () => _pickPhoto(GroupPhotoKind.banner),
                  borderRadius: BorderRadius.circular(16),
                  child: Ink(
                    height: 150,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      gradient:
                          _bannerPhoto == null &&
                              (_bannerUrl == null || _bannerUrl!.isEmpty)
                          ? const LinearGradient(
                              colors: [Color(0xFF0D1B2A), Color(0xFF1B6374)],
                            )
                          : null,
                      image: _bannerPhoto != null
                          ? DecorationImage(
                              image: MemoryImage(_bannerPhoto!.bytes),
                              fit: BoxFit.cover,
                            )
                          : _bannerUrl != null && _bannerUrl!.isNotEmpty
                          ? DecorationImage(
                              image: NetworkImage(_bannerUrl!),
                              fit: BoxFit.cover,
                            )
                          : null,
                    ),
                    child: Center(
                      child: _PhotoEditLabel(
                        label:
                            _bannerPhoto == null &&
                                (_bannerUrl == null || _bannerUrl!.isEmpty)
                            ? 'Tambah Foto Banner'
                            : 'Ganti Foto Banner',
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Foto Avatar/Logo',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Column(
                    children: [
                      InkWell(
                        onTap: _saving
                            ? null
                            : () => _pickPhoto(GroupPhotoKind.avatar),
                        customBorder: const CircleBorder(),
                        child: CircleAvatar(
                          radius: 46,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .primary,
                          backgroundImage: _avatarPhoto != null
                              ? MemoryImage(_avatarPhoto!.bytes)
                              : _avatarUrl != null && _avatarUrl!.isNotEmpty
                              ? NetworkImage(_avatarUrl!)
                              : null,
                          child:
                              _avatarPhoto == null &&
                                  (_avatarUrl == null || _avatarUrl!.isEmpty)
                              ? Text(
                                  _initial,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onPrimary,
                                      ),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _avatarPhoto == null &&
                                (_avatarUrl == null || _avatarUrl!.isEmpty)
                            ? 'Tambah Foto Avatar'
                            : 'Ganti Foto Avatar',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                TextFormField(
                  controller: _name,
                  onChanged: (_) => setState(() {}),
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Nama Grup'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Nama grup wajib diisi.'
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _description,
                  enabled: !_saving,
                  decoration: const InputDecoration(labelText: 'Deskripsi'),
                  minLines: 3,
                  maxLines: 5,
                ),
                const SizedBox(height: 16),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_isPrivate ? 'Grup Privat' : 'Grup Publik'),
                  subtitle: Text(
                    _isPrivate
                        ? 'Anggota bergabung melalui undangan dan persetujuan.'
                        : 'Grup dapat ditemukan dan diikuti pengguna lain.',
                  ),
                  value: _isPrivate,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _isPrivate = value),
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
}

class _PhotoEditLabel extends StatelessWidget {
  const _PhotoEditLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.add_a_photo_outlined, color: Colors.white, size: 18),
        const SizedBox(width: 7),
        Text(label, style: const TextStyle(color: Colors.white)),
      ],
    ),
  );
}

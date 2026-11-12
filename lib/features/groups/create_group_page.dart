import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'group_photo_service.dart';

class CreateGroupPage extends StatefulWidget {
  const CreateGroupPage({super.key});

  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _description = TextEditingController();
  bool _private = false;
  bool _loading = false;
  String? _error;
  String? _code;
  PickedGroupPhoto? _bannerPhoto;
  PickedGroupPhoto? _avatarPhoto;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  String _generateCode() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final random = Random.secure();
    return List.generate(6, (_) => chars[random.nextInt(chars.length)]).join();
  }

  bool _isValidCode(String? code) =>
      code != null && RegExp(r'^[A-Z0-9]{6}$').hasMatch(code);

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

  Future<void> _create() async {
    if (!_formKey.currentState!.validate()) return;
    final client = Supabase.instance.client;
    final userId = client.auth.currentUser?.id;
    if (userId == null) {
      setState(() => _error = 'Sesi berakhir. Silakan masuk kembali.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      Map<String, dynamic>? group;
      String? code;
      for (var attempt = 0; attempt < 5; attempt++) {
        code = _generateCode();
        debugPrint('Membuat grup dengan kode undangan: $code');
        try {
          group = await client
              .from('groups')
              .insert({
                'nama_grup': _name.text.trim(),
                'deskripsi': _description.text.trim(),
                'is_private': _private,
                'kode_undangan': code,
                'dibuat_oleh': userId,
              })
              .select('id')
              .single()
              .timeout(const Duration(seconds: 15));
          debugPrint('Grup berhasil dibuat. ID: ${group['id']}');
          break;
        } on PostgrestException catch (e) {
          if (e.code != '23505' || attempt == 4) rethrow;
        }
      }
      if (group == null || !_isValidCode(code)) {
        throw StateError('Kode undangan yang dibuat tidak valid');
      }
      await client
          .from('group_members')
          .insert({
            'group_id': group['id'],
            'user_id': userId,
            'role': 'ketua',
            'status': 'approved',
          })
          .timeout(const Duration(seconds: 15));
      String? photoWarning;
      if (_bannerPhoto != null || _avatarPhoto != null) {
        try {
          final photoValues = <String, dynamic>{};
          if (_bannerPhoto case final banner?) {
            photoValues['foto_banner_url'] = await GroupPhotoService.upload(
              groupId: group['id'].toString(),
              kind: GroupPhotoKind.banner,
              bytes: banner.bytes,
            );
          }
          if (_avatarPhoto case final avatar?) {
            photoValues['foto_avatar_url'] = await GroupPhotoService.upload(
              groupId: group['id'].toString(),
              kind: GroupPhotoKind.avatar,
              bytes: avatar.bytes,
            );
          }
          await client.from('groups').update(photoValues).eq('id', group['id']);
        } catch (error, stackTrace) {
          debugPrint('Upload foto grup gagal: $error');
          debugPrintStack(stackTrace: stackTrace);
          photoWarning =
              'Grup berhasil dibuat, tetapi foto gagal diunggah: $error';
        }
      }
      debugPrint('Keanggotaan Ketua tersimpan. Menampilkan QR untuk: $code');
      if (mounted) {
        setState(() => _code = code);
        if (photoWarning != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(photoWarning)));
        }
      }
    } on PostgrestException catch (error) {
      debugPrint('Supabase gagal membuat grup/keanggotaan: $error');
      if (mounted) {
        setState(
          () => _error =
              'Gagal membuat grup. Periksa izin data lalu coba lagi.\n$error',
        );
      }
    } catch (error, stackTrace) {
      debugPrint('Gagal menyiapkan QR grup: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) {
        setState(
          () =>
              _error = 'Gagal membuat grup atau QR. Silakan coba lagi.\n$error',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _copyCode() async {
    final code = _code;
    if (code == null) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Kode undangan disalin.')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Buat Grup')),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: _code == null
              ? Form(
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
                        onTap: _loading
                            ? null
                            : () => _pickPhoto(GroupPhotoKind.banner),
                        borderRadius: BorderRadius.circular(16),
                        child: Ink(
                          height: 150,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            gradient: _bannerPhoto == null
                                ? const LinearGradient(
                                    colors: [
                                      Color(0xFF0D1B2A),
                                      Color(0xFF1B6374),
                                    ],
                                  )
                                : null,
                            image: _bannerPhoto == null
                                ? null
                                : DecorationImage(
                                    image: MemoryImage(_bannerPhoto!.bytes),
                                    fit: BoxFit.cover,
                                  ),
                          ),
                          child: const Center(
                            child: _PhotoActionLabel(
                              label: 'Pilih Foto Banner',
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
                        child: InkWell(
                          onTap: _loading
                              ? null
                              : () => _pickPhoto(GroupPhotoKind.avatar),
                          customBorder: const CircleBorder(),
                          child: CircleAvatar(
                            radius: 46,
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .primary,
                            backgroundImage: _avatarPhoto == null
                                ? null
                                : MemoryImage(_avatarPhoto!.bytes),
                            child: _avatarPhoto == null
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
                      ),
                      const Padding(
                        padding: EdgeInsets.only(top: 6, bottom: 18),
                        child: Text(
                          'Ketuk foto untuk memilih dari galeri atau kamera.',
                        ),
                      ),
                      TextFormField(
                        controller: _name,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Nama Grup',
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Nama grup wajib diisi.'
                            : null,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        controller: _description,
                        decoration: const InputDecoration(
                          labelText: 'Deskripsi',
                        ),
                        maxLines: 3,
                      ),
                      SwitchListTile(
                        title: const Text('Grup Privat'),
                        subtitle: const Text(
                          'Anggota baru perlu persetujuan ketua.',
                        ),
                        value: _private,
                        onChanged: _loading
                            ? null
                            : (value) => setState(() => _private = value),
                      ),
                      if (_error != null)
                        Text(
                          _error!,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.error,
                              ),
                        ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _loading ? null : _create,
                        child: _loading
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('Buat Grup'),
                      ),
                    ],
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.check_circle_outline,
                      size: 64,
                      color: Colors.green,
                    ),
                    const SizedBox(height: 16),
                    const Text('Grup berhasil dibuat!'),
                    const SizedBox(height: 16),
                    SelectableText(
                      _code!,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 16),
                    // QR sengaja memakai latar putih agar tetap mudah dipindai.
                    Card(
                      color: Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: SizedBox.square(
                          dimension: 200,
                          child: QrImageView(
                            key: ValueKey(_code),
                            data: _code!,
                            size: 200,
                            backgroundColor: Colors.white,
                            errorStateBuilder: (context, error) {
                              debugPrint('QR gagal dirender: $error');
                              return Center(
                                child: Text(
                                  'QR Code gagal dibuat.\nGunakan kode teks di atas.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .error,
                                      ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: _copyCode,
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('Salin kode'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Selesai'),
                    ),
                  ],
                ),
        ),
      ),
    ),
  );
}

class _PhotoActionLabel extends StatelessWidget {
  const _PhotoActionLabel({required this.label});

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

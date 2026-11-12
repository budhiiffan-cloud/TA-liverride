import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'export_pdf_page.dart';

class TouringPhotosPage extends StatefulWidget {
  const TouringPhotosPage({super.key, required this.touringId});

  final String touringId;

  @override
  State<TouringPhotosPage> createState() => _TouringPhotosPageState();
}

class _TouringPhotosPageState extends State<TouringPhotosPage> {
  final SupabaseClient _client = Supabase.instance.client;
  List<Map<String, dynamic>> _photos = const [];
  bool _loading = true;
  bool _uploading = false;
  final Set<String> _deleting = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      final touring = await _client
          .from('tourings')
          .select('id, status')
          .eq('id', widget.touringId)
          .single();
      if (touring['status'] != 'COMPLETED') {
        throw StateError('Touring belum selesai');
      }
      final participant = await _client
          .from('touring_participants')
          .select('id')
          .eq('touring_id', widget.touringId)
          .eq('user_id', userId)
          .eq('status', 'confirmed')
          .maybeSingle();
      if (participant == null) throw StateError('Bukan peserta touring');
      final photos = await _client
          .from('touring_photos')
          .select('id, touring_id, user_id, foto_url, created_at')
          .eq('touring_id', widget.touringId)
          .order('created_at');
      if (!mounted) return;
      setState(() {
        _photos = List<Map<String, dynamic>>.from(photos);
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      final message = error is StateError
          ? error.message
          : 'Gagal memuat dokumentasi. Silakan coba lagi.';
      setState(() {
        _loading = false;
        _error = message;
      });
    }
  }

  Future<void> _addPhoto() async {
    if (_uploading || _photos.length >= 4) return;
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
        maxWidth: 2000,
      );
      if (image == null || !mounted) return;
      setState(() => _uploading = true);
      final userId = _client.auth.currentUser?.id;
      if (userId == null) throw StateError('Sesi berakhir');
      if (_photos.length >= 4) throw StateError('Maksimal empat foto');
      final bytes = await image.readAsBytes();
      final path =
          '${widget.touringId}/${DateTime.now().microsecondsSinceEpoch}.jpg';
      await _client.storage
          .from('touring-photos')
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(
              contentType: image.mimeType ?? 'image/jpeg',
              upsert: false,
            ),
          );
      final url = _client.storage.from('touring-photos').getPublicUrl(path);
      try {
        await _client.from('touring_photos').insert({
          'touring_id': widget.touringId,
          'user_id': userId,
          'foto_url': url,
        });
      } catch (_) {
        await _client.storage.from('touring-photos').remove([path]);
        rethrow;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Foto berhasil ditambahkan.')),
      );
      await _load(showLoading: false);
    } on StateError catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) {
        _showMessage(
          'Gagal mengunggah foto. Periksa ukuran file dan koneksi internet.',
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _deletePhoto(Map<String, dynamic> photo) async {
    final userId = _client.auth.currentUser?.id;
    final id = photo['id'].toString();
    if (userId == null ||
        photo['user_id'] != userId ||
        _deleting.contains(id)) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hapus Foto?'),
        content: const Text('Foto dokumentasi ini akan dihapus permanen.'),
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
      final deleted = await _client
          .from('touring_photos')
          .delete()
          .eq('id', id)
          .eq('user_id', userId)
          .select('id');
      if (deleted.isEmpty) throw StateError('Foto tidak ditemukan');
      final storagePath = _storagePath(photo['foto_url']?.toString());
      if (storagePath != null) {
        try {
          await _client.storage.from('touring-photos').remove([storagePath]);
        } catch (_) {
          // Baris database sudah dihapus; file yatim dapat dibersihkan kemudian.
        }
      }
      if (!mounted) return;
      setState(
        () => _photos.removeWhere((item) => item['id'].toString() == id),
      );
      _showMessage('Foto berhasil dihapus.');
    } catch (_) {
      if (mounted) _showMessage('Gagal menghapus foto. Silakan coba lagi.');
    } finally {
      if (mounted) setState(() => _deleting.remove(id));
    }
  }

  String? _storagePath(String? url) {
    if (url == null) return null;
    final segments = Uri.tryParse(url)?.pathSegments;
    if (segments == null) return null;
    final bucketIndex = segments.indexOf('touring-photos');
    if (bucketIndex < 0 || bucketIndex == segments.length - 1) return null;
    return segments.sublist(bucketIndex + 1).join('/');
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _openExport() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ExportPdfPage(touringId: widget.touringId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = _client.auth.currentUser?.id;
    return Scaffold(
      appBar: AppBar(title: const Text('Dokumentasi Touring')),
      floatingActionButton: _loading || _error != null || _photos.length >= 4
          ? null
          : FloatingActionButton.extended(
              onPressed: _uploading ? null : _addPhoto,
              icon: _uploading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add_a_photo_outlined),
              label: Text(_uploading ? 'Mengunggah...' : 'Tambah Foto'),
            ),
      bottomNavigationBar: _loading || _error != null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.all(16),
              child: FilledButton.icon(
                onPressed: _photos.isEmpty ? null : _openExport,
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Lanjut ke Ekspor PDF'),
              ),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Coba lagi'),
                    ),
                  ],
                ),
              ),
            )
          : _photos.isEmpty
          ? const Center(
              child: Text('Belum ada foto dokumentasi. Tambahkan sekarang.'),
            )
          : RefreshIndicator(
              onRefresh: () => _load(showLoading: false),
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                itemCount: _photos.length,
                itemBuilder: (context, index) {
                  final photo = _photos[index];
                  final id = photo['id'].toString();
                  final owned = photo['user_id'] == currentUserId;
                  return Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: owned ? () => _deletePhoto(photo) : null,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.network(
                            photo['foto_url']?.toString() ?? '',
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => ColoredBox(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                              child: const Icon(Icons.broken_image_outlined),
                            ),
                          ),
                          if (owned)
                            const Positioned(
                              right: 8,
                              top: 8,
                              child: CircleAvatar(
                                radius: 16,
                                child: Icon(Icons.delete_outline, size: 18),
                              ),
                            ),
                          if (_deleting.contains(id))
                            const ColoredBox(
                              // Overlay gelap bersifat semantik untuk status loading.
                              color: Color(0x66000000),
                              child: Center(child: CircularProgressIndicator()),
                            ),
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

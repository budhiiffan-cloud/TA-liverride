import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/features/touring/touring_common.dart';

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.touringId, required this.groupId});

  final String touringId;
  final String groupId;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  final _messages = <Map<String, dynamic>>[];
  final _messagesNotifier = ValueNotifier<List<Map<String, dynamic>>>(const []);
  final _sendingNotifier = ValueNotifier<bool>(false);
  final _pendingImageNotifier = ValueNotifier<_PendingImage?>(null);
  final _deletingMessageIds = <String>{};

  RealtimeChannel? _channel;
  bool _loading = true;
  bool _sending = false;
  bool _scrollAfterOwnMessage = false;
  String? _loadError;
  String _touringName = 'Touring';

  SupabaseClient get _supabase => Supabase.instance.client;
  String? get _currentUserId => _supabase.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    final oldChannel = _channel;
    _channel = null;
    if (oldChannel != null) {
      await _supabase.removeChannel(oldChannel);
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }

    try {
      if (_currentUserId == null) {
        throw StateError('Pengguna belum masuk');
      }

      final role = await groupRole(widget.groupId);
      if (role == null) throw StateError('Bukan anggota grup');

      final touring = await _supabase
          .from('tourings')
          .select('id, nama_perjalanan')
          .eq('id', widget.touringId)
          .eq('group_id', widget.groupId)
          .single();

      if (!mounted) return;
      setState(() {
        _touringName = touring['nama_perjalanan']?.toString() ?? 'Touring';
      });
      _subscribeToMessages();

      final rows = await _supabase
          .from('chat_messages')
          .select(
            'id, touring_id, user_id, pesan, foto_url, created_at, profiles!chat_messages_user_id_fkey(nama, foto_profil_url)',
          )
          .eq('touring_id', widget.touringId)
          .order('created_at', ascending: true);

      if (!mounted) return;
      _mergeMessages(List<Map<String, dynamic>>.from(rows));
      setState(() => _loading = false);
      _scrollToLatest();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'Chat tidak dapat dimuat. Pastikan Anda anggota grup dan coba lagi.';
      });
    }
  }

  void _subscribeToMessages() {
    final channel = _supabase.channel('chat_${widget.touringId}');
    _channel = channel
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'chat_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'touring_id',
            value: widget.touringId,
          ),
          callback: (payload) {
            final id = payload.newRecord['id'];
            if (id != null) unawaited(_loadNewMessage(id));
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'chat_messages',
          callback: (payload) {
            final id = payload.oldRecord['id'];
            if (id != null) _removeMessage(id.toString());
          },
        )
        .subscribe();
  }

  Future<void> _loadNewMessage(Object id) async {
    try {
      final row = await _supabase
          .from('chat_messages')
          .select(
            'id, touring_id, user_id, pesan, foto_url, created_at, profiles!chat_messages_user_id_fkey(nama, foto_profil_url)',
          )
          .eq('id', id)
          .eq('touring_id', widget.touringId)
          .single();
      if (!mounted) return;
      final shouldFollowLatest = _isNearLatest();
      final isOwnPendingMessage =
          row['user_id'] == _currentUserId && _scrollAfterOwnMessage;
      _mergeMessages([row]);
      if (isOwnPendingMessage) _scrollAfterOwnMessage = false;
      if (shouldFollowLatest || isOwnPendingMessage) _scrollToLatest();
    } catch (_) {
      // Data awal atau event Realtime berikutnya tetap dapat memulihkan daftar.
    }
  }

  void _mergeMessages(List<Map<String, dynamic>> incoming) {
    final byId = <String, Map<String, dynamic>>{
      for (final message in _messages) message['id'].toString(): message,
    };
    for (final message in incoming) {
      byId[message['id'].toString()] = message;
    }
    final merged = byId.values.toList()
      ..sort((a, b) => _dateOf(a).compareTo(_dateOf(b)));
    _messages
      ..clear()
      ..addAll(merged);
    // Rebuild only the message viewport. In particular, do not rebuild the
    // composer when a Realtime event arrives.
    _messagesNotifier.value = List.unmodifiable(merged);
  }

  void _removeMessage(String id) {
    final previousLength = _messages.length;
    _messages.removeWhere((message) => message['id'].toString() == id);
    if (_messages.length != previousLength) {
      _messagesNotifier.value = List.unmodifiable(_messages);
    }
  }

  DateTime _dateOf(Map<String, dynamic> message) {
    return DateTime.tryParse(message['created_at']?.toString() ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }

  void _scrollToLatest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.minScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  bool _isNearLatest() {
    if (!_scrollController.hasClients) return true;
    final position = _scrollController.position;
    return (position.pixels - position.minScrollExtent).abs() <= 96;
  }

  Future<void> _sendMessage() async {
    final draft = _messageController.text;
    final text = draft.trim();
    final pendingImage = _pendingImageNotifier.value;
    final userId = _currentUserId;
    if ((text.isEmpty && pendingImage == null) || userId == null || _sending) {
      return;
    }

    _messageController.clear();
    _sending = true;
    _sendingNotifier.value = true;
    _scrollAfterOwnMessage = true;
    String? uploadedPath;
    var inserted = false;
    try {
      String? photoUrl;
      if (pendingImage != null) {
        uploadedPath =
            '${widget.touringId}/${DateTime.now().microsecondsSinceEpoch}.jpg';
        await _supabase.storage
            .from('chat-images')
            .uploadBinary(
              uploadedPath,
              pendingImage.bytes,
              fileOptions: FileOptions(
                contentType: pendingImage.mimeType ?? 'image/jpeg',
                upsert: false,
              ),
            );
        photoUrl = _supabase.storage
            .from('chat-images')
            .getPublicUrl(uploadedPath);
      }
      await _supabase.from('chat_messages').insert({
        'touring_id': widget.touringId,
        'user_id': userId,
        'pesan': text.isEmpty ? null : text,
        'foto_url': photoUrl,
      });
      inserted = true;
    } catch (_) {
      _scrollAfterOwnMessage = false;
      if (!inserted && uploadedPath != null) {
        try {
          await _supabase.storage.from('chat-images').remove([uploadedPath]);
        } catch (_) {
          // Upload yatim dapat dibersihkan kemudian bila rollback gagal.
        }
      }
      if (mounted) {
        if (_messageController.text.isEmpty) {
          _messageController.text = draft;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              pendingImage == null
                  ? 'Pesan gagal dikirim. Periksa koneksi internet lalu coba lagi.'
                  : 'Gambar gagal dikirim. Periksa koneksi dan ukuran gambar lalu coba lagi.',
            ),
          ),
        );
      }
    } finally {
      _sending = false;
      if (mounted) {
        _sendingNotifier.value = false;
      }
    }
    if (!inserted || !mounted) return;
    _pendingImageNotifier.value = null;
    _scrollToLatest();
  }

  Future<void> _chooseImage() async {
    if (_sending) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Ambil Foto'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Pilih dari Galeri'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    try {
      final image = await ImagePicker().pickImage(
        source: source,
        imageQuality: 85,
        maxWidth: 2000,
      );
      if (image == null || !mounted) return;
      final bytes = await image.readAsBytes();
      if (!mounted) return;
      _pendingImageNotifier.value = _PendingImage(
        bytes: bytes,
        mimeType: image.mimeType,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Gambar tidak dapat dipilih. Periksa izin kamera atau galeri.',
            ),
          ),
        );
      }
    }
  }

  bool _canUnsend(Map<String, dynamic> message) {
    final createdAt = DateTime.tryParse(
      message['created_at']?.toString() ?? '',
    );
    if (createdAt == null) return false;
    final age = DateTime.now().toUtc().difference(createdAt.toUtc());
    return !age.isNegative && age < const Duration(hours: 1);
  }

  Future<void> _showMessageActions(Map<String, dynamic> message) async {
    if (message['user_id'] != _currentUserId) return;
    final canUnsend = _canUnsend(message);
    final shouldConfirm = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListTile(
          enabled: canUnsend,
          leading: Icon(
            Icons.delete_outline,
            color: canUnsend
                ? Theme.of(context).colorScheme.error
                : Theme.of(context).disabledColor,
          ),
          title: Text(
            'Batalkan Pesan',
            style: TextStyle(
              color: canUnsend
                  ? Theme.of(context).colorScheme.error
                  : Theme.of(context).disabledColor,
            ),
          ),
          subtitle: canUnsend
              ? null
              : const Text('Sudah lewat batas waktu 1 jam'),
          onTap: canUnsend ? () => Navigator.pop(context, true) : null,
        ),
      ),
    );
    if (shouldConfirm != true || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Batalkan pesan ini?'),
        content: const Text(
          'Pesan akan dihapus untuk semua peserta dan tidak dapat dipulihkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Kembali'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Batalkan Pesan'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _unsendMessage(message);
  }

  Future<void> _unsendMessage(Map<String, dynamic> message) async {
    final id = message['id'].toString();
    final userId = _currentUserId;
    if (userId == null || _deletingMessageIds.contains(id)) return;
    _deletingMessageIds.add(id);
    try {
      if (message['user_id'] != userId) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Hanya pesan sendiri yang dapat dibatalkan.'),
            ),
          );
        }
        return;
      }
      if (!_canUnsend(message)) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Pesan tidak dapat dibatalkan karena batas waktu 1 jam sudah lewat.',
              ),
            ),
          );
        }
        return;
      }
      final deleted = await _supabase
          .from('chat_messages')
          .delete()
          .eq('id', id)
          .eq('user_id', userId)
          .select('id');
      if (deleted.isEmpty) {
        throw StateError('Pesan tidak dapat dibatalkan');
      }
      _removeMessage(id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Pesan berhasil dibatalkan.')),
        );
      }
    } on StateError {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Pesan sudah tidak bisa dibatalkan, sudah lewat 1 jam.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Gagal membatalkan pesan. Periksa koneksi lalu coba lagi.',
            ),
          ),
        );
      }
    } finally {
      _deletingMessageIds.remove(id);
    }
  }

  void _openImagePreview(String url) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _ChatImagePreviewPage(imageUrl: url),
      ),
    );
  }

  String _senderName(Map<String, dynamic> message) {
    final profile = message['profiles'];
    if (profile is Map && profile['nama'] != null) {
      return profile['nama'].toString();
    }
    return 'Peserta';
  }

  String? _senderPhoto(Map<String, dynamic> message) {
    final profile = message['profiles'];
    if (profile is Map) {
      final url = profile['foto_profil_url']?.toString().trim();
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  String _timeLabel(Map<String, dynamic> message) {
    final date = _dateOf(message).toLocal();
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  @override
  void dispose() {
    final channel = _channel;
    if (channel != null) {
      unawaited(_supabase.removeChannel(channel));
    }
    _messageController.dispose();
    _scrollController.dispose();
    _messagesNotifier.dispose();
    _sendingNotifier.dispose();
    _pendingImageNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Android uses adjustPan so the native MapLibre view on the previous
      // route is not resized. Keep keyboard avoidance local to the composer.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Chat Touring'),
            Text(
              _touringName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      body: Column(
        children: [
          Expanded(
            child: ValueListenableBuilder<List<Map<String, dynamic>>>(
              valueListenable: _messagesNotifier,
              builder: (context, messages, _) => _buildMessageArea(messages),
            ),
          ),
          if (_loadError == null)
            _KeyboardInsetPadding(child: _buildComposer()),
        ],
      ),
    );
  }

  Widget _buildMessageArea(List<Map<String, dynamic>> messages) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_loadError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_loadError!, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              TextButton(
                onPressed: _initialize,
                child: const Text('Coba lagi'),
              ),
            ],
          ),
        ),
      );
    }
    if (messages.isEmpty) {
      return const Center(
        child: Text('Belum ada pesan. Mulai percakapan sekarang.'),
      );
    }

    return ListView.builder(
      controller: _scrollController,
      reverse: true,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      itemCount: messages.length,
      itemBuilder: (context, index) {
        final message = messages[messages.length - 1 - index];
        final isMine = message['user_id'] == _currentUserId;
        final colors = Theme.of(context).colorScheme;
        final senderName = _senderName(message);
        final messageText = message['pesan']?.toString().trim() ?? '';
        final photoUrl = message['foto_url']?.toString().trim() ?? '';
        return Padding(
          key: ValueKey<String>(message['id'].toString()),
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            mainAxisAlignment: isMine
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (!isMine) ...[
                _ChatAvatar(name: senderName, photoUrl: _senderPhoto(message)),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Column(
                  crossAxisAlignment: isMine
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    if (!isMine) ...[
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 4),
                        child: Text(
                          senderName,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                    ],
                    GestureDetector(
                      onLongPress: isMine
                          ? () => _showMessageActions(message)
                          : null,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * 0.75,
                        ),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(10, 9, 10, 7),
                          decoration: BoxDecoration(
                            color: isMine ? colors.primary : colors.surface,
                            border: isMine
                                ? null
                                : Border.all(color: colors.outlineVariant),
                            borderRadius: BorderRadius.only(
                              topLeft: const Radius.circular(18),
                              topRight: const Radius.circular(18),
                              bottomLeft: Radius.circular(isMine ? 18 : 5),
                              bottomRight: Radius.circular(isMine ? 5 : 18),
                            ),
                            boxShadow: isMine
                                ? null
                                : [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.05,
                                      ),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (photoUrl.isNotEmpty)
                                GestureDetector(
                                  onTap: () => _openImagePreview(photoUrl),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(12),
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxHeight: 320,
                                      ),
                                      child: Image.network(
                                        photoUrl,
                                        fit: BoxFit.cover,
                                        loadingBuilder:
                                            (context, child, progress) {
                                              if (progress == null) {
                                                return child;
                                              }
                                              return const SizedBox(
                                                width: 180,
                                                height: 140,
                                                child: Center(
                                                  child:
                                                      CircularProgressIndicator(),
                                                ),
                                              );
                                            },
                                        errorBuilder: (_, _, _) =>
                                            const SizedBox(
                                              width: 180,
                                              height: 120,
                                              child: Center(
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      Icons
                                                          .broken_image_outlined,
                                                    ),
                                                    SizedBox(height: 4),
                                                    Text('Gambar gagal dimuat'),
                                                  ],
                                                ),
                                              ),
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (photoUrl.isNotEmpty && messageText.isNotEmpty)
                                const SizedBox(height: 8),
                              if (messageText.isNotEmpty)
                                Text(
                                  messageText,
                                  softWrap: true,
                                  textAlign: TextAlign.left,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(
                                        color: isMine
                                            ? colors.onPrimary
                                            : colors.onSurface,
                                      ),
                                ),
                              const SizedBox(height: 3),
                              Text(
                                _timeLabel(message),
                                style: Theme.of(context).textTheme.labelSmall
                                    ?.copyWith(
                                      color: isMine
                                          ? colors.onPrimary.withValues(
                                              alpha: 0.72,
                                            )
                                          : colors.onSurfaceVariant,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildComposer() {
    return SafeArea(
      top: false,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 8,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: ValueListenableBuilder<_PendingImage?>(
            valueListenable: _pendingImageNotifier,
            builder: (context, pendingImage, _) => ValueListenableBuilder<bool>(
              valueListenable: _sendingNotifier,
              builder: (context, sending, _) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (pendingImage != null) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(
                              pendingImage.bytes,
                              width: 84,
                              height: 84,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            right: -8,
                            top: -8,
                            child: Material(
                              color: Theme.of(context).colorScheme.error,
                              shape: const CircleBorder(),
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: sending
                                    ? null
                                    : () => _pendingImageNotifier.value = null,
                                child: const Padding(
                                  padding: EdgeInsets.all(5),
                                  child: Icon(
                                    Icons.close,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _messageController,
                          minLines: 1,
                          maxLines: 5,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            hintText: 'Ketik pesan atau caption...',
                            filled: true,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(999),
                              ),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(999),
                              ),
                              borderSide: BorderSide.none,
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.all(
                                Radius.circular(999),
                              ),
                              borderSide: BorderSide.none,
                            ),
                            isDense: true,
                          ),
                          onSubmitted: (_) => _sendMessage(),
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox.square(
                        dimension: 46,
                        child: IconButton(
                          onPressed: sending ? null : _chooseImage,
                          tooltip: 'Tambah gambar',
                          icon: const Icon(Icons.add_a_photo_outlined),
                        ),
                      ),
                      const SizedBox(width: 4),
                      SizedBox.square(
                        dimension: 46,
                        child: IconButton.filled(
                          onPressed: sending ? null : _sendMessage,
                          tooltip: sending
                              ? 'Sedang mengunggah gambar'
                              : 'Kirim pesan',
                          style: IconButton.styleFrom(
                            backgroundColor: Theme.of(context)
                                .colorScheme
                                .primary,
                            foregroundColor: Theme.of(context)
                                .colorScheme
                                .onPrimary,
                          ),
                          icon: sending
                              ? const SizedBox.square(
                                  dimension: 19,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.send_outlined),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PendingImage {
  const _PendingImage({required this.bytes, required this.mimeType});

  final Uint8List bytes;
  final String? mimeType;
}

class _ChatImagePreviewPage extends StatelessWidget {
  const _ChatImagePreviewPage({required this.imageUrl});

  final String imageUrl;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: const Text('Pratinjau Gambar'),
      leading: IconButton(
        tooltip: 'Tutup',
        onPressed: () => Navigator.pop(context),
        icon: const Icon(Icons.close),
      ),
    ),
    body: Center(
      child: InteractiveViewer(
        minScale: 0.8,
        maxScale: 4,
        child: Image.network(
          imageUrl,
          fit: BoxFit.contain,
          loadingBuilder: (context, child, progress) => progress == null
              ? child
              : const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
          errorBuilder: (_, _, _) => const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Gambar tidak dapat dimuat.',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ),
      ),
    ),
  );
}

class _KeyboardInsetPadding extends StatelessWidget {
  const _KeyboardInsetPadding({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedPadding(
    duration: const Duration(milliseconds: 200),
    curve: Curves.easeOut,
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: child,
  );
}

class _ChatAvatar extends StatelessWidget {
  const _ChatAvatar({required this.name, required this.photoUrl});

  final String name;
  final String? photoUrl;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty
        ? 'P'
        : name.trim().substring(0, 1).toUpperCase();
    return CircleAvatar(
      radius: 18,
      backgroundColor: Theme.of(context).colorScheme.primary
          .withValues(alpha: 0.14),
      foregroundColor: Theme.of(context).colorScheme.primary,
      backgroundImage: photoUrl == null ? null : NetworkImage(photoUrl!),
      child: photoUrl == null
          ? Text(
              initial,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            )
          : null,
    );
  }
}

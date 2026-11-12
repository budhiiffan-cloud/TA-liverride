import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum GroupPhotoKind { banner, avatar }

extension on GroupPhotoKind {
  String get fileName => switch (this) {
    GroupPhotoKind.banner => 'banner.jpg',
    GroupPhotoKind.avatar => 'avatar.jpg',
  };
}

class PickedGroupPhoto {
  const PickedGroupPhoto(this.bytes);

  final Uint8List bytes;
}

class GroupPhotoService {
  GroupPhotoService._();

  static const _bucket = 'group-photos';

  static Future<PickedGroupPhoto?> pick({
    required ImageSource source,
    required GroupPhotoKind kind,
  }) async {
    final image = await ImagePicker().pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: kind == GroupPhotoKind.banner ? 1920 : 1000,
      maxHeight: kind == GroupPhotoKind.banner ? 1080 : 1000,
    );
    if (image == null) return null;
    return PickedGroupPhoto(await image.readAsBytes());
  }

  static Future<String> upload({
    required String groupId,
    required GroupPhotoKind kind,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty) throw StateError('File foto kosong atau tidak valid.');
    final client = Supabase.instance.client;
    final path = '$groupId/${kind.fileName}';
    await client.storage
        .from(_bucket)
        .uploadBinary(
          path,
          bytes,
          fileOptions: const FileOptions(
            upsert: true,
            contentType: 'image/jpeg',
          ),
        );
    final publicUrl = client.storage.from(_bucket).getPublicUrl(path);
    return '$publicUrl?v=${DateTime.now().millisecondsSinceEpoch}';
  }
}

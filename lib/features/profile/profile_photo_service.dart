import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<String?> pickAndUploadProfilePhoto(ImageSource source) async {
  final image = await ImagePicker().pickImage(
    source: source,
    imageQuality: 85,
    maxWidth: 1600,
  );
  if (image == null) return null;

  final client = Supabase.instance.client;
  final userId = client.auth.currentUser?.id;
  if (userId == null) throw StateError('Sesi berakhir');
  final bytes = await image.readAsBytes();
  final path = '$userId/avatar.jpg';
  await client.storage
      .from('avatars')
      .uploadBinary(
        path,
        bytes,
        fileOptions: const FileOptions(upsert: true, contentType: 'image/jpeg'),
      );
  final publicUrl = client.storage.from('avatars').getPublicUrl(path);
  final refreshedUrl = '$publicUrl?v=${DateTime.now().millisecondsSinceEpoch}';
  await client
      .from('profiles')
      .update({'foto_profil_url': refreshedUrl})
      .eq('id', userId);
  return refreshedUrl;
}

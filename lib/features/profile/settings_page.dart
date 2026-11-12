import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:liverride/core/theme/theme_service.dart';
import 'package:liverride/features/auth/change_password_page.dart';
import 'package:liverride/features/ride_talk/agora_token_settings_page.dart';
import 'package:liverride/features/vehicles/vehicle_list_page.dart';

import 'edit_profile_page.dart';
import 'profile_photo_service.dart';
import '../auth/app_auth_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  bool _loggingOut = false;
  bool _loadingProfile = true;
  bool _uploadingPhoto = false;
  String _name = 'Rider';
  String _email = '';
  String _phone = '';
  String? _photoUrl;
  bool _isGroupLeader = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    if (mounted) setState(() => _loadingProfile = true);
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) throw StateError('Sesi berakhir');
      final results = await Future.wait([
        client
            .from('profiles')
            .select('nama, no_hp, foto_profil_url')
            .eq('id', user.id)
            .maybeSingle(),
        client
            .from('group_members')
            .select('id')
            .eq('user_id', user.id)
            .eq('role', 'ketua')
            .eq('status', 'approved')
            .limit(1),
      ]);
      final profile = results[0] as Map<String, dynamic>?;
      final leaderships = results[1] as List<dynamic>;
      if (!mounted) return;
      setState(() {
        _name = profile?['nama']?.toString().trim().isNotEmpty == true
            ? profile!['nama'].toString()
            : 'Rider';
        _email = user.email ?? '';
        _phone = profile?['no_hp']?.toString() ?? '';
        _photoUrl = profile?['foto_profil_url']?.toString();
        _isGroupLeader = leaderships.isNotEmpty;
        _loadingProfile = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _email = Supabase.instance.client.auth.currentUser?.email ?? '';
          _loadingProfile = false;
        });
      }
    }
  }

  Future<void> _setTheme(ThemeMode mode) async {
    try {
      await ThemeService.setTheme(mode);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Pilihan tema gagal disimpan. Silakan coba lagi.'),
          ),
        );
      }
    }
  }

  Future<void> _choosePhotoSource() async {
    if (_uploadingPhoto) return;
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Ambil dari Galeri'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('Ambil dari Kamera'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    setState(() => _uploadingPhoto = true);
    try {
      final url = await pickAndUploadProfilePhoto(source);
      if (url == null || !mounted) return;
      setState(() => _photoUrl = url);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Foto profil berhasil diperbarui.')),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Gagal mengunggah foto. Periksa ukuran file dan koneksi internet.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploadingPhoto = false);
    }
  }

  Future<void> _showThemePicker() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: themeNotifier,
          builder: (context, currentMode, _) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    'Pilih Tampilan',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                for (final mode in const [
                  ThemeMode.light,
                  ThemeMode.dark,
                  ThemeMode.system,
                ])
                  ListTile(
                    leading: Icon(_themeIcon(mode)),
                    title: Text(_themeLabel(mode)),
                    trailing: currentMode == mode
                        ? Icon(
                            Icons.check_circle,
                            color: Theme.of(context).colorScheme.primary,
                          )
                        : null,
                    onTap: () async {
                      await _setTheme(mode);
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _logout() async {
    setState(() => _loggingOut = true);
    try {
      await AppAuthService.signOut();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gagal keluar. Silakan coba lagi.')),
        );
      }
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  Future<void> _openProfile() async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const EditProfilePage()));
    if (mounted) await _loadProfile();
  }

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  String _themeLabel(ThemeMode mode) => switch (mode) {
    ThemeMode.light => 'Terang',
    ThemeMode.dark => 'Gelap',
    ThemeMode.system => 'Ikuti Sistem',
  };

  IconData _themeIcon(ThemeMode mode) => switch (mode) {
    ThemeMode.light => Icons.light_mode_outlined,
    ThemeMode.dark => Icons.dark_mode_outlined,
    ThemeMode.system => Icons.settings_brightness_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Profil')),
      body: RefreshIndicator(
        onRefresh: _loadProfile,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _loadingProfile
                    ? const SizedBox(
                        height: 180,
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : Column(
                        children: [
                          GestureDetector(
                            onTap: _uploadingPhoto ? null : _choosePhotoSource,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                CircleAvatar(
                                  radius: 54,
                                  backgroundColor: colors.primary.withValues(
                                    alpha: 0.12,
                                  ),
                                  foregroundColor: colors.primary,
                                  backgroundImage:
                                      _photoUrl == null || _photoUrl!.isEmpty
                                      ? null
                                      : NetworkImage(_photoUrl!),
                                  child: _photoUrl == null || _photoUrl!.isEmpty
                                      ? const Icon(
                                          Icons.person_outline,
                                          size: 54,
                                        )
                                      : null,
                                ),
                                if (_uploadingPhoto)
                                  const Positioned.fill(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Color(0x66000000),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Center(
                                        child: CircularProgressIndicator(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  )
                                else
                                  Positioned(
                                    right: -2,
                                    bottom: 2,
                                    child: CircleAvatar(
                                      radius: 18,
                                      backgroundColor: colors.primary,
                                      foregroundColor: colors.onPrimary,
                                      child: const Icon(
                                        Icons.camera_alt_outlined,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(_name, style: theme.textTheme.headlineSmall),
                          const SizedBox(height: 4),
                          Text(
                            [_email, if (_phone.isNotEmpty) _phone].join(' • '),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          if (_isGroupLeader) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Ketua Grup',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 22),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: [
                  _SettingsTile(
                    icon: Icons.person_outline,
                    title: 'Edit Profil',
                    onTap: _openProfile,
                  ),
                  const Divider(height: 1, indent: 64),
                  _SettingsTile(
                    icon: Icons.lock_reset_outlined,
                    title: 'Ganti Password',
                    onTap: () => _open(const ChangePasswordPage()),
                  ),
                  const Divider(height: 1, indent: 64),
                  _SettingsTile(
                    icon: Icons.two_wheeler_outlined,
                    title: 'Kelola Kendaraan',
                    onTap: () => _open(const VehicleListPage()),
                  ),
                  const Divider(height: 1, indent: 64),
                  ValueListenableBuilder<ThemeMode>(
                    valueListenable: themeNotifier,
                    builder: (context, mode, _) => _SettingsTile(
                      icon: Icons.palette_outlined,
                      title: 'Tampilan',
                      trailingText: _themeLabel(mode),
                      onTap: _showThemePicker,
                    ),
                  ),
                  const Divider(height: 1, indent: 64),
                  _SettingsTile(
                    icon: Icons.info_outline,
                    title: 'Tentang Aplikasi',
                    onTap: () => _open(const _AboutPage()),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Text('Pengaturan Teknis', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Card(
              margin: EdgeInsets.zero,
              child: _SettingsTile(
                icon: Icons.settings_voice_outlined,
                title: 'Konfigurasi Ride Talk',
                onTap: () => _open(const AgoraTokenSettingsPage()),
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              height: 52,
              child: OutlinedButton.icon(
                onPressed: _loggingOut ? null : _logout,
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.error,
                  side: BorderSide(color: colors.error),
                ),
                icon: _loggingOut
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.error,
                        ),
                      )
                    : const Icon(Icons.logout_outlined),
                label: Text(_loggingOut ? 'Sedang keluar...' : 'Logout'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.trailingText,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final String? trailingText;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap,
    leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
    title: Text(title),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (trailingText != null)
          Text(
            trailingText!,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        const SizedBox(width: 6),
        const Icon(Icons.chevron_right),
      ],
    ),
  );
}

class _AboutPage extends StatelessWidget {
  const _AboutPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tentang Aplikasi')),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.two_wheeler_outlined,
                  size: 56,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'LiveRide',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 4),
                const Text('Versi 1.0.0'),
                const SizedBox(height: 16),
                const Text(
                  'LiveRide membantu komunitas motor mengelola grup, '
                  'merencanakan touring, memantau perjalanan, dan menjaga '
                  'komunikasi serta keselamatan peserta.',
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

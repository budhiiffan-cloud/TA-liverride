import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AgoraTokenSettingsPage extends StatefulWidget {
  const AgoraTokenSettingsPage({super.key});

  @override
  State<AgoraTokenSettingsPage> createState() => _AgoraTokenSettingsPageState();
}

class _AgoraTokenSettingsPageState extends State<AgoraTokenSettingsPage> {
  final _formKey = GlobalKey<FormState>();
  final _newToken = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _loaded = false;
  String _currentToken = '';
  DateTime? _updatedAt;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _newToken.dispose();
    super.dispose();
  }

  void _setSetting(Map<String, dynamic> setting) {
    _currentToken = setting['value'] as String? ?? '';
    _updatedAt = DateTime.tryParse(setting['updated_at']?.toString() ?? '')
        ?.toLocal();
    _loaded = true;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final setting = await Supabase.instance.client
          .from('app_settings')
          .select('value, updated_at')
          .eq('key', 'agora_token')
          .single()
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() => _setSetting(setting));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loaded = false;
        _error = 'Gagal memuat konfigurasi Ride Talk, coba lagi';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (_saving || _loading || !_loaded) return;
    if (!_formKey.currentState!.validate()) return;
    final token = _newToken.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final setting = await Supabase.instance.client
          .from('app_settings')
          .update({
            'value': token,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          })
          .eq('key', 'agora_token')
          .select('value, updated_at')
          .single()
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      setState(() => _setSetting(setting));
      _newToken.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Token Ride Talk berhasil disimpan.')),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal menyimpan token Ride Talk. Periksa koneksi internet dan izin akses, lalu coba lagi.';
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String get _lastUpdated {
    final date = _updatedAt;
    if (date == null) return 'Belum tersedia';
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${pad(date.day)}/${pad(date.month)}/${date.year} '
        '${pad(date.hour)}:${pad(date.minute)}:${pad(date.second)} (waktu lokal)';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Konfigurasi Ride Talk')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_loaded) ...[
                      Text(
                        'Token Saat Ini',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 180),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            _currentToken.isEmpty
                                ? 'Token belum diisi.'
                                : _currentToken,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text('Terakhir diupdate: $_lastUpdated'),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _newToken,
                        enabled: !_saving,
                        minLines: 3,
                        maxLines: 6,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: const InputDecoration(
                          labelText: 'Token Baru',
                          hintText: 'Tempel token baru dari dasbor Agora',
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Token baru tidak boleh kosong.'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Token terbaru akan digunakan saat masuk kembali ke Ride Talk.',
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(
                        _error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ],
                    const SizedBox(height: 24),
                    if (_loaded)
                      FilledButton(
                        onPressed: _saving ? null : _save,
                        child: Text(_saving ? 'Menyimpan...' : 'Simpan Token'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Coba Lagi'),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

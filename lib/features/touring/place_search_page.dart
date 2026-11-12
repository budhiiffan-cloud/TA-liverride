import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../route_plan/place_search_service.dart';

class PlaceSearchPage extends StatefulWidget {
  const PlaceSearchPage({
    super.key,
    required this.title,
    this.focus,
    this.service = const PlaceSearchService(),
  });
  final String title;
  final LatLng? focus;
  final PlaceSearchService service;

  @override
  State<PlaceSearchPage> createState() => _PlaceSearchPageState();
}

class _PlaceSearchPageState extends State<PlaceSearchPage> {
  final _query = TextEditingController();
  List<PlaceResult> _results = [];
  bool _busy = false;
  String? _message;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy) return;
    final query = _query.text.trim();
    if (query.length < 3) {
      setState(() => _message = 'Masukkan minimal 3 karakter.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _message = null;
      _results = [];
    });
    try {
      final results = await widget.service.search(query, focus: widget.focus);
      if (!mounted) return;
      setState(() {
        _results = results;
        _message = results.isEmpty
            ? 'Lokasi tidak ditemukan. Coba nama tempat, kota, atau alamat yang lebih lengkap.'
            : null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _message = 'Pencarian gagal. Periksa koneksi lalu coba lagi. Anda juga bisa memilih titik langsung di peta.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _query,
            autofocus: true,
            enabled: !_busy,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              labelText: 'Nama tempat atau alamat',
              hintText: 'Contoh: SPBU Ngadiluwih, Kediri',
              suffixIcon: IconButton(
                tooltip: 'Cari lokasi',
                onPressed: _busy ? null : _search,
                icon: const Icon(Icons.search),
              ),
            ),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_message != null)
          Padding(padding: const EdgeInsets.all(16), child: Text(_message!)),
        Expanded(
          child: ListView.builder(
            itemCount: _results.length,
            itemBuilder: (context, index) {
              final result = _results[index];
              return ListTile(
                leading: const Icon(Icons.location_on_outlined),
                title: Text(result.label),
                onTap: () => Navigator.pop(context, result),
              );
            },
          ),
        ),
        const SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.all(8),
            child: Text(
              'Pencarian: openrouteservice / Pelias · © OpenStreetMap contributors',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11),
            ),
          ),
        ),
      ],
    ),
  );
}

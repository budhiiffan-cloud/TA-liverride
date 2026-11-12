import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liverride/features/route_plan/checkpoint_progress_widget.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Uri? checkpointRequest;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    checkpointRequest = null;
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        persistSession: false,
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        var rows = <Map<String, dynamic>>[];
        if (request.url.path.endsWith('/checkpoints')) {
          checkpointRequest = request.url;
          rows = [
            {'id': 'start', 'nama_titik': 'Awal', 'urutan': 1},
            {'id': 'rest', 'nama_titik': 'Istirahat', 'urutan': 2},
            {'id': 'end', 'nama_titik': 'Tujuan', 'urutan': 3},
          ];
          // Emulate the server's ordering using the actual PostgREST request.
          if (request.url.queryParameters['order']!.contains('.desc.')) {
            rows = rows.reversed.toList();
          }
        }
        return http.Response(
          jsonEncode(rows),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });
  tearDown(() => Supabase.instance.dispose());

  testWidgets('checkpoint requests and display run from start to destination', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: CheckpointProgressWidget(touringId: 'tour')),
      ),
    );
    await tester.pumpAndSettle();
    expect(checkpointRequest!.queryParameters['order'], 'urutan.asc.nullslast');
    expect(checkpointRequest!.queryParameters['touring_id'], 'eq.tour');
    expect(
      tester.getTopLeft(find.text('Awal')).dy,
      lessThan(tester.getTopLeft(find.text('Istirahat')).dy),
    );
    expect(
      tester.getTopLeft(find.text('Istirahat')).dy,
      lessThan(tester.getTopLeft(find.text('Tujuan')).dy),
    );
  });
}

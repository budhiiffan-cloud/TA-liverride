import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liverride/features/ride_talk/agora_token_settings_page.dart';
import 'package:liverride/features/ride_talk/ride_talk_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Future<http.Response> Function(http.Request) respond;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'kunci-uji',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        persistSession: false,
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
      httpClient: MockClient((request) async {
        final response = await respond(request);
        return http.Response(
          response.body,
          response.statusCode,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  tearDown(() async => Supabase.instance.dispose());

  for (final value in [null, '', '   ']) {
    test('join dibatalkan sebelum Agora untuk token $value', () async {
      respond = (request) async {
        expect(request.url.path, '/rest/v1/app_settings');
        expect(request.url.queryParameters['key'], 'eq.agora_token');
        expect(request.url.queryParameters['select'], 'value');
        return http.Response(jsonEncode({'value': value}), 200);
      };
      final service = RideTalkService();
      await expectLater(
        service.joinChannel(touringId: '  touring-uji  '),
        throwsA(
          isA<RideTalkException>().having(
            (error) => error.message,
            'pesan',
            'Gagal memuat konfigurasi Ride Talk, coba lagi',
          ),
        ),
      );
      expect(service.isJoined, isFalse);
      expect(service.lastJoinChannel, 'touring-uji');
    });
  }

  test('kegagalan server menghentikan join dengan pesan konfigurasi', () async {
    respond = (_) async => http.Response(
      jsonEncode({'message': 'Akses ditolak', 'code': '42501'}),
      403,
    );
    await expectLater(
      RideTalkService().joinChannel(touringId: 'touring-uji'),
      throwsA(
        isA<RideTalkException>().having(
          (error) => error.message,
          'pesan',
          'Gagal memuat konfigurasi Ride Talk, coba lagi',
        ),
      ),
    );
  });

  testWidgets('menampilkan konfigurasi dan menyimpan token baru', (
    tester,
  ) async {
    var token = 'token-lama';
    var updatedAt = '2026-10-01T08:00:00Z';
    var updates = 0;
    respond = (request) async {
      expect(request.url.queryParameters['key'], 'eq.agora_token');
      if (request.method == 'PATCH') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        token = body['value'] as String;
        updatedAt = body['updated_at'] as String;
        expect(DateTime.parse(updatedAt).isUtc, isTrue);
        updates++;
      }
      return http.Response(
        jsonEncode({'value': token, 'updated_at': updatedAt}),
        200,
      );
    };
    await tester.pumpWidget(const MaterialApp(home: AgoraTokenSettingsPage()));
    await tester.pumpAndSettle();
    expect(find.text('token-lama'), findsOneWidget);
    expect(find.textContaining('Terakhir diupdate:'), findsOneWidget);

    await tester.tap(find.text('Simpan Token'));
    await tester.pumpAndSettle();
    expect(find.text('Token baru tidak boleh kosong.'), findsOneWidget);
    expect(updates, 0);

    await tester.enterText(find.byType(TextFormField), '  token-baru  ');
    await tester.tap(find.text('Simpan Token'));
    await tester.pumpAndSettle();
    expect(updates, 1);
    expect(token, 'token-baru');
    expect(find.text('token-baru'), findsOneWidget);
    expect(find.text('Token Ride Talk berhasil disimpan.'), findsOneWidget);
  });

  testWidgets('gagal memuat menampilkan tombol coba lagi', (tester) async {
    respond = (_) async => http.Response(
      jsonEncode({'message': 'Akses ditolak', 'code': '42501'}),
      403,
    );
    await tester.pumpWidget(const MaterialApp(home: AgoraTokenSettingsPage()));
    await tester.pumpAndSettle();
    expect(
      find.text('Gagal memuat konfigurasi Ride Talk, coba lagi'),
      findsOneWidget,
    );
    expect(find.text('Coba Lagi'), findsOneWidget);
    expect(find.text('Simpan Token'), findsNothing);
  });

  testWidgets('update ditolak tidak menampilkan sukses', (tester) async {
    respond = (request) async => request.method == 'PATCH'
        ? http.Response(
            jsonEncode({'message': 'Akses ditolak', 'code': '42501'}),
            403,
          )
        : http.Response(
            jsonEncode({'value': 'token-lama', 'updated_at': null}),
            200,
          );
    await tester.pumpWidget(const MaterialApp(home: AgoraTokenSettingsPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'token-baru');
    await tester.tap(find.text('Simpan Token'));
    await tester.pumpAndSettle();
    expect(find.text('Token Ride Talk berhasil disimpan.'), findsNothing);
    expect(
      find.textContaining('Gagal menyimpan token Ride Talk.'),
      findsOneWidget,
    );
    expect(find.text('token-lama'), findsOneWidget);
    expect(find.text('token-baru'), findsOneWidget);
  });
}

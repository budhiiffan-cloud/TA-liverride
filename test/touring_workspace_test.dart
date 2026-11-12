import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:liverride/features/touring/touring_detail_page.dart';
import 'package:liverride/features/touring/touring_creation.dart';
import 'package:liverride/features/touring/create_touring_page.dart';
import 'package:liverride/features/route_plan/checkpoint_ordering.dart';
import 'package:liverride/features/groups/join_group_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final config = File('.dart_tool/package_config.json').absolute;
    final package = (jsonDecode(config.readAsStringSync())['packages'] as List)
        .firstWhere((item) => item['name'] == 'flutter');
    final flutter = Directory.fromUri(
      config.uri.resolve(package['rootUri'] as String),
    );
    final root = flutter.parent.parent.path;
    final fontDirectory = '$root/bin/cache/artifacts/material_fonts';
    final text = FontLoader('Roboto');
    for (final name in ['roboto-regular.ttf', 'roboto-bold.ttf']) {
      text.addFont(
        Future.value(
          ByteData.sublistView(File('$fontDirectory/$name').readAsBytesSync()),
        ),
      );
    }
    await text.load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File('$fontDirectory/materialicons-regular.otf').readAsBytesSync(),
          ),
        ),
      );
    await icons.load();
  });
  late String role, status;
  late List<Map<String, dynamic>> checkpoints, requirements, submissions;
  late List<Map<String, dynamic>> extraParticipants;
  late int updates, touringInserts, participantInserts, checkpointAttempts;
  late bool hasOwner, failCheckpoints, privatePending;

  setUp(() async {
    role = 'ketua';
    status = 'OPEN';
    checkpoints = [
      {
        'id': 'start',
        'tipe': 'waypoint',
        'urutan': 1,
        'latitude': -7.8,
        'longitude': 112,
      },
      {
        'id': 'end',
        'tipe': 'tujuan',
        'urutan': 2,
        'latitude': -7.9,
        'longitude': 112,
      },
    ];
    requirements = [];
    submissions = [];
    extraParticipants = [];
    updates = 0;
    touringInserts = 0;
    participantInserts = 0;
    checkpointAttempts = 0;
    hasOwner = true;
    failCheckpoints = false;
    privatePending = false;
    SharedPreferences.setMockInitialValues({});
    final payload = base64Url
        .encode(
          utf8.encode(
            jsonEncode({
              'sub': 'rider-test',
              'exp':
                  DateTime.now()
                      .add(const Duration(hours: 1))
                      .millisecondsSinceEpoch ~/
                  1000,
            }),
          ),
        )
        .replaceAll('=', '');
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        persistSession: false,
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        Object? body;
        var code = 200;
        final path = request.url.path;
        if (request.method == 'PATCH') updates++;
        if (path.startsWith('/auth/')) {
          body = {
            'access_token': 'eyJhbGciOiJIUzI1NiJ9.$payload.test',
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': 'rider-test',
              'aud': 'authenticated',
              'role': 'authenticated',
              'email': 'rider@example.com',
              'created_at': '2026-10-01T00:00:00Z',
            },
          };
        } else if (path.endsWith('/group_members')) {
          body = request.url.queryParameters['select'] == 'status'
              ? {'status': privatePending ? 'pending' : 'approved'}
              : {'role': role};
        } else if (path.endsWith('/groups')) {
          body = {
            'id': 'group-1',
            'nama_grup': 'Grup',
            'is_private': true,
            'kode_undangan': 'ABC123',
          };
        } else if (path.endsWith('/tourings')) {
          if (request.method == 'POST') {
            touringInserts++;
            body = {'id': 'tour-1'};
          } else {
            body = {
              'id': 'tour-1',
              'group_id': 'group-1',
              'status': status,
              'nama_perjalanan': 'Touring Uji',
              'titik_awal': 'Awal',
              'titik_tujuan': 'Tujuan',
              'tanggal': '2026-10-30',
              'kuota_peserta': 10,
            };
          }
        } else if (path.endsWith('/touring_participants')) {
          if (request.method == 'PATCH' &&
              request.url.queryParameters['id'] == 'eq.participant-2') {
            final row = extraParticipants.single;
            row.addAll(Map<String, dynamic>.from(jsonDecode(request.body)));
            body = [
              {'id': row['id']},
            ];
          } else if (request.method == 'POST') {
            participantInserts++;
            hasOwner = true;
          } else if (request.url.queryParameters['select'] == 'id') {
            body = hasOwner ? {'id': 'participant-1'} : null;
          } else {
            body = [
              {
                'id': 'participant-1',
                'user_id': 'rider-test',
                'status': 'confirmed',
                'is_leader': role == 'ketua',
                'attendance': false,
                'profiles': {'nama': 'Rider'},
              },
              ...extraParticipants,
            ];
          }
        } else if (path.endsWith('/readiness_requirements')) {
          body = requirements;
        } else if (path.endsWith('/readiness_submissions')) {
          body = submissions;
        } else if (path.endsWith('/checkpoints')) {
          if (request.method == 'PATCH') {
            final id = request.url.queryParameters['id']!.substring(3);
            final row = checkpoints.firstWhere((p) => p['id'] == id);
            row['urutan'] = jsonDecode(request.body)['urutan'];
            body = [
              {'id': id},
            ];
          } else if (request.method == 'POST') {
            checkpointAttempts++;
            if (failCheckpoints) {
              code = 400;
              body = {'message': 'test failure', 'code': 'TEST'};
            } else {
              final raw = jsonDecode(request.body);
              if (raw is List) {
                checkpoints = raw
                    .map((row) => Map<String, dynamic>.from(row as Map))
                    .toList();
              } else {
                checkpoints.add({
                  'id': 'stop',
                  ...Map<String, dynamic>.from(raw as Map),
                });
              }
            }
          } else {
            body = checkpoints;
          }
        } else {
          body = [];
        }
        return http.Response(
          jsonEncode(body),
          code,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'rider@example.com',
      password: 'test-password',
    );
  });
  tearDown(() async => Supabase.instance.dispose());

  Future<void> show(WidgetTester tester, {bool readOnly = false}) async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('workspace-preview'),
        child: MaterialApp(
          home: TouringDetailPage(
            touringId: 'tour-1',
            groupId: 'group-1',
            readOnly: readOnly,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openRemoval(WidgetTester tester) async {
    extraParticipants = [
      {
        'id': 'participant-2',
        'user_id': 'other-rider',
        'status': 'confirmed',
        'is_leader': false,
        'is_sweeper': true,
        'attendance': true,
        'profiles': {'nama': 'Peserta belum siap'},
      },
    ];
    requirements = [
      {'id': 'requirement-1'},
    ];
    submissions = [
      {
        'requirement_id': 'requirement-1',
        'user_id': 'rider-test',
        'status': 'approved',
      },
    ];
    await show(tester);
    await tester.scrollUntilVisible(find.text('Peserta'), 120);
    await tester.tap(find.text('Peserta'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Peserta belum siap'), 120);
    await tester.tap(find.byTooltip('Atur peserta').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keluarkan dari touring'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Ketua removes unready participant and readiness is recalculated',
    (tester) async {
      await openRemoval(tester);
      expect(updates, 0);
      await tester.tap(find.text('Keluarkan'));
      await tester.pumpAndSettle();
      expect(extraParticipants.single['status'], 'cancelled');
      expect(extraParticipants.single['is_sweeper'], false);
      expect(extraParticipants.single['attendance'], false);
      expect(find.text('Peserta belum siap'), findsNothing);
      expect(
        find.widgetWithText(FilledButton, 'Mulai Touring'),
        findsOneWidget,
      );
      expect(updates, 1);
      expect(submissions, hasLength(1));
    },
  );

  testWidgets('removal is blocked if touring starts during confirmation', (
    tester,
  ) async {
    await openRemoval(tester);
    status = 'RUNNING';
    await tester.tap(find.text('Keluarkan'));
    await tester.pumpAndSettle();
    expect(updates, 0);
    expect(extraParticipants.single['status'], 'confirmed');
    // RUNNING opens the existing SOS channel for Ketua. Let its deferred
    // disconnect finish on the fake clock after closing the page.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 60));
  });

  testWidgets('removal rechecks Ketua role after confirmation', (tester) async {
    await openRemoval(tester);
    role = 'anggota';
    await tester.tap(find.text('Keluarkan'));
    await tester.pumpAndSettle();
    expect(updates, 0);
    expect(extraParticipants.single['status'], 'confirmed');
  });

  testWidgets('cancelling removal preserves participant and readiness', (
    tester,
  ) async {
    await openRemoval(tester);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(updates, 0);
    expect(extraParticipants.single['status'], 'confirmed');
    expect(find.text('Peserta belum siap'), findsOneWidget);
  });

  testWidgets('Ketua cannot remove own participation from participant menu', (
    tester,
  ) async {
    await show(tester);
    await tester.scrollUntilVisible(find.text('Peserta'), 120);
    await tester.tap(find.text('Peserta'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byTooltip('Atur peserta'), 120);
    await tester.tap(find.byTooltip('Atur peserta'));
    await tester.pumpAndSettle();
    expect(find.text('Keluarkan dari touring'), findsNothing);
  });

  testWidgets(
    'running touring has one map entry and no preparation route shortcut',
    (tester) async {
      status = 'RUNNING';
      role = 'anggota';
      await show(tester);
      expect(find.text('Lihat Peta & Checkpoint'), findsNothing);
      expect(find.text('Lengkapi Rute'), findsNothing);
      expect(find.text('Buka Perjalanan / Live Tracking'), findsOneWidget);
      expect(find.text('Mulai Touring'), findsNothing);
    },
  );
  testWidgets(
    'preparation sections fit a narrow phone and keep participant access',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await show(tester);
      await tester.scrollUntilVisible(find.text('Peserta'), 120);
      await tester.tap(find.text('Peserta'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Undang peserta'), 120);
      expect(find.text('Undang peserta'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('workspace-preview')),
        );
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File('artifacts/touring_workspace_preview.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    },
  );

  testWidgets('creation wizard requires map endpoints before publishing', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: CreateTouringPage(groupId: 'group-1')),
    );
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'Touring akhir pekan',
    );
    await tester.enterText(find.byType(TextFormField).at(1), '5');
    await tester.tap(find.text('Pilih tanggal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(find.text('Rute awal dan tujuan'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), 'Awal');
    await tester.enterText(find.byType(TextFormField).at(1), 'Tujuan');
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(find.text('Pilih titik awal dan tujuan di peta.'), findsOneWidget);
    expect(touringInserts, 0);
  });

  testWidgets('readiness changing during confirmation still prevents start', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Mulai Touring'));
    await tester.pumpAndSettle();
    requirements = [
      {'id': 'new-requirement'},
    ];
    await tester.tap(find.widgetWithText(FilledButton, 'Mulai'));
    await tester.pumpAndSettle();
    expect(updates, 0);
    expect(find.textContaining('syarat disetujui'), findsOneWidget);
  });

  testWidgets('organizer sees missing route before being able to start', (
    tester,
  ) async {
    checkpoints = [];
    await show(tester);
    expect(find.widgetWithText(FilledButton, 'Lengkapi Rute'), findsOneWidget);
    expect(find.text('Mulai Touring'), findsNothing);
    expect(updates, 0);
  });

  testWidgets(
    'waiting member sees travel action automatically after organizer starts',
    (tester) async {
      role = 'anggota';
      await show(tester);
      expect(find.text('Menunggu Ketua memulai'), findsOneWidget);
      status = 'RUNNING';
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.text('Buka Perjalanan / Live Tracking'), findsOneWidget);
      expect(find.text('Lihat Peta & Checkpoint'), findsNothing);
      expect(updates, 0);
    },
  );
  testWidgets('latest route is rechecked before writing RUNNING', (
    tester,
  ) async {
    await show(tester);
    expect(find.widgetWithText(FilledButton, 'Mulai Touring'), findsOneWidget);
    checkpoints = [];
    await tester.tap(find.widgetWithText(FilledButton, 'Mulai Touring'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Mulai'));
    await tester.pumpAndSettle();
    expect(updates, 0);
    expect(find.textContaining('Lengkapi titik awal'), findsOneWidget);
  });
  testWidgets('completed read-only touring shows summary without editing', (
    tester,
  ) async {
    status = 'COMPLETED';
    await show(tester, readOnly: true);
    expect(find.text('Ringkasan Perjalanan'), findsOneWidget);
    expect(find.text('Foto perjalanan'), findsOneWidget);
    expect(find.text('Ekspor laporan PDF'), findsOneWidget);
    expect(find.text('Mulai Touring'), findsNothing);
    expect(find.text('Lengkapi Rute'), findsNothing);
  });
  testWidgets('readiness belongs to Panitia and is shown per participant', (
    tester,
  ) async {
    role = 'panitia';
    requirements = [
      {'id': 'req-1'},
    ];
    await show(tester);
    await tester.tap(find.text('Kesiapan'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Syarat & template kesiapan'),
      180,
    );
    expect(find.text('Syarat & template kesiapan'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Tinjau'), 180);
    expect(find.text('Tinjau'), findsOneWidget);
    expect(find.text('Mulai Touring'), findsNothing);
  });
  test(
    'creation retry finishes same touring and saves two endpoints once',
    () async {
      hasOwner = false;
      checkpoints = [];
      failCheckpoints = true;
      final creation = TouringCreation();
      Future<String> save() => creation.save(
        client: Supabase.instance.client,
        groupId: 'group-1',
        information: {
          'nama_perjalanan': 'Uji',
          'titik_awal': 'Awal',
          'titik_tujuan': 'Tujuan',
          'tanggal': '2026-10-30',
          'kuota_peserta': 5,
        },
        start: const LatLng(-7.8, 112),
        destination: const LatLng(-7.9, 112),
      );
      await expectLater(save(), throwsA(isA<PostgrestException>()));
      expect(creation.touringId, 'tour-1');
      failCheckpoints = false;
      expect(await save(), 'tour-1');
      expect(touringInserts, 1);
      expect(participantInserts, 1);
      expect(checkpointAttempts, 2);
      expect(checkpoints.map((row) => row['urutan']), [1, 2]);
      expect(checkpoints.last['tipe'], 'tujuan');
    },
  );
  test(
    'optional stop is inserted before destination without manual order input',
    () async {
      await insertTouringStop(
        client: Supabase.instance.client,
        touringId: 'tour-1',
        groupId: 'group-1',
        values: {
          'nama_titik': 'Istirahat',
          'tipe': 'rest_area',
          'urutan': 99,
          'latitude': -7.85,
          'longitude': 112,
        },
      );
      final ordered = [...checkpoints]
        ..sort((a, b) => (a['urutan'] as int).compareTo(b['urutan'] as int));
      expect(ordered.map((row) => row['urutan']), [1, 2, 3]);
      expect(ordered[1]['tipe'], 'rest_area');
      expect(ordered.last['tipe'], 'tujuan');
    },
  );

  test('optional checkpoint cannot be inserted after touring starts', () async {
    status = 'RUNNING';
    await expectLater(
      insertTouringStop(
        client: Supabase.instance.client,
        touringId: 'tour-1',
        groupId: 'group-1',
        values: {},
      ),
      throwsStateError,
    );
    expect(updates, 0);
    expect(checkpointAttempts, 0);
  });

  test('non-organizer cannot create touring through new flow', () async {
    role = 'anggota';
    await expectLater(
      TouringCreation().save(
        client: Supabase.instance.client,
        groupId: 'group-1',
        information: {},
        start: const LatLng(0, 0),
        destination: const LatLng(1, 1),
      ),
      throwsStateError,
    );
    expect(touringInserts, 0);
  });
  testWidgets(
    'tour invitation cannot bypass pending private group membership',
    (tester) async {
      privatePending = true;
      await tester.pumpWidget(const MaterialApp(home: JoinGroupPage()));
      await tester.enterText(
        find.byType(TextFormField),
        'liverride://touring/tour-1?kode=ABC123',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Join Grup'));
      await tester.pumpAndSettle();
      expect(find.byType(TouringDetailPage), findsNothing);
      expect(participantInserts, 0);
      expect(find.textContaining('menunggu persetujuan Ketua'), findsOneWidget);
    },
  );
}

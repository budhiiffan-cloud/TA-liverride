import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/position_state.dart';
import 'package:liverride/features/live_tracking/latest_sample_sender.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';

void main() {
  final now = DateTime.now().toUtc();
  Map<String, dynamic> row(DateTime at, [double lat = 0]) => {
    'user_id': 'rider',
    'latitude': lat,
    'longitude': 0.0,
    'updated_at': at.toIso8601String(),
  };
  test('lokasi kedaluwarsa tanpa event baru dan menolak timestamp rusak/masa depan', () {
    final sample = row(now);
    expect(PositionState.fresh(sample, now), isTrue);
    expect(
      PositionState.fresh(sample, now.add(const Duration(seconds: 46))),
      isFalse,
    );
    for (final bad in [
      null,
      'rusak',
      now.add(const Duration(days: 1)).toIso8601String(),
    ]) {
      expect(PositionState.fresh({...sample, 'updated_at': bad}, now), isFalse);
    }
    expect(PositionState.parse({...sample, 'latitude': double.nan}), isNull);
  });
  test('snapshot lama setelah event baru tidak menimpa posisi', () {
    final positions = <String, Map<String, dynamic>>{};
    PositionState.merge(positions, [row(now, 1)]);
    PositionState.merge(positions, [
      row(now.subtract(const Duration(seconds: 10)), 2),
    ]);
    expect(positions['rider']!['latitude'], 1);
    PositionState.merge(positions, [
      row(now.add(const Duration(seconds: 1)), 3),
    ]);
    expect(positions['rider']!['latitude'], 3);
  });
  test('koneksi lambat hanya menyimpan sampel terakhir dan close membatalkan pending', () async {
    final gate = Completer<void>();
    final sent = <int>[];
    final sender = LatestSampleSender<int>(
      send: (v) async {
        sent.add(v);
        if (v == 1) await gate.future;
      },
      onState: (_) {},
    );
    sender.add(1);
    sender.add(2);
    sender.add(3);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(sent, [1, 3]);
    sender.close();
    sender.add(4);
    await Future<void>.delayed(Duration.zero);
    expect(sent, [1, 3]);
  });
  test(
    'retry memulihkan koneksi, berhenti setelah batas dan bersih saat close',
    () async {
      var attempts = 0;
      final states = <String>[];
      final sender = LatestSampleSender<int>(
        send: (_) async {
          if (++attempts < 3) throw StateError('offline');
        },
        onState: states.add,
        delays: const [Duration(milliseconds: 1), Duration(milliseconds: 2)],
      );
      sender.add(1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(attempts, 3);
      expect(states.last, 'Posisi berhasil terkirim');
      sender.close();
      attempts = 0;
      final failed = LatestSampleSender<int>(
        send: (_) async {
          attempts++;
          throw StateError('offline');
        },
        onState: (_) {},
        delays: const [Duration(milliseconds: 1)],
      );
      failed.add(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(attempts, 2);
      failed.close();
      final closed = LatestSampleSender<int>(
        send: (_) async {
          attempts++;
          throw StateError('offline');
        },
        onState: (_) {},
        delays: const [Duration(seconds: 1)],
      );
      closed.add(1);
      await Future<void>.delayed(Duration.zero);
      closed.close();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(attempts, 3);
    },
  );

  final route = List.generate(21, (i) => LatLng(0, i * 0.0001));
  test('perjalanan normal dan mulai di tengah rute', () {
    final match = RouteProgressMatcher(
      route,
      clock: () => now.add(const Duration(seconds: 10)),
    );
    expect(match.update(route[10], now), 10);
    expect(match.update(route[11], now.add(const Duration(seconds: 2))), 11);
    expect(match.update(route[12], now.add(const Duration(seconds: 4))), 12);
  });
  test('lonjakan GPS, keluar jalur dan kembali tidak menghabiskan rute', () {
    final match = RouteProgressMatcher(
      route,
      clock: () => now.add(const Duration(seconds: 10)),
    );
    match.update(route[0], now);
    expect(
      match.update(const LatLng(0, 0.1), now.add(const Duration(seconds: 1))),
      0,
    );
    expect(
      match.update(
        const LatLng(0.002, 0.0001),
        now.add(const Duration(seconds: 3)),
      ),
      0,
    );
    expect(match.update(route[1], now.add(const Duration(seconds: 5))), 1);
    expect(match.update(route[2], now.add(const Duration(seconds: 7))), 2);
  });
  test('rute berputar dan ruas dekat tidak meloncat ke segmen terakhir', () {
    final loop = [
      ...route,
      const LatLng(0.0001, 0.002),
      ...route.reversed.map((p) => LatLng(0.0001, p.longitude)),
      const LatLng(0, 0),
    ];
    final match = RouteProgressMatcher(
      loop,
      clock: () => now.add(const Duration(seconds: 10)),
    );
    match.update(loop.first, now);
    final index = match.update(
      const LatLng(0.00008, 0.0001),
      now.add(const Duration(seconds: 3)),
    );
    expect(index, lessThan(5));
    match.reset();
    // Cold start between two nearby visits is now deliberately ambiguous.
    expect(match.update(route[15], now.add(const Duration(seconds: 6))), 0);
    expect(match.progress, isNull);
    expect(match.journey.ambiguous, isTrue);
  });
  test('persimpangan tidak berpindah ke lintasan yang belum ditempuh', () {
    final crossing = [
      const LatLng(0, 0),
      const LatLng(0, 0.001),
      const LatLng(0.001, 0.001),
      const LatLng(0.001, 0),
      const LatLng(-0.001, 0.001),
    ];
    final match = RouteProgressMatcher(
      crossing,
      clock: () => now.add(const Duration(seconds: 10)),
    );
    match.update(const LatLng(0, 0.0004), now);
    expect(
      match.update(
        const LatLng(0, 0.0005),
        now.add(const Duration(seconds: 2)),
      ),
      0,
    );
  });
}

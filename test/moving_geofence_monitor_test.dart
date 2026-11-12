import 'package:flutter_test/flutter_test.dart';
import 'package:liverride/features/live_tracking/moving_geofence_monitor.dart';

void main() {
  final start = DateTime.utc(2026, 10, 23);
  late MovingGeofenceMonitor monitor;

  setUp(() => monitor = MovingGeofenceMonitor());

  List<GeofenceEvent> tick(
    int seconds, {
    double riderLongitude = 0.012,
    double leaderLongitude = 0,
    bool staleLeader = false,
    bool staleRider = false,
    bool missingRider = false,
  }) {
    final now = start.add(Duration(seconds: seconds));
    return monitor.evaluate(
      now: now,
      leaderId: 'leader',
      participantIds: {'leader', 'rider'},
      positions: {
        'leader': GeofencePosition(
          0,
          leaderLongitude,
          staleLeader ? now.subtract(const Duration(minutes: 2)) : now,
        ),
        if (!missingRider)
          'rider': GeofencePosition(
            0,
            riderLongitude,
            staleRider ? now.subtract(const Duration(minutes: 2)) : now,
          ),
      },
    );
  }

  void trigger() {
    for (var t = 0; t < 30; t += 5) {
      expect(tick(t), isEmpty);
    }
    final events = tick(30);
    expect(events, hasLength(1));
    expect(events.single.userId, 'rider');
    expect(events.single.outside, isTrue);
    expect(events.single.distanceMeters, greaterThan(1000));
  }

  test('peringatan hanya setelah lebih dari 1000 m selama 30 detik', () {
    trigger();
    expect(monitor.activeAlerts.keys, contains('rider'));
  });

  test('jarak di antara 500 dan 1000 m tidak memicu peringatan baru', () {
    for (var t = 0; t <= 60; t += 5) {
      expect(tick(t, riderLongitude: 0.0089), isEmpty);
    }
    expect(monitor.activeAlerts, isEmpty);
  });

  test('pusat mengikuti Leader yang bergerak, bukan checkpoint tetap', () {
    expect(tick(0, riderLongitude: 0), isEmpty);
    for (var t = 5; t < 35; t += 5) {
      expect(tick(t, riderLongitude: 0, leaderLongitude: 0.012), isEmpty);
    }
    expect(
      tick(35, riderLongitude: 0, leaderLongitude: 0.012).single.outside,
      isTrue,
    );
  });

  test('keluar sebentar lalu mendekat membatalkan hitungan 30 detik', () {
    for (var t = 0; t <= 20; t += 5) {
      tick(t);
    }
    expect(tick(25, riderLongitude: 0.006), isEmpty);
    for (var t = 30; t < 60; t += 5) {
      expect(tick(t), isEmpty);
    }
    expect(tick(60), hasLength(1));
  });

  test('tidak spam, kembali aman satu kali, episode baru boleh memperingatkan lagi', () {
    trigger();
    expect(tick(35), isEmpty);
    expect(tick(40), isEmpty);
    final recovery = tick(45, riderLongitude: 0.006);
    expect(recovery.single.outside, isFalse);
    expect(monitor.activeAlerts, isEmpty);
    expect(tick(50, riderLongitude: 0.006), isEmpty);
    for (var t = 55; t < 85; t += 5) {
      expect(tick(t), isEmpty);
    }
    expect(tick(85).single.outside, isTrue);
  });

  test('jarak 950-1000 m tidak membuat alert aktif berkedip', () {
    trigger();
    for (var t = 35; t <= 50; t += 5) {
      expect(tick(t, riderLongitude: 0.0088), isEmpty);
      expect(monitor.activeAlerts, isNotEmpty);
    }
    expect(tick(55, riderLongitude: 0.006).single.outside, isFalse);
  });

  for (final staleLeader in [true, false]) {
    test(
      'GPS ${staleLeader ? 'Leader' : 'rider'} kedaluwarsa mereset hitungan',
      () {
        for (var t = 0; t <= 20; t += 5) {
          tick(t);
        }
        expect(
          tick(25, staleLeader: staleLeader, staleRider: !staleLeader),
          isEmpty,
        );
        for (var t = 30; t < 60; t += 5) {
          expect(tick(t), isEmpty);
        }
        expect(tick(60), hasLength(1));
      },
    );
  }

  test('GPS hilang tidak dianggap sebagai konfirmasi rider kembali', () {
    trigger();
    expect(tick(35, missingRider: true), isEmpty);
    expect(monitor.activeAlerts, isNotEmpty);
    expect(tick(40, staleLeader: true, riderLongitude: 0.006), isEmpty);
    expect(monitor.activeAlerts, isNotEmpty);
    expect(tick(45, riderLongitude: 0.006).single.outside, isFalse);
  });

  test('waktu ketika halaman tertutup tidak dihitung sebagai bukti rider tertinggal', () {
    tick(0);
    tick(5);
    expect(tick(60), isEmpty);
    for (var t = 65; t < 90; t += 5) {
      expect(tick(t), isEmpty);
    }
    expect(tick(90), hasLength(1));
  });

  test(
    'pause menghapus hitungan pending tetapi menjaga alert yang belum pulih',
    () {
      tick(0);
      tick(5);
      monitor.pause();
      for (var t = 10; t < 40; t += 5) {
        expect(tick(t), isEmpty);
      }
      expect(tick(40), hasLength(1));
      monitor.pause();
      expect(monitor.activeAlerts, isNotEmpty);
    },
  );

  test('Leader dan peserta yang sudah tidak confirmed tidak menjadi rider tertinggal', () {
    trigger();
    final now = start.add(const Duration(seconds: 35));
    expect(
      monitor.evaluate(
        now: now,
        leaderId: 'leader',
        participantIds: {'leader'},
        positions: {'leader': GeofencePosition(0, 0, now)},
      ),
      isEmpty,
    );
    expect(monitor.activeAlerts, isEmpty);
  });

  test('koordinat rusak dan timestamp masa depan diabaikan', () {
    for (var t = 0; t <= 40; t += 5) {
      final now = start.add(Duration(seconds: t));
      expect(
        monitor.evaluate(
          now: now,
          leaderId: 'leader',
          participantIds: {'leader', 'rider'},
          positions: {
            'leader': GeofencePosition(0, 0, now),
            'rider': GeofencePosition(double.nan, 0, now),
          },
        ),
        isEmpty,
      );
      expect(
        GeofencePosition(
          0,
          0,
          now.add(const Duration(minutes: 1)),
        ).isFresh(now),
        isFalse,
      );
    }
  });

  test('perubahan Leader menghapus evaluasi terhadap pusat yang lama', () {
    trigger();
    final now = start.add(const Duration(seconds: 35));
    expect(
      monitor.evaluate(
        now: now,
        leaderId: 'new-leader',
        participantIds: {'new-leader', 'rider'},
        positions: {
          'new-leader': GeofencePosition(0, 0.012, now),
          'rider': GeofencePosition(0, 0.012, now),
        },
      ),
      isEmpty,
    );
    expect(monitor.activeAlerts, isEmpty);
  });
}

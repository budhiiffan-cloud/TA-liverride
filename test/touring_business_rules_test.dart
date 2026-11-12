import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:liverride/features/touring/touring_flow.dart';
import 'package:liverride/features/touring/touring_invitation.dart';
import 'package:liverride/features/readiness/readiness_templates.dart';

void main() {
  TouringNextAction next({
    String status = 'OPEN',
    String? role = 'ketua',
    String? participant = 'confirmed',
    bool readOnly = false,
    bool route = true,
    bool leader = true,
    bool ready = true,
    bool ownReady = true,
  }) => touringNextAction(
    status: status,
    role: role,
    participation: participant,
    readOnly: readOnly,
    routeReady: route,
    uniqueLeader: leader,
    allReady: ready,
    ownReady: ownReady,
  );

  test(
    'organizer is guided through route, leader and readiness before start',
    () {
      expect(
        next(route: false, leader: false, ready: false),
        TouringNextAction.route,
      );
      expect(next(leader: false, ready: false), TouringNextAction.participants);
      expect(next(ready: false), TouringNextAction.readiness);
      expect(next(), TouringNextAction.start);
    },
  );
  test(
    'member must join and complete own readiness, waiting list cannot travel',
    () {
      expect(next(role: 'anggota', participant: null), TouringNextAction.join);
      expect(
        next(role: 'anggota', ownReady: false),
        TouringNextAction.checklist,
      );
      expect(next(role: 'anggota'), TouringNextAction.wait);
      expect(
        next(role: 'anggota', participant: 'waiting_list'),
        TouringNextAction.wait,
      );
      expect(
        next(status: 'RUNNING', participant: 'waiting_list'),
        TouringNextAction.none,
      );
      expect(next(status: 'RUNNING'), TouringNextAction.travel);
    },
  );
  test('history, cancelled and read-only screens never expose mutations', () {
    for (final status in ['COMPLETED', 'CANCELLED']) {
      expect(next(status: status), TouringNextAction.none);
    }
    expect(next(readOnly: true), TouringNextAction.none);
    expect(next(status: 'RUNNING', readOnly: true), TouringNextAction.none);
    expect(next(role: 'panitia'), TouringNextAction.wait);
  });
  test('start route validation rejects missing or invalid coordinates', () {
    expect(touringRouteReady([]), isFalse);
    expect(
      touringRouteReady([
        {'latitude': 0, 'longitude': 0},
      ]),
      isFalse,
    );
    expect(
      touringRouteReady([
        {'latitude': 0, 'longitude': 0},
        {'latitude': double.nan, 'longitude': 0},
      ]),
      isFalse,
    );
    expect(
      touringRouteReady([
        {'latitude': 0, 'longitude': 0},
        {'latitude': 95, 'longitude': 0},
      ]),
      isFalse,
    );
    expect(
      touringRouteReady([
        {'latitude': -7.8, 'longitude': 112},
        {'latitude': -7.9, 'longitude': 112.1},
      ]),
      isTrue,
    );
  });
  test('invitation preserves touring ID and group code without accepting arbitrary links', () {
    final text = const TouringInvitation('ABC123', 'tour-1').encode();
    final parsed = TouringInvitation.parse(text)!;
    expect(parsed.groupCode, 'ABC123');
    expect(parsed.touringId, 'tour-1');
    expect(TouringInvitation.parse(' abc123 ')!.touringId, isNull);
    for (final value in [
      'https://example.com/tour-1?kode=ABC123',
      'liverride://touring/a/b?kode=ABC123',
      'liverride://touring/a?kode=X',
      'garbage',
    ]) {
      expect(TouringInvitation.parse(value), isNull);
    }
  });
  test(
    'readiness templates reuse definitions without copying approvals or IDs',
    () async {
      SharedPreferences.setMockInitialValues({});
      await ReadinessTemplates.save('panitia-a', 'Akhir pekan', [
        {
          'id': 'old-id',
          'touring_id': 'old-tour',
          'nama_syarat': 'Helm',
          'tipe': 'boolean',
          'status': 'approved',
          'reviewed_by': 'someone',
        },
      ]);
      final templates = await ReadinessTemplates.load('panitia-a');
      final row = (templates.single['requirements'] as List).single as Map;
      expect(row['nama_syarat'], 'Helm');
      expect(row.containsKey('id'), isFalse);
      expect(row.containsKey('status'), isFalse);
      expect(row.containsKey('reviewed_by'), isFalse);
      expect(await ReadinessTemplates.load('panitia-b'), isEmpty);
      await ReadinessTemplates.save('panitia-a', 'akhir pekan', [
        {'nama_syarat': 'Jaket', 'tipe': 'boolean'},
      ]);
      expect(await ReadinessTemplates.load('panitia-a'), hasLength(1));
    },
  );
}

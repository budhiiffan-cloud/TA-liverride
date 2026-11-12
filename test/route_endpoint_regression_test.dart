import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';
import 'package:liverride/features/live_tracking/route_tracking_sessions.dart';
import 'package:liverride/features/route_plan/route_journey_presentation.dart';

void main() {
  const route = [LatLng(0, 0), LatLng(0, 0.0018), LatLng(0, 0.0036)];
  final epoch = DateTime.utc(2026, 10, 26);
  late DateTime now;
  late RouteProgressMatcher matcher;
  setUp(() {
    now = epoch;
    matcher = RouteProgressMatcher(route, clock: () => now);
  });
  void send(double meters, int seconds, {double offset = 0}) {
    now = epoch.add(Duration(seconds: seconds));
    matcher.update(LatLng(offset / 111195, meters / 111195), now, accuracy: 5);
  }

  test('42m beyond endpoint cannot consume the whole unobserved route', () {
    for (var seconds = 0; seconds <= 6; seconds += 2) {
      send(442, seconds);
    }
    expect(matcher.progress, isNull);
    expect(matcher.status, isNot(RouteTravelStatus.onRoute));
    expect(matcher.journey.confirmed, isEmpty);
  });

  test('stationary fixes near start correct an unconfirmed old endpoint', () {
    matcher.update(route.last, now);
    matcher.markUnavailable();
    send(20, 46);
    send(20, 48);
    expect(matcher.progress!.meters, matcher.geometry.length);
    send(20, 50);
    expect(matcher.status, RouteTravelStatus.onRoute);
    expect(matcher.progress!.meters, closeTo(20, 1));
    expect(matcher.journey.confirmed, isEmpty);
    final blue = RouteJourneyPresentation(matcher.journey).lines
        .singleWhere((line) => line.lineColor == '#1565C0');
    expect(blue.geometry!.first, matcher.progress!.position);
    expect(blue.geometry!.last, route.last);
  });

  test('one start fix cannot erase a previously accepted endpoint', () {
    matcher.update(route.last, now);
    matcher.markUnavailable();
    send(20, 46);
    expect(matcher.progress!.meters, matcher.geometry.length);
    expect(matcher.status, RouteTravelStatus.matching);
  });

  test('stationary correction must not erase confirmed travel', () {
    send(250, 0);
    send(280, 2);
    expect(matcher.journey.confirmed, isNotEmpty);
    matcher.markUnavailable();
    send(20, 46);
    send(20, 48);
    send(20, 50);
    expect(matcher.progress!.meters, closeTo(280, 1));
    expect(matcher.journey.confirmed, isNotEmpty);
  });

  test('actual middle and nearby destination acquisition remain supported', () {
    send(180, 0, offset: 40);
    expect(matcher.progress!.meters, closeTo(180, 1));
    expect(matcher.status, RouteTravelStatus.onRoute);
    matcher.reset();
    send(400, 2, offset: 10);
    expect(matcher.status, RouteTravelStatus.onRoute);
    expect(matcher.progress!.meters, closeTo(400, 1));
  });

  test('same run resumes, changed start time creates a fresh matcher', () {
    final sessions = RouteTrackingSessions();
    final old = sessions.open(
      'user',
      'tour',
      route,
      clock: () => now,
      startedAt: epoch,
    );
    old.update(route.last, now);
    expect(sessions.open('user', 'tour', route, startedAt: epoch), same(old));
    final fresh = sessions.open(
      'user',
      'tour',
      route,
      startedAt: epoch.add(const Duration(days: 1)),
    );
    expect(fresh, isNot(same(old)));
    expect(fresh.progress, isNull);
  });
}

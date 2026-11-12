import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:liverride/features/live_tracking/route_progress_matcher.dart';

void main() {
  final epoch = DateTime.utc(2026, 10, 25);
  late DateTime now;
  late RouteProgressMatcher matcher;
  void send(double meters, int seconds, {double offset = 0}) {
    now = epoch.add(Duration(seconds: seconds));
    matcher.update(LatLng(offset / 111195, meters / 111195), now);
  }

  setUp(() {
    now = epoch;
    matcher = RouteProgressMatcher(const [
      LatLng(0, 0),
      LatLng(0, 0.0036),
    ], clock: () => now);
  });

  test('accepted 40m corridor recovers after GPS interruption', () {
    send(100, 0, offset: 40);
    expect(matcher.status, RouteTravelStatus.onRoute);
    matcher.markUnavailable();
    send(110, 2, offset: 40);
    send(115, 4, offset: 40);
    expect(matcher.status, isNot(RouteTravelStatus.onRoute));
    send(120, 6, offset: 40);
    expect(matcher.status, RouteTravelStatus.onRoute);
    // Corridor acceptance is not proof that this road was traveled.
    expect(matcher.journey.confirmed, isEmpty);
  });

  test('small advance after 16s gap can recover while stopped', () {
    send(100, 0, offset: 40);
    send(120, 16);
    expect(matcher.status, RouteTravelStatus.matching);
    send(120, 18);
    send(120, 20);
    expect(matcher.status, RouteTravelStatus.onRoute);
    expect(matcher.progress!.meters, closeTo(120, 1));
  });

  test(
    'near destination stationary recovery tolerates small backward noise',
    () {
      send(390, 0, offset: 40);
      send(388, 16);
      send(390, 18);
      send(389, 20);
      expect(matcher.status, RouteTravelStatus.onRoute);
      expect(matcher.progress!.meters, greaterThanOrEqualTo(390));
    },
  );

  test(
    'irregular riding samples above 75m confirm only their observed chain',
    () {
      send(0, 0);
      send(100, 7);
      send(210, 16);
      expect(matcher.progress!.meters, 0);
      send(320, 24);
      expect(matcher.status, RouteTravelStatus.onRoute);
      expect(matcher.journey.confirmed, hasLength(1));
      expect(matcher.journey.confirmed.single.start, closeTo(100, 1));
      expect(matcher.journey.confirmed.single.end, closeTo(320, 1));
    },
  );

  test(
    'recovery evidence survives realistic jitter and 22s sample spacing',
    () {
      send(100, 0);
      matcher.markUnavailable();
      send(120, 2);
      send(114, 24);
      send(118, 46);
      expect(matcher.status, RouteTravelStatus.onRoute);
      expect(matcher.journey.confirmed, isEmpty); // No bridge across >15s gaps.
    },
  );

  test(
    'small reverse projection noise preserves consistent recovery evidence',
    () {
      send(100, 0);
      matcher.markUnavailable();
      send(120, 2);
      send(114, 4);
      send(118, 6);
      expect(matcher.status, RouteTravelStatus.onRoute);
      expect(matcher.progress!.meters, closeTo(118, 1));
    },
  );

  test('nearby backward correction clips disproven confirmed history', () {
    send(140, 0);
    send(150, 2);
    expect(matcher.journey.confirmed, hasLength(1));
    matcher.markUnavailable();
    send(110, 4);
    send(120, 6);
    send(130, 8);
    expect(matcher.status, RouteTravelStatus.onRoute);
    expect(matcher.progress!.meters, closeTo(130, 1));
    expect(
      matcher.journey.confirmed.every((r) => r.end <= matcher.progress!.meters),
      isTrue,
    );
  });

  test('one spike cannot advance stage; invalid GPS breaks recovery proof', () {
    matcher = RouteProgressMatcher(const [
      LatLng(0, 0),
      LatLng(0, 0.0036),
      LatLng(0, 0),
    ], clock: () => now);
    send(400, 0);
    expect(matcher.journey.activeStage, 0);
    send(370, 2);
    expect(matcher.journey.activeStage, 0);
    matcher.update(const LatLng(double.nan, 0), now);
    send(360, 4);
    send(350, 6);
    expect(matcher.journey.activeStage, 0);
    send(340, 8);
    expect(matcher.journey.activeStage, 1);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:liverride/features/splash/animated_splash_screen.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('splash berjalan lalu berpindah ke halaman berikutnya', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: SplashGate(next: Text('HALAMAN BERIKUT'))),
    );
    expect(find.text('HALAMAN BERIKUT'), findsNothing);
    expect(find.byType(AnimatedSplashScreen), findsOneWidget);

    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 450));
    }
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('HALAMAN BERIKUT'), findsOneWidget);
    expect(find.byType(AnimatedSplashScreen), findsNothing);
  });

  testWidgets('ketuk melewati splash', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: SplashGate(next: Text('HALAMAN BERIKUT'))),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(AnimatedSplashScreen));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('HALAMAN BERIKUT'), findsOneWidget);
  });
}

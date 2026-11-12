import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liverride/features/groups/delete_group_dialog.dart';

void main() {
  Future<void> open(WidgetTester tester, ValueChanged<bool?> onResult) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => onResult(
                await showDialog<bool>(
                  context: context,
                  builder: (_) =>
                      const DeleteGroupDialog(groupName: 'Rombongan'),
                ),
              ),
              child: const Text('Buka'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('delete stays disabled until five seconds; never auto deletes', (
    tester,
  ) async {
    bool? result;
    await open(tester, (value) => result = value);
    expect(find.text('Hapus Grup (5s)'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Hapus Grup (1s)'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    expect(result, isNull);
    await tester.tap(find.text('Hapus Grup'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  testWidgets(
    'cancel works immediately; reopening resets timer and disposes old timer',
    (tester) async {
      bool? result;
      await open(tester, (value) => result = value);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
      await tester.pump(const Duration(seconds: 6));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Buka'));
      await tester.pump();
      expect(find.text('Hapus Grup (5s)'), findsOneWidget);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
    },
  );
}

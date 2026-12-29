import 'dart:async';
import 'dart:convert';

import 'package:calico/device.dart';
import 'package:calico/ledger.dart';
import 'package:calico/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixture = Ledger('Mira', const Account('Cash', 425500));

  test('Rejects malformed backup ledgers consistently', () {
    for (final override in <Map<String, dynamic>>[
      {'accounts': []},
      {
        'accounts': [
          {'name': ' ', 'opening': 0},
        ],
      },
      {
        'categories': ['Food', ' food '],
      },
      {'next': 0},
      {
        'through': {'71': '2026-12-01T00:00:00.000'},
      },
      {'entries': 'invalid'},
    ]) {
      final payload = jsonDecode(fixture.encode()) as Map<String, dynamic>;
      expect(
        () => Ledger.decode(jsonEncode({...payload, ...override})),
        throwsFormatException,
        reason: '$override',
      );
    }
    expect(Ledger.decode(fixture.encode()).balance, fixture.balance);
  });

  Future<void> launch(
    WidgetTester tester,
    Future<Object?> Function(String method) handle,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      device,
      (call) => handle(call.method),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        device,
        null,
      ),
    );
    await tester.pumpWidget(const CalicoApp());
    await tester.pumpAndSettle();
  }

  testWidgets('Export result appears on the lock screen after the picker', (
    tester,
  ) async {
    final export = Completer<bool>();
    await launch(
      tester,
      (method) async => switch (method) {
        'status' => {'exists': true, 'enabled': false, 'supported': false},
        'unlock' => fixture.encode(),
        'export' => export.future,
        _ => null,
      },
    );
    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accounts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Encrypted backup'));
    await tester.tap(find.text('Encrypted backup'));
    await tester.pumpAndSettle();
    for (final field in find.byType(TextFormField).evaluate().toList()) {
      await tester.enterText(
        find.byWidget(field.widget),
        'sample password 123',
      );
    }
    await tester.tap(find.text('Choose destination'));
    await tester.pumpAndSettle();
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    export.complete(true);
    await tester.pump();
    expect(find.text('Encrypted backup saved'), findsNothing);
    await tester.pump(const Duration(minutes: 1));
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(find.text('Unlock'), findsOneWidget);
    expect(find.text('Encrypted backup saved'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Verifying leaves the current ledger untouched', (tester) async {
    var writes = 0;
    await launch(tester, (method) async {
      switch (method) {
        case 'status':
          return {'exists': true, 'enabled': false, 'supported': false};
        case 'unlock':
          return fixture.encode();
        case 'verifyBackup':
          return Ledger(
            'A different account',
            const Account('Bank', 5),
          ).encode();
        case 'save':
        case 'create':
          writes++;
          return true;
        default:
          return null;
      }
    });
    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Accounts'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Verify a backup'));
    await tester.tap(find.text('Verify a backup'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).last,
      'sample password 123',
    );
    await tester.tap(find.text('Choose file'));
    await tester.pumpAndSettle();
    expect(
      find.text('Backup verified. Your ledger was not changed.'),
      findsOneWidget,
    );
    expect(writes, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Interrupted backup notice waits until the opening finishes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      device,
      (call) async => switch (call.method) {
        'status' => {'exists': true, 'enabled': false, 'supported': false},
        'takeInterruptedBackup' => true,
        _ => null,
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        device,
        null,
      ),
    );
    await tester.pumpWidget(const CalicoApp());
    await tester.pump();
    await tester.pump();
    expect(find.text('Skip intro'), findsOneWidget);
    expect(
      find.text('Backup operation interrupted. Please try again.'),
      findsNothing,
    );
    await tester.tap(find.text('Skip intro'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text('Backup operation interrupted. Please try again.'),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

import 'package:calico/device.dart';
import 'package:calico/main.dart';
import 'package:calico/ledger.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'biometrics are offered on open, and cancellation leaves PIN available',
    (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      var biometricRequests = 0;
      messenger.setMockMethodCallHandler(device, (call) async {
        if (call.method == 'biometric') {
          expect(call.arguments, 'unlock');
          biometricRequests++;
          return null;
        }
        return switch (call.method) {
          'status' => {'exists': true, 'enabled': true, 'supported': true},
          'unlock' => throw PlatformException(code: 'locked', details: 119000),
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await tester.pumpWidget(const CalicoApp());
      await tester.pumpAndSettle();

      Future<void> tap(String label) async {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      expect(biometricRequests, 1);
      final field = find.byType(TextField);
      await tester.enterText(field, '123456');
      await tap('Use biometrics');
      expect(biometricRequests, 2);
      expect(tester.widget<TextField>(field).controller!.text, '123456');
      expect(find.text('Use your PIN to unlock.'), findsNothing);
      expect(find.text('Biometrics unavailable. Use your PIN.'), findsNothing);
      await tap('Unlock');
      expect(
        find.text('Too many attempts. Try again in 2 minutes.'),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    },
  );

  testWidgets('payment review waits for unlock and opens the selected draft', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final messenger = tester.binding.defaultBinaryMessenger;
    String? pending = 'selected';
    String? savedDraft;
    Ledger? lastSaved;
    final ledger = Ledger('Demo', Account('Cash', 0)).encode();
    final received = DateTime.now().millisecondsSinceEpoch;
    messenger.setMockMethodCallHandler(device, (call) async {
      switch (call.method) {
        case 'status':
          return {'exists': true, 'enabled': false, 'supported': false};
        case 'unlock':
          return ledger;
        case 'takePaymentReview':
          final id = pending;
          pending = null;
          return id;
        case 'smsDrafts':
          return [
            {'id': 'newer', 'amount': -3500, 'received': received},
            if (savedDraft == null)
              {
                'id': 'selected',
                'amount': -1250,
                'received': received,
                'counterparty': 'Corner Shop',
              },
          ];
        case 'save':
          final raw = call.arguments;
          if (raw is Map) savedDraft = raw['smsId'] as String?;
          lastSaved = Ledger.decode(
            raw is Map ? raw['ledger'] as String : raw as String,
          );
          return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));

    await tester.pumpWidget(const CalicoApp());
    await tester.pumpAndSettle();
    expect(pending, 'selected');
    expect(find.text('Corner Shop'), findsNothing);
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();

    expect(pending, isNull);
    expect(find.text('Review bank alert'), findsOneWidget);
    expect(find.text('Corner Shop'), findsWidgets);
    final track = find.text('Track repayment');
    await tester.ensureVisible(track);
    await tester.tap(track);
    await tester.pumpAndSettle();
    final save = find.text('Save entry');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(savedDraft, 'selected');
    expect(lastSaved!.entries.single.repayment, Repayment.awaiting);
    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repayments'));
    await tester.pumpAndSettle();
    final mark = find.text('Mark as repaid');
    await tester.ensureVisible(mark);
    await tester.tap(mark);
    await tester.pumpAndSettle();
    expect(lastSaved!.entries.single.repayment, Repayment.repaid);
    expect(lastSaved!.entries.single.amount, -1250);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'screen actions support empty inbox, filtered search and month jumps',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 670));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );

      final now = DateTime.now();
      final book = Ledger('Demo', const Account('Cash', 0));
      book.nextId = 3;
      book.entries.addAll([
        Entry(
          id: 1,
          account: 'Cash',
          category: 'Food',
          amount: -1250,
          note: 'Corner Shop',
          date: DateTime(now.year, now.month, 1),
        ),
        Entry(
          id: 2,
          account: 'Cash',
          category: 'Travel',
          amount: -3500,
          note: 'Corner Taxi',
          date: DateTime(now.year, now.month, 1),
        ),
      ]);
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(device, (call) async {
        return switch (call.method) {
          'status' => {'exists': true, 'enabled': false, 'supported': false},
          'unlock' => book.encode(),
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(const CalicoApp());
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '123456');
      await tap(find.text('Unlock'));
      await tap(find.byTooltip('Payment inbox'));
      expect(find.text('No UPI payment alerts to review.'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tap(find.text('Activity'));
      await tap(find.byTooltip('Search Activity'));
      await tester.enterText(find.byType(TextField), 'CORNER');
      await tester.pumpAndSettle();
      expect(find.text('Corner Shop'), findsOneWidget);
      expect(find.text('Corner Taxi'), findsOneWidget);

      await tap(find.byTooltip('Filter Activity'));
      final maximum = find.widgetWithText(TextFormField, 'Maximum amount (₹)');
      await tester.ensureVisible(maximum);
      await tester.enterText(maximum, '20');
      await tap(find.text('Apply filters'));
      expect(find.text('Corner Shop'), findsOneWidget);
      expect(find.text('Corner Taxi'), findsNothing);
      expect(find.byTooltip('Filter Activity, 1 active'), findsOneWidget);

      await tap(find.text('Corner Shop'));
      expect(find.text('Transaction details'), findsOneWidget);
      expect(find.byIcon(Icons.restaurant_rounded), findsOneWidget);
      expect(find.text('Expense'), findsOneWidget);
      await tap(find.byTooltip('Edit transaction'));
      expect(find.byType(TextFormField), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Filter Activity, 1 active'), findsOneWidget);

      await tap(find.text('Reports'));
      await tap(find.byTooltip('Choose report month'));
      final selected = now.month == 1 ? 1 : now.month - 1;
      await tap(find.text(months[selected - 1]));
      expect(
        find.text(monthName(DateTime(now.year, selected))),
        findsOneWidget,
      );
      expect(find.byTooltip('Previous month'), findsOneWidget);
      expect(find.byTooltip('Lock Calico'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final action in ['expense', 'income', 'inbox']) {
    testWidgets('widget $action waits for Calico unlock', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final messenger = tester.binding.defaultBinaryMessenger;
      final ledger = Ledger('Demo', const Account('Cash', 0)).encode();
      String? pending = action;
      messenger.setMockMethodCallHandler(device, (call) async {
        switch (call.method) {
          case 'status':
            return {'exists': true, 'enabled': false, 'supported': false};
          case 'unlock':
            return ledger;
          case 'takeWidgetAction':
            final route = pending;
            pending = null;
            return route;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(device, null));
      await tester.pumpWidget(const CalicoApp());
      await tester.pumpAndSettle();

      expect(pending, action);
      expect(find.text('New transaction'), findsNothing);
      expect(find.text('No UPI payment alerts to review.'), findsNothing);
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();

      expect(pending, isNull);
      if (action == 'inbox') {
        expect(find.text('No UPI payment alerts to review.'), findsOneWidget);
      } else {
        expect(find.text('New transaction'), findsOneWidget);
        final type = tester.widget<SegmentedButton<bool>>(
          find.byType(SegmentedButton<bool>),
        );
        expect(type.selected, {action == 'income'});
        expect(find.text(action == 'income' ? 'Salary' : 'Food'), findsWidgets);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final compact in [false, true]) {
    testWidgets(
      'Calico account, entry, reports and relock at ${compact ? 'large' : 'regular'} text',
      (tester) async {
        await tester.binding.setSurfaceSize(
          compact ? const Size(320, 670) : const Size(390, 844),
        );
        addTearDown(() => tester.binding.setSurfaceSize(null));
        tester.platformDispatcher.textScaleFactorTestValue = compact ? 1.8 : 1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        String? saved;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
          call,
        ) async {
          switch (call.method) {
            case 'status':
              return {
                'exists': saved != null,
                'enabled': false,
                'supported': true,
              };
            case 'create':
              saved = call.arguments['ledger'];
              return true;
            case 'save':
              saved = call.arguments as String;
              return true;
            case 'unlock':
              return call.arguments == '543210' ? saved : null;
            default:
              return null;
          }
        });
        Future<void> tap(Finder finder) async {
          await tester.pumpAndSettle();
          await tester.ensureVisible(finder.first);
          await tester.pumpAndSettle();
          await tester.tap(finder.first);
          await tester.pumpAndSettle();
        }

        await tester.pumpWidget(const CalicoApp());
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(0), 'Demo');
        await tester.enterText(find.byType(TextField).at(2), '1,00,000');
        await tester.enterText(find.byType(TextField).at(3), '543210');
        await tester.enterText(find.byType(TextField).at(4), '543210');
        await tap(find.text('Create account'));
        expect(find.text('₹1,00,000'), findsOneWidget);
        await tap(find.text(compact ? 'Add' : 'Add entry'));
        await tester.enterText(find.byType(TextFormField).first, '125.50');
        await tap(find.text('Save entry'));
        expect(Ledger.decode(saved!).balance, 9987450);
        await tap(find.text('Reports'));
        expect(find.text('Net cash flow'), findsOneWidget);
        await tap(find.text('Accounts'));
        await tap(find.text('Add account'));
        await tester.enterText(find.byType(TextFormField).first, 'Bank');
        await tap(find.widgetWithText(FilledButton, 'Add account'));
        expect(Ledger.decode(saved!).accounts.length, 2);
        await tap(find.byTooltip('Lock Calico'));
        expect(find.text('Unlock'), findsOneWidget);
        await tester.enterText(find.byType(TextField).first, '543210');
        await tap(find.text('Unlock'));
        expect(find.text('₹99,874.50'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('shared expense split excludes own share and tracks names', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    String? saved;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
      call,
    ) async {
      switch (call.method) {
        case 'status':
          return {'exists': true, 'enabled': false, 'supported': false};
        case 'load':
          return saved;
        case 'save':
          final raw = call.arguments;
          saved = raw is Map ? raw['ledger'] as String : raw as String;
          return true;
        case 'hasPin':
          return saved != null;
        case 'setPin':
          return true;
        case 'unlock':
          return saved;
        default:
          return null;
      }
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        device,
        null,
      ),
    );

    final ledger = Ledger('Demo', const Account('Cash', 50000));
    saved = ledger.encode();

    await tester.pumpWidget(const CalicoApp());
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add entry'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, '1000');
    await tester.pumpAndSettle();

    final track = find.text('Track repayment');
    await tester.ensureVisible(track);
    await tester.tap(track);
    await tester.pumpAndSettle();

    final split2 = find.text('Split 2');
    await tester.ensureVisible(split2);
    await tester.tap(split2);
    await tester.pumpAndSettle();

    expect(find.text('Your share: ₹500 · Others owe: ₹500'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Person 1 (optional)'),
      'Rohan',
    );
    await tester.pumpAndSettle();

    final save = find.text('Save entry');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    final savedBook = Ledger.decode(saved!);
    expect(savedBook.entries.single.ownShareAmount, 50000);
    expect(savedBook.entries.single.outstandingAmount, 50000);
    expect(savedBook.entries.single.shares.single.name, 'Rohan');

    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Repayments'));
    await tester.pumpAndSettle();

    expect(find.text('₹500'), findsWidgets);
    expect(find.text('Rohan'), findsOneWidget);
    expect(find.text('Your share ₹500 · Owed ₹500'), findsOneWidget);

    final mark = find.text('Mark as repaid');
    await tester.ensureVisible(mark);
    await tester.tap(mark);
    await tester.pumpAndSettle();

    expect(Ledger.decode(saved!).entries.single.repayment, Repayment.repaid);
    expect(Ledger.decode(saved!).entries.single.outstandingAmount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('guest setup skips form and Settings opens from Home tab', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    String? saved;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
      call,
    ) async {
      switch (call.method) {
        case 'status':
          return {'exists': saved != null, 'enabled': false, 'supported': false};
        case 'load':
          return saved;
        case 'create':
          final args = call.arguments as Map;
          saved = args['ledger'] as String;
          return true;
        default:
          return null;
      }
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        device,
        null,
      ),
    );

    await tester.pumpWidget(const CalicoApp());
    await tester.pumpAndSettle();

    expect(find.text('Continue with Google'), findsOneWidget);
    final guestBtn = find.text('Skip & continue as guest');
    await tester.ensureVisible(guestBtn);
    await tester.tap(guestBtn);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), '123456');
    await tester.enterText(find.byType(TextFormField).at(1), '123456');
    await tester.tap(find.text('Start as guest'));
    await tester.pumpAndSettle();

    expect(Ledger.decode(saved!).owner, 'Guest');
    expect(find.byTooltip('Settings'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Google Drive backup'), findsOneWidget);
    expect(find.text('Not signed in · Data stays on this device'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Google sign-in on setup offers Drive restore or finishes setup', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    String? saved;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
      call,
    ) async {
      switch (call.method) {
        case 'status':
          return {'exists': saved != null, 'enabled': false, 'supported': false};
        case 'driveSignIn':
          return 'alex@example.com';
        case 'driveListBackups':
          return [
            {'id': 'file1', 'name': 'calico-2026-12-30.cal2'},
          ];
        case 'create':
          final args = call.arguments as Map;
          saved = args['ledger'] as String;
          return true;
        default:
          return null;
      }
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        device,
        null,
      ),
    );

    await tester.pumpWidget(const CalicoApp());
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Without Google Sign-In, your data stays on this device'),
      findsOneWidget,
    );
    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();

    expect(find.text('Restore calico-2026-12-30.cal2'), findsOneWidget);
    await tester.tap(find.text('Start fresh instead'));
    await tester.pumpAndSettle();

    expect(find.text('Finish setup'), findsWidgets);
    expect(find.text('Alex'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(3), '123456');
    await tester.enterText(find.byType(TextField).at(4), '123456');
    await tester.tap(find.widgetWithText(FilledButton, 'Finish setup'));
    await tester.pumpAndSettle();

    expect(Ledger.decode(saved!).owner, 'Alex');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

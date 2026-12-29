import 'package:calico/companion/calico_companion.dart';
import 'package:calico/companion/banner_snowfall.dart';
import 'package:calico/device.dart';
import 'package:calico/ledger.dart';
import 'package:calico/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cat = find.byType(CalicoCompanion);
  final skip = find.text('Skip intro');
  final snow = find.byKey(const ValueKey('Christmas snowfall'));
  CalicoAction? active(WidgetTester tester) =>
      tester.state<CalicoCompanionState>(cat.last).activeAction;

  Future<void> launch(
    WidgetTester tester, {
    bool reduced = false,
    Ledger? seed,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    if (reduced) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }
    var data = (seed ?? Ledger('Mira', const Account('Cash', 250000))).encode();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (
      call,
    ) async {
      switch (call.method) {
        case 'status':
          return {'exists': true, 'enabled': false, 'supported': false};
        case 'unlock':
          return call.arguments == '123456' ? data : null;
        case 'save':
          if ((call.arguments as String).contains('No save')) {
            throw PlatformException(code: 'failed');
          }
          data = call.arguments as String;
      }
      return null;
    });
    await tester.pumpWidget(const CalicoApp());
    await tester.pump();
    await tester.pump();
  }

  Future<void> unlock(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Total balance'), findsOneWidget);
  }

  // The visible snowfall intentionally keeps scheduling frames. Advance the
  // bounded page transitions and reactions directly.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await settle(tester);
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets(
    'Opening lands on access, replay returns to Home, lock cancels playback',
    (tester) async {
      await launch(tester);
      expect(skip, findsOneWidget);
      expect(snow, findsNothing);
      expect(find.text('Total balance'), findsNothing);
      for (final ms in [320, 350, 410, 180, 340, 500, 440, 530, 540]) {
        await tester.pump(Duration(milliseconds: ms));
        expect(tester.takeException(), isNull);
      }
      expect(skip, findsNothing);
      expect(snow, findsOneWidget);
      expect(find.text('Unlock').hitTestable(), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(snow, findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '111111');
      await tester.tap(find.text('Unlock'));
      await tester.pump();
      expect(active(tester), CalicoAction.retry);
      await unlock(tester);
      expect(active(tester), CalicoAction.wave);
      await settle(tester);
      await tester.pump(const Duration(seconds: 45));
      expect(active(tester), isNull);
      expect(cat, findsOneWidget);
      await tester.tap(cat);
      await tester.pump();
      expect(active(tester), CalicoAction.wave);
      await tap(tester, 'Accounts');
      expect(snow, findsNothing);
      await tester.tap(find.byTooltip('Settings'));
      await settle(tester);
      await tester.scrollUntilVisible(
        find.text('Replay opening'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, 'Replay opening');
      expect(skip, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 3010));
      expect(find.text('Total balance'), findsOneWidget);
      await settle(tester);
      expect(skip, findsNothing);
      await tap(tester, 'Accounts');
      await tester.tap(find.byTooltip('Settings'));
      await settle(tester);
      await tester.scrollUntilVisible(
        find.text('Replay opening'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, 'Replay opening');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(find.text('Unlock'), findsOneWidget);
      expect(skip, findsNothing);
      expect(find.text('Total balance'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Only committed actions trigger the corresponding ledger reaction',
    (tester) async {
      await launch(tester);
      await tester.tap(skip);
      await settle(tester);
      await unlock(tester);
      await settle(tester);

      await tap(tester, 'Add entry');
      await tester.enterText(find.byType(TextFormField).first, '120');
      await tester.enterText(find.byType(TextFormField).last, 'No save');
      await tap(tester, 'Save entry');
      expect(active(tester), isNull);
      expect(find.text('Save failed. Please try again.'), findsOneWidget);
      expect(find.text('Entry couldn’t be saved'), findsOneWidget);
      Navigator.of(tester.element(find.text('Save entry'))).pop();
      await settle(tester);
      expect(active(tester), isNull);

      await tap(tester, 'Add entry');
      await tester.enterText(find.byType(TextFormField).first, '120');
      await tap(tester, 'Save entry');
      expect(find.text('Entry saved'), findsOneWidget);
      expect(find.text('Entry couldn’t be saved'), findsNothing);
      await tap(tester, 'Add entry');
      await tap(tester, 'Income');
      await tester.enterText(find.byType(TextFormField).first, '300');
      await tap(tester, 'Save entry');
      expect(find.text('Entry saved'), findsOneWidget);
      await tap(tester, 'Activity');
      await tap(tester, 'Salary');
      await tester.tap(find.byTooltip('Edit transaction'));
      await settle(tester);
      await tester.enterText(find.byType(TextFormField).first, '400');
      await tap(tester, 'Save changes');
      expect(find.text('Entry updated'), findsOneWidget);
      await tap(tester, 'Salary');
      await tester.tap(find.byTooltip('Edit transaction'));
      await settle(tester);
      await tap(tester, 'Delete entry');
      await tap(tester, 'Delete');
      expect(active(tester), CalicoAction.bow);
      await tap(tester, 'Reports');
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pump();
      expect(active(tester), CalicoAction.inspect);
      await tester.tap(find.byTooltip('More actions'));
      await settle(tester);
      await tap(tester, 'Ask Calico');
      await tap(tester, 'What did I spend?');
      expect(active(tester), CalicoAction.answer);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Recurring expenses are acknowledged once after catch-up', (
    tester,
  ) async {
    final now = DateTime.now();
    final seedDate = DateTime(now.year, now.month - 2);
    final seed = Ledger('Mira', const Account('Cash', 250000));
    seed.put(
      Entry(
        id: seed.nextId,
        account: 'Cash',
        category: 'Bills',
        note: 'Monthly bill',
        amount: -1500,
        date: seedDate,
        monthly: true,
      ),
      seedDate,
    );
    await launch(tester, reduced: true, seed: seed);
    await unlock(tester);
    expect(find.text('2 recurring expenses posted'), findsOneWidget);
    await tester.tap(find.byTooltip('Lock Calico'));
    await settle(tester);
    expect(find.text('2 recurring expenses posted'), findsNothing);
    await unlock(tester);
    expect(find.text('2 recurring expenses posted'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Banner snowfall pauses offscreen and resumes on return', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(height: 160, width: 320, child: BannerSnowfall()),
                SizedBox(height: 1500),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    scroll.jumpTo(350);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.binding.transientCallbackCount, 0);
    scroll.jumpTo(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Reduced motion skips opening, replay and reactions', (
    tester,
  ) async {
    await launch(tester, reduced: true);
    expect(skip, findsNothing);
    expect(snow, findsNothing);
    await unlock(tester);
    expect(active(tester), isNull);
    await tap(tester, 'Accounts');
    expect(active(tester), isNull);
    await tester.drag(find.byType(ListView), const Offset(0, -800));
    await settle(tester);
    await tester.tap(find.byTooltip('Settings'));
    await settle(tester);
    expect(find.text('Replay opening'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

import 'package:calico/device.dart';
import 'package:calico/editor.dart';
import 'package:calico/style.dart';
import 'package:calico/ledger.dart';
import 'package:calico/payment_location.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final locationEnabled in [true, false]) {
    testWidgets(
      'Opt-in location tagging with Android Location ${locationEnabled ? 'on' : 'off'}',
      (tester) async {
        final book = Ledger('Demo', const Account('Cash', 0))
          ..tagNewTransactions = true;
        final mock = tester.binding.defaultBinaryMessenger;
        mock.setMockMethodCallHandler(device, (call) async {
          expect(call.method, 'paymentLocation');
          if (!locationEnabled) throw PlatformException(code: 'location_off');
          return {
            'latitude': 12.98,
            'longitude': 77.58,
            'accuracy': 1000.0,
            'time': DateTime.now().millisecondsSinceEpoch,
            'source': 'device',
          };
        });
        addTearDown(() => mock.setMockMethodCallHandler(device, null));
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => sheet<EntryResult>(
                    context,
                    EntryEditor(
                      ledger: book,
                      commit: (update) async {
                        update(book);
                        return true;
                      },
                      onSaveFailed: () => fail('Could not save'),
                    ),
                  ),
                  child: const Text('Add expense'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Add expense'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(
            locationEnabled
                ? 'Estimated within 1000 m'
                : 'Android Location is off',
          ),
          findsOneWidget,
        );
        await tester.enterText(find.byType(TextFormField).first, '15');
        final save = find.text('Save entry');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(
          book.entries.single.location?.accuracy,
          locationEnabled ? 1000.0 : null,
        );
      },
    );
  }

  testWidgets('A denied device fix can be corrected with manual coordinates', (
    tester,
  ) async {
    PaymentLocation? selected;
    var requests = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(device, (call) async {
      expect(call.method, 'paymentLocation');
      requests++;
      throw PlatformException(code: 'denied');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(device, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showModalBottomSheet<PaymentLocation>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => const LocationPicker(),
                );
              },
              child: const Text('Review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Review'));
    await tester.pumpAndSettle();
    expect(requests, 0);
    await tester.tap(find.text('Use current location'));
    await tester.pumpAndSettle();
    expect(find.textContaining('permission is off'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '91, 77');
    await tester.tap(find.text('Use this location'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter latitude'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '12.98, 77.58');
    await tester.tap(find.text('Use this location'));
    await tester.pumpAndSettle();
    expect(selected?.latitude, 12.98);
    expect(selected?.longitude, 77.58);
    expect(selected?.accuracy, isNull);
    expect(requests, 1);
  });

  test('parseCoordinates accepts plain coordinates, geo URIs and map links', () {
    expect(parseCoordinates('12.9716, 77.5946'), (lat: 12.9716, lon: 77.5946));
    expect(parseCoordinates('geo:12.9716,77.5946'), (lat: 12.9716, lon: 77.5946));
    expect(
      parseCoordinates('https://maps.google.com/?q=12.9716,77.5946'),
      (lat: 12.9716, lon: 77.5946),
    );
    expect(
      parseCoordinates('https://www.google.com/maps/@-12.345,67.89,15z'),
      (lat: -12.345, lon: 67.89),
    );
    expect(parseCoordinates('91, 77'), isNull);
    expect(parseCoordinates('12, 181'), isNull);
  });

  testWidgets('LocationPicker allows 1-tap selection from recent places', (
    tester,
  ) async {
    PaymentLocation? selected;
    final recent = [
      (
        label: 'Corner Shop · 12.97160, 77.59460',
        location: PaymentLocation(12.9716, 77.5946, DateTime(2026, 1, 5)),
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showModalBottomSheet<PaymentLocation>(
                  context: context,
                  isScrollControlled: true,
                  builder: (_) => LocationPicker(recentPlaces: recent),
                );
              },
              child: const Text('Pick'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pick'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Corner Shop · 12.97160, 77.59460'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this location'));
    await tester.pumpAndSettle();
    expect(selected?.latitude, 12.9716);
    expect(selected?.longitude, 77.5946);
    expect(selected?.accuracy, isNull);
  });
}

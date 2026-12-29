import 'package:calico/collection.dart';
import 'package:calico/collection_item.dart';
import 'package:calico/ledger.dart';
import 'package:calico/link_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Preview skips empty tags and preserves metadata across backups', () {
    final url = Uri.parse('https://example.com/posts/42');
    final result = parseLinkMetadata('''
      <title>Plain title</title>
      <meta property="og:title" content="">
      <meta name="twitter:title" content="A richer title">
      <meta name="description" content="A &amp; B">
      <meta property="og:site_name" content="Example Journal">
      <meta property="og:image" content="../cover.webp">
      <script type="application/ld+json">
        {"headline":"Article","author":[{"name":"Sam"}],"datePublished":"2026-12-28"}
      </script>
    ''', url);
    final book = Ledger('Demo', const Account('Cash', 0));
    book.collection.add(
      SavedItem(
        id: '1',
        kind: SavedKind.link,
        title: result.metadata.title,
        value: url.toString(),
        preview: result.metadata,
      ),
    );
    final preview = Ledger.decode(book.encode()).collection.single.preview!;
    expect(preview.title, 'A richer title');
    expect(preview.site, 'Example Journal');
    expect(preview.description, 'A & B');
    expect(preview.author, 'Sam');
    expect(preview.published, '2026-12-28');
    expect(result.image.toString(), 'https://example.com/cover.webp');
  });

  testWidgets('Saved fits a narrow screen with large text and filters cards', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 1.8;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SavedCollection(
              commit: (_) async => true,
              items: const [
                SavedItem(
                  id: '1',
                  kind: SavedKind.link,
                  title: 'Public article',
                  value: 'https://example.com',
                  preview: LinkMetadata(
                    site: 'An especially long publisher name',
                  ),
                ),
                SavedItem(
                  id: '2',
                  kind: SavedKind.note,
                  title: 'Travel plans',
                  value: 'Travel plans for May',
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes'));
    await tester.pumpAndSettle();
    expect(find.text('Public article'), findsNothing);
    expect(find.text('Travel plans'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Password headings, separate items and exact secrets survive saving',
    (tester) async {
      final book = Ledger('Demo', const Account('Cash', 0));
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, redraw) => Scaffold(
              body: SingleChildScrollView(
                child: SavedCollection(
                  items: book.collection,
                  commit: (update) async {
                    redraw(() => update(book));
                    return true;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Passwords'));
      await tester.pumpAndSettle();
      for (final name in ['Mail', 'Calendar']) {
        await tester.tap(find.text('Add password'));
        await tester.pumpAndSettle();
        final inputs = find.byType(TextField);
        await tester.enterText(inputs.at(0), 'Personal');
        await tester.enterText(inputs.at(1), name);
        await tester.enterText(inputs.at(2), ' demo value ');
        expect(tester.widget<TextField>(inputs.at(2)).obscureText, isTrue);
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Personal'), findsOneWidget);
      expect(find.text('Mail'), findsOneWidget);
      expect(find.text('Calendar'), findsOneWidget);
      final restored = Ledger.decode(book.encode()).collection;
      expect(restored.length, 2);
      expect(
        restored.every(
          (item) =>
              item.kind == SavedKind.password &&
              item.group == 'Personal' &&
              item.value == ' demo value ',
        ),
        isTrue,
      );
    },
  );
}

import 'package:calico/companion/answers.dart';
import 'package:calico/ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'Deleting an account clears its transfers, repeats and saved SMS matches',
    () {
      final today = DateTime(2026, 1, 5);
      final book = Ledger('Demo', const Account('Cash', 10000))
        ..accounts.add(const Account('Bank', 20000));
      final alert = SmsDetails(
        received: today,
        bank: 'Example Bank',
        accountLast4: '0123',
      );
      book.rememberSmsAccount(alert, 'Bank');
      book.put(
        Entry(
          id: 1,
          account: 'Bank',
          category: 'Bills',
          amount: -1000,
          note: 'Bill',
          date: today,
          monthly: true,
        ),
        today,
      );
      book.put(
        Entry(
          id: 2,
          account: 'Cash',
          category: '',
          amount: -500,
          note: '',
          date: today,
          destination: 'Bank',
        ),
        today,
      );
      expect(() => book.deleteAccount('Bank', {1}), throwsStateError);
      expect(book.entries.length, 2);
      book.deleteAccount('Bank', {1, 2});
      final saved = Ledger.decode(book.encode());
      expect(saved.entries, isEmpty);
      expect(saved.through, isEmpty);
      expect(saved.matchedSmsAccount(alert), isNull);
      expect(saved.balance, 10000);
      expect(() => saved.deleteAccount('Cash', {}), throwsStateError);
    },
  );

  test('Location survives ledger restore and stays off generated repeats', () {
    final day = DateTime(2026, 1, 5);
    final place = PaymentLocation(12.98, 77.58, day, accuracy: 42);
    final book = Ledger('Demo', const Account('Cash', 0));
    book.put(
      Entry(
        id: 1,
        account: 'Cash',
        category: 'Food',
        note: 'Lunch',
        amount: -2500,
        date: day,
        monthly: true,
        location: place,
      ),
      day,
    );
    final restored = Ledger.decode(book.encode());
    expect(restored.entries.single.location!.toJson(), place.toJson());
    restored.applyDue(DateTime(2026, 2, 6));
    expect(restored.entries.last.location, isNull);
    expect(
      () => PaymentLocation.parse({...place.toJson(), 'latitude': 120}),
      throwsFormatException,
    );
  });

  test('INR grouping and paise are exact', () {
    expect(money(paise('1,23,45,678.09')!), '₹1,23,45,678.09');
    expect(money(-100001), '−₹1,000.01');
    expect(paise('20.005'), isNull);
    expect(paise('10,5'), isNull);
    expect(paise('0.1'), 10);
  });

  test(
    'account totals and monthly summaries reconcile after edit, delete and restore',
    () {
      final d = DateTime(2026, 1, 31);
      final book = Ledger('Demo', const Account('Cash', 12000))
        ..accounts.add(const Account('Bank', 30000));
      book.put(
        Entry(
          id: 1,
          account: 'Cash',
          amount: -2200,
          category: 'Food',
          note: 'Tea',
          date: d,
        ),
        d,
      );
      book.put(
        Entry(
          id: 2,
          account: 'Bank',
          amount: 5000,
          category: 'Salary',
          note: '',
          date: d,
        ),
        d,
      );
      book.put(
        Entry(
          id: 1,
          account: 'Cash',
          amount: -1800,
          category: 'Food',
          note: 'Tea',
          date: d,
        ),
        d,
      );
      final restored = Ledger.decode(book.encode());
      expect(restored.accountBalance('Cash'), 10200);
      expect(restored.balance, 45200);
      expect(
        answer(restored, 'food last month?', DateTime(2026, 2, 1)),
        contains('₹18'),
      );
      expect(answer(restored, 'balance in bank', d), contains('₹350'));
      expect(Summary(restored.history(month: d)).spent, {'Food': 1800});
      expect(restored.history(month: DateTime(2026, 2)), isEmpty);
      restored.remove(1);
      expect(restored.balance, 47000);
    },
  );

  test('month end repeats catch up exactly once even after copy deletion', () {
    final d = DateTime(2024, 1, 31);
    final book = Ledger('Demo', const Account('Cash', 0));
    book.put(
      Entry(
        id: 1,
        account: 'Cash',
        amount: -2200,
        category: 'Bills',
        note: 'Rent',
        date: d,
        monthly: true,
      ),
      d,
    );
    expect(book.applyDue(DateTime(2024, 2, 28)), false);
    expect(book.applyDue(DateTime(2024, 4, 1)), true);
    expect(book.entries.map((e) => e.date.day), [31, 29, 31]);
    book.remove(2);
    final next = Ledger.decode(book.encode());
    expect(next.applyDue(DateTime(2024, 4, 1)), false);
    next.remove(1);
    expect(next.applyDue(DateTime(2025)), false);
    expect(next.balance, -2200);
  });

  test('payment suggestions reject OTPs, failures and ambiguous debits', () {
    expect(
      parseAlert('INR 12,345.60 debited via UPI. Bal Rs 80')?.amount,
      -1234560,
    );
    expect(parseAlert('Rs. 350 credited')?.amount, 35000);
    for (final text in [
      'OTP for INR 50 paid',
      'Payment failed ₹300',
      '₹90 UPI',
      '₹45 sent and credited',
    ]) {
      expect(parseAlert(text), isNull);
    }
  });

  test('shared repayments exclude own share, support partial and legacy decode', () {
    final day = DateTime(2026, 2, 10);
    final book = Ledger('Demo', const Account('Cash', 50000));
    book.put(
      Entry(
        id: 1,
        account: 'Cash',
        category: 'Food',
        note: 'Dinner',
        amount: -100000,
        date: day,
        monthly: true,
        shares: const [
          RepaymentShare(name: 'Rohan', amount: 30000),
          RepaymentShare(amount: 45000),
        ],
      ),
      day,
    );
    final entry = book.entries.single;
    expect(entry.ownShareAmount, 25000);
    expect(entry.owedAmount, 75000);
    expect(entry.outstandingAmount, 75000);
    expect(entry.repayment, Repayment.awaiting);
    expect(book.repaymentNames, ['Rohan']);

    book.setShareRepaid(1, 0, 10000, at: day);
    expect(book.entries.single.repayment, Repayment.partial);
    expect(book.entries.single.outstandingAmount, 65000);

    book.setShareRepaid(1, 0, 30000, at: day);
    expect(book.entries.single.repayment, Repayment.partial);
    expect(book.entries.single.outstandingAmount, 45000);

    book.setRepayment(1, Repayment.repaid, at: day);
    expect(book.entries.single.repayment, Repayment.repaid);
    expect(book.entries.single.outstandingAmount, 0);

    // Monthly repeats start fresh with repaid = 0.
    expect(book.applyDue(DateTime(2026, 3, 15)), isTrue);
    final repeat = book.entries.last;
    expect(repeat.source, 1);
    expect(repeat.repayment, Repayment.awaiting);
    expect(repeat.outstandingAmount, 75000);
    expect(repeat.shares.first.name, 'Rohan');

    // Shares exceeding total expense are rejected.
    expect(
      () => book.put(
        Entry(
          id: 3,
          account: 'Cash',
          category: 'Food',
          note: 'Bad split',
          amount: -5000,
          date: day,
          shares: const [RepaymentShare(amount: 6000)],
        ),
        day,
      ),
      throwsFormatException,
    );

    // Round-trip encode/decode preserves shares and legacy 'repayment' still loads.
    final decoded = Ledger.decode(book.encode());
    expect(decoded.entries.first.shares.length, 2);
    expect(decoded.entries.first.shares.first.name, 'Rohan');

    final legacyJson = decoded.entries.first.toJson()
      ..remove('shares')
      ..['repayment'] = 'awaiting';
    final legacyEntry = Entry.read(legacyJson);
    expect(legacyEntry.repayment, Repayment.awaiting);
    expect(legacyEntry.owedAmount, 100000);
    expect(legacyEntry.ownShareAmount, 0);
  });
}

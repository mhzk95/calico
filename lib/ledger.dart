import 'dart:convert';
import 'collection_item.dart';
import 'dart:math' as math;

const months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
String monthName(DateTime date) => '${months[date.month - 1]} ${date.year}';
String dayName(DateTime date) => '${date.day} ${monthName(date)}';
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

int? paise(String raw) {
  final text = raw.trim();
  if (!RegExp(
    r'^(?:\d{1,10}|\d{1,2}(?:,\d{2})*,\d{3}|\d{1,3}(?:,\d{3})+)(?:\.\d{1,2})?$',
  ).hasMatch(text)) {
    return null;
  }
  final parts = text.replaceAll(',', '').split('.');
  if (parts.first.length > 10) return null;
  return int.parse(parts.first) * 100 +
      (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
}

String decimal(int value) =>
    '${value.abs() ~/ 100}.${(value.abs() % 100).toString().padLeft(2, "0")}';
String money(int value, {bool signed = false}) {
  final digits = decimal(value).split('.');
  var whole = digits.first;
  if (whole.length > 3) {
    final prefix = whole.substring(0, whole.length - 3);
    whole =
        '${prefix.replaceAllMapped(RegExp(r'(\d)(?=(\d\d)+$)'), (m) => '${m[1]},')},${whole.substring(whole.length - 3)}';
  }
  final sign = value < 0
      ? '−'
      : signed && value > 0
      ? '+'
      : '';
  return '$sign₹$whole${digits.last == "00" ? "" : ".${digits.last}"}';
}

typedef Json = Map<String, dynamic>;

class SmsDetails {
  const SmsDetails({
    required this.received,
    this.transactionDate,
    this.transactionTime,
    this.counterparty,
    this.bank,
    this.accountLast4,
    this.reference,
    this.source,
  });

  final DateTime received;
  final String? transactionDate, transactionTime;
  final String? counterparty, bank, accountLast4, reference, source;

  factory SmsDetails.read(Map<Object?, Object?> row) => SmsDetails(
    received: DateTime.fromMillisecondsSinceEpoch(row['received'] as int),
    transactionDate: row['transactionDate'] as String?,
    transactionTime: row['transactionTime'] as String?,
    counterparty: row['counterparty'] as String?,
    bank: row['bank'] as String?,
    accountLast4: row['accountLast4'] as String?,
    reference: row['reference'] as String?,
    source: row['source'] as String?,
  );

  DateTime get date {
    final now = DateTime.now();
    final reported = DateTime.tryParse(transactionDate ?? '') ?? received;
    return dateOnly(
      reported.year < 2000 || reported.isAfter(now) ? now : reported,
    );
  }

  String get accountLabel => [
    if (bank != null) bank,
    if (accountLast4 != null) '••$accountLast4',
  ].join(' · ');

  String? get accountMatchKey {
    final bankName = bank?.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final suffix = accountLast4;
    if (bankName == null ||
        bankName.isEmpty ||
        suffix == null ||
        !RegExp(r'^\d{4}$').hasMatch(suffix)) {
      return null;
    }
    return '$bankName|$suffix';
  }

  Json toJson() => {
    'received': received.millisecondsSinceEpoch,
    if (transactionDate != null) 'transactionDate': transactionDate,
    if (transactionTime != null) 'transactionTime': transactionTime,
    if (counterparty != null) 'counterparty': counterparty,
    if (bank != null) 'bank': bank,
    if (accountLast4 != null) 'accountLast4': accountLast4,
    if (reference != null) 'reference': reference,
    if (source != null) 'source': source,
  };
}

class Account {
  const Account(this.name, this.opening);
  final String name;
  final int opening;
  Json toJson() => {'name': name, 'opening': opening};
}

class PaymentLocation {
  const PaymentLocation(
    this.latitude,
    this.longitude,
    this.time, {
    this.accuracy,
  });
  final double latitude, longitude;
  final DateTime time;
  // Only a measured device fix has an accuracy radius.
  final double? accuracy;
  String get coordinates =>
      '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';

  static PaymentLocation? parse(Object? value) {
    if (value == null) return null;
    if (value is Map &&
        value['latitude'] is num &&
        value['longitude'] is num &&
        value['time'] is int) {
      final lat = (value['latitude'] as num).toDouble();
      final lon = (value['longitude'] as num).toDouble();
      final time = value['time'] as int;
      final radius = value['accuracy'];
      final measured = value['source'] == 'device';
      if (lat.isFinite &&
          lat.abs() <= 90 &&
          lon.isFinite &&
          lon.abs() <= 180 &&
          time >= 0 &&
          time <= 8640000000000000 &&
          (measured
              ? radius is num && radius.isFinite && radius >= 0
              : value['source'] == 'manual' && radius == null)) {
        return PaymentLocation(
          lat,
          lon,
          DateTime.fromMillisecondsSinceEpoch(time),
          accuracy: measured ? (radius as num).toDouble() : null,
        );
      }
    }
    throw const FormatException('Invalid payment location');
  }

  Json toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'time': time.millisecondsSinceEpoch,
    'source': accuracy == null ? 'manual' : 'device',
    if (accuracy != null) 'accuracy': accuracy,
  };
}

enum Repayment {
  awaiting('Awaiting repayment'),
  partial('Partially repaid'),
  repaid('Repaid');

  const Repayment(this.label);
  final String label;
}

class RepaymentShare {
  const RepaymentShare({
    this.name,
    required this.amount,
    this.repaid = 0,
    this.repaidAt,
  });

  final String? name;
  final int amount;
  final int repaid;
  final DateTime? repaidAt;

  int get remaining => amount - repaid;
  bool get isRepaid => repaid >= amount;
  String get displayName => (name == null || name!.isEmpty) ? 'Someone' : name!;

  RepaymentShare copyWith({
    String? name,
    bool clearName = false,
    int? amount,
    int? repaid,
    DateTime? repaidAt,
    bool clearRepaidAt = false,
  }) {
    final nextName = clearName ? null : (name ?? this.name)?.trim();
    return RepaymentShare(
      name: nextName == null || nextName.isEmpty ? null : nextName,
      amount: amount ?? this.amount,
      repaid: repaid ?? this.repaid,
      repaidAt: clearRepaidAt ? null : (repaidAt ?? this.repaidAt),
    );
  }

  Json toJson() => {
    if (name != null && name!.isNotEmpty) 'name': name,
    'amount': amount,
    if (repaid > 0) 'repaid': repaid,
    if (repaidAt != null) 'repaidAt': repaidAt!.toIso8601String(),
  };

  factory RepaymentShare.read(Json row) {
    final rawName = (row['name'] as String?)?.trim();
    final amount = row['amount'] as int;
    final repaid = (row['repaid'] as int?) ?? 0;
    final rawRepaidAt = row['repaidAt'] as String?;
    if (amount <= 0 || repaid < 0 || repaid > amount) {
      throw const FormatException('Invalid repayment share');
    }
    return RepaymentShare(
      name: rawName == null || rawName.isEmpty ? null : rawName,
      amount: amount,
      repaid: repaid,
      repaidAt: rawRepaidAt == null ? null : DateTime.parse(rawRepaidAt),
    );
  }
}

class Entry {
  const Entry({
    required this.id,
    required this.account,
    required this.category,
    required this.amount,
    required this.note,
    required this.date,
    this.monthly = false,
    this.source,
    this.destination,
    this.sms,
    this.location,
    this.shares = const [],
  });
  final int id;
  final String account, category, note;
  final int amount;
  final DateTime date;
  final bool monthly;
  final int? source;
  final String? destination;
  final SmsDetails? sms;
  final PaymentLocation? location;
  final List<RepaymentShare> shares;
  bool get isTransfer => destination != null;
  bool get tracksRepayment => shares.isNotEmpty;
  int get owedAmount => shares.fold(0, (sum, s) => sum + s.amount);
  int get repaidAmount => shares.fold(0, (sum, s) => sum + s.repaid);
  int get outstandingAmount => shares.fold(0, (sum, s) => sum + s.remaining);
  int get ownShareAmount => amount.abs() - owedAmount;
  Repayment? get repayment {
    if (shares.isEmpty) return null;
    if (shares.every((s) => s.isRepaid)) return Repayment.repaid;
    if (shares.every((s) => s.repaid == 0)) return Repayment.awaiting;
    return Repayment.partial;
  }

  int amountFor(String name) => name == destination
      ? -amount
      : name == account
      ? amount
      : 0;

  Json toJson() => {
    'id': id,
    'account': account,
    'category': category,
    'amount': amount,
    'note': note,
    'date': date.toIso8601String(),
    'monthly': monthly,
    'source': source,
    if (isTransfer) 'destination': destination,
    if (shares.isNotEmpty) 'shares': [for (final s in shares) s.toJson()],
    if (location != null) 'location': location!.toJson(),
    if (sms != null) 'sms': sms!.toJson(),
  };
  factory Entry.read(Json row) {
    final amount = row['amount'] as int;
    final List<RepaymentShare> shares;
    if (row['shares'] case final rawShares?) {
      shares = (rawShares as List).cast<Json>().map(RepaymentShare.read).toList();
    } else if (row['repayment'] case final rawRepayment?) {
      final status = Repayment.values.byName(rawRepayment as String);
      final total = amount.abs();
      shares = total > 0
          ? [
              RepaymentShare(
                amount: total,
                repaid: status == Repayment.repaid ? total : 0,
              ),
            ]
          : const [];
    } else {
      shares = const [];
    }
    return Entry(
      id: row['id'],
      account: row['account'],
      category: row['category'],
      amount: amount,
      note: row['note'],
      date: DateTime.parse(row['date']),
      monthly: row['monthly'],
      source: row['source'],
      destination: row['destination'],
      location: PaymentLocation.parse(row['location']),
      shares: shares,
      sms: row['sms'] == null ? null : SmsDetails.read(row['sms'] as Json),
    );
  }
}

class Ledger {
  Ledger(this.owner, Account first) : accounts = [first];
  final String owner;
  final List<Account> accounts;
  final categories = [
    'Food',
    'Travel',
    'Shopping',
    'Home',
    'Bills',
    'Health',
    'Fun',
    'Salary',
    'Other',
  ];
  final entries = <Entry>[];
  final collection = <SavedItem>[];
  String theme = 'system';
  bool tagNewTransactions = false;
  int nextId = 1;
  final through = <int, DateTime>{};
  final _smsAccountMatches = <String, String>{};

  String? matchedSmsAccount(SmsDetails details) =>
      _smsAccountMatches[details.accountMatchKey];

  void rememberSmsAccount(SmsDetails details, String? account) {
    final key = details.accountMatchKey;
    if (key == null) return;
    if (account == null) {
      _smsAccountMatches.remove(key);
    } else {
      if (!accounts.any((item) => item.name == account)) {
        throw const FormatException('Choose a Calico account.');
      }
      _smsAccountMatches[key] = account;
    }
  }

  int get balance =>
      accounts.fold(0, (n, a) => n + a.opening) +
      entries.fold<int>(0, (n, e) => n + (e.isTransfer ? 0 : e.amount));
  int accountBalance(String name) =>
      accounts.firstWhere((a) => a.name == name).opening +
      entries.fold<int>(0, (n, e) => n + e.amountFor(name));
  List<Entry> history({String? account, DateTime? month}) {
    final rows = entries
        .where(
          (e) =>
              (account == null ||
                  e.account == account ||
                  e.destination == account) &&
              (month == null ||
                  e.date.year == month.year && e.date.month == month.month),
        )
        .toList();
    rows.sort(
      (a, b) =>
          a.date == b.date ? b.id.compareTo(a.id) : b.date.compareTo(a.date),
    );
    return rows;
  }

  void put(Entry item, DateTime today) {
    final accountNames = accounts.map((a) => a.name).toSet();
    if (item.amount == 0 ||
        item.date.isAfter(dateOnly(today)) ||
        !accountNames.contains(item.account) ||
        !_validEntryKind(item, accountNames, categories.toSet())) {
      throw const FormatException('Check the entry details.');
    }
    final index = entries.indexWhere((e) => e.id == item.id);
    if (index < 0) {
      if (item.id != nextId) throw StateError('Stale entry');
      entries.add(item);
      nextId++;
    } else {
      entries[index] = item;
    }
    if (item.monthly) {
      through.putIfAbsent(item.id, () => DateTime(today.year, today.month));
    } else {
      through.remove(item.id);
    }
  }

  static bool _validEntryKind(
    Entry entry,
    Set<String> accounts,
    Set<String> categories,
  ) {
    if (entry.shares.isNotEmpty) {
      if (entry.isTransfer || entry.amount >= 0) return false;
      if (entry.shares.any(
        (s) => s.amount <= 0 || s.repaid < 0 || s.repaid > s.amount,
      )) {
        return false;
      }
      if (entry.owedAmount > entry.amount.abs()) return false;
    }
    if (!entry.isTransfer) return categories.contains(entry.category);
    return entry.amount < 0 &&
        entry.category.isEmpty &&
        !entry.monthly &&
        entry.source == null &&
        entry.destination != entry.account &&
        accounts.contains(entry.destination);
  }

  List<String> get repaymentNames {
    final seen = <String>{};
    final names = <String>[];
    for (final entry in entries.reversed) {
      for (final share in entry.shares) {
        final name = share.name?.trim();
        if (name != null &&
            name.isNotEmpty &&
            seen.add(name.toLowerCase())) {
          names.add(name);
        }
      }
    }
    return names;
  }

  void setRepayment(int id, Repayment repayment, {DateTime? at}) {
    final index = entries.indexWhere((entry) => entry.id == id);
    if (index < 0 || !entries[index].tracksRepayment) {
      throw StateError('Payment is no longer tracked');
    }
    final entry = entries[index];
    final now = at ?? DateTime.now();
    final updated = [
      for (final share in entry.shares)
        repayment == Repayment.repaid
            ? share.copyWith(repaid: share.amount, repaidAt: now)
            : share.copyWith(repaid: 0, clearRepaidAt: true),
    ];
    entries[index] = Entry.read({
      ...entry.toJson(),
      'shares': [for (final s in updated) s.toJson()],
    });
  }

  void setShareRepaid(
    int entryId,
    int shareIndex,
    int repaidAmount, {
    DateTime? at,
  }) {
    final index = entries.indexWhere((entry) => entry.id == entryId);
    if (index < 0 || !entries[index].tracksRepayment) {
      throw StateError('Payment is no longer tracked');
    }
    final entry = entries[index];
    if (shareIndex < 0 || shareIndex >= entry.shares.length) {
      throw RangeError.index(shareIndex, entry.shares, 'shareIndex');
    }
    final share = entry.shares[shareIndex];
    if (repaidAmount < 0 || repaidAmount > share.amount) {
      throw const FormatException('Invalid repayment amount');
    }
    final updated = List<RepaymentShare>.of(entry.shares);
    updated[shareIndex] = repaidAmount == 0
        ? share.copyWith(repaid: 0, clearRepaidAt: true)
        : share.copyWith(repaid: repaidAmount, repaidAt: at ?? DateTime.now());
    entries[index] = Entry.read({
      ...entry.toJson(),
      'shares': [for (final s in updated) s.toJson()],
    });
  }

  void deleteAccount(String name, Set<int> confirmedEntries) {
    if (accounts.length <= 1 ||
        !accounts.any((account) => account.name == name)) {
      throw StateError('Keep at least one account');
    }
    final affected = history(account: name);
    if (affected.length != confirmedEntries.length ||
        affected.any((entry) => !confirmedEntries.contains(entry.id))) {
      throw StateError('Account transactions changed');
    }
    for (final entry in affected) {
      through.remove(entry.id);
    }
    entries.removeWhere((entry) => confirmedEntries.contains(entry.id));
    _smsAccountMatches.removeWhere((_, account) => account == name);
    accounts.removeWhere((account) => account.name == name);
  }

  void remove(int id) {
    entries.removeWhere((e) => e.id == id);
    through.remove(id);
  }

  // A monthly template starts at its first logged date. The cursor is committed
  // with generated entries so reopening or deleting a copy never duplicates it.
  bool applyDue(DateTime now) {
    var changed = false;
    final posted = <int, Set<DateTime>>{};
    for (final entry in entries) {
      final source = entry.source;
      if (source != null) {
        posted
            .putIfAbsent(source, () => {})
            .add(DateTime(entry.date.year, entry.date.month));
      }
    }
    for (final seed in entries.where((e) => e.monthly).toList()) {
      var last = through[seed.id]!;
      while (true) {
        final next = DateTime(last.year, last.month + 1);
        final end = DateTime(next.year, next.month + 1, 0);
        final due = DateTime(
          next.year,
          next.month,
          math.min(seed.date.day, end.day),
        );
        if (due.isAfter(now)) break;
        if (posted[seed.id]?.contains(next) != true) {
          entries.add(
            Entry(
              id: nextId++,
              account: seed.account,
              category: seed.category,
              note: seed.note,
              amount: seed.amount,
              date: due,
              source: seed.id,
              shares: [
                for (final share in seed.shares)
                  RepaymentShare(name: share.name, amount: share.amount),
              ],
            ),
          );
        }
        through[seed.id] = last = next;
        changed = true;
      }
    }
    return changed;
  }

  String encode() => jsonEncode({
    'version': 1,
    'owner': owner,
    'theme': theme,
    if (tagNewTransactions) 'tagNewTransactions': true,
    'accounts': accounts,
    'categories': categories,
    'entries': entries,
    if (collection.isNotEmpty) 'collection': collection,
    'next': nextId,
    if (_smsAccountMatches.isNotEmpty) 'smsAccountMatches': _smsAccountMatches,
    'through': through.map(
      (id, date) => MapEntry(id.toString(), date.toIso8601String()),
    ),
  });

  factory Ledger.decode(String text) {
    try {
      return Ledger._decode(jsonDecode(text) as Json);
    } on TypeError {
      throw const FormatException('Invalid backup');
    } on ArgumentError {
      throw const FormatException('Invalid backup');
    }
  }

  static Ledger _decode(Json data) {
    if (data['version'] != 1) throw const FormatException('Unsupported backup');
    final accounts = (data['accounts'] as List)
        .cast<Json>()
        .map((row) => Account(row['name'], row['opening']))
        .toList();
    final categories = (data['categories'] as List).cast<String>();
    bool validNames(Iterable<String> names) {
      final seen = <String>{};
      return names.every(
        (name) => name.trim().isNotEmpty && seen.add(name.trim().toLowerCase()),
      );
    }

    if (accounts.isEmpty ||
        !validNames(accounts.map((a) => a.name)) ||
        categories.isEmpty ||
        !validNames(categories)) {
      throw const FormatException('Invalid backup');
    }
    final ledger = Ledger(data['owner'], accounts.first)
      ..theme = data['theme']
      ..tagNewTransactions = (data['tagNewTransactions'] as bool?) ?? false
      ..nextId = data['next'];
    ledger.accounts.addAll(accounts.skip(1));
    ledger.categories
      ..clear()
      ..addAll(categories);
    if (data['collection'] case final items?) {
      ledger.collection.addAll(
        (items as List).cast<Json>().map(SavedItem.read),
      );
      if (ledger.collection.map((item) => item.id).toSet().length !=
          ledger.collection.length) {
        throw const FormatException('Duplicate collection items');
      }
    }
    ledger.entries.addAll(
      (data['entries'] as List).cast<Json>().map(Entry.read),
    );
    (data['through'] as Json).forEach(
      (key, value) => ledger.through[int.parse(key)] = DateTime.parse(value),
    );
    final accountNames = accounts.map((account) => account.name).toSet();
    if (data['smsAccountMatches'] case final matches?) {
      for (final entry in (matches as Json).entries) {
        if (!RegExp(r'^.+\|\d{4}$').hasMatch(entry.key) ||
            !accountNames.contains(entry.value)) {
          throw const FormatException('Invalid SMS account match');
        }
        ledger._smsAccountMatches[entry.key] = entry.value as String;
      }
    }
    final categoryNames = categories.toSet();
    final templateIds = ledger.entries
        .where((entry) => entry.monthly)
        .map((entry) => entry.id)
        .toSet();
    final ids = <int>{};
    if (!['light', 'dark', 'system'].contains(ledger.theme) ||
        ledger.owner.trim().isEmpty ||
        ledger.nextId < 1 ||
        ledger.through.keys.any((id) => !templateIds.contains(id)) ||
        ledger.entries.any(
          (entry) =>
              entry.id < 1 ||
              !ids.add(entry.id) ||
              entry.id >= ledger.nextId ||
              entry.amount == 0 ||
              !accountNames.contains(entry.account) ||
              !_validEntryKind(entry, accountNames, categoryNames) ||
              (entry.monthly && (ledger.through[entry.id]?.year ?? 0) < 2000),
        )) {
      throw const FormatException('Invalid backup');
    }
    return ledger;
  }
}

class Summary {
  int income = 0, expenses = 0;
  final spent = <String, int>{};
  final days = <int>{};
  Summary(Iterable<Entry> entries) {
    for (final e in entries) {
      days.add(e.date.day);
      if (e.isTransfer) continue;
      if (e.amount > 0) {
        income += e.amount;
      } else {
        expenses -= e.amount;
        spent[e.category] = (spent[e.category] ?? 0) - e.amount;
      }
    }
  }
  List<String> get ranked =>
      spent.keys.toList()..sort((a, b) => spent[b]!.compareTo(spent[a]!));
  String get insight {
    if (days.isEmpty) return 'Ready for your first entry this month?';
    if (income == 0 && expenses == 0) {
      return 'No income or expenses logged this month.';
    }
    if (expenses == 0) {
      return 'You’ve logged ${money(income)} in income this month.';
    }
    return '${ranked.first} leads at ${(spent[ranked.first]! * 100 / expenses).round()}% of this month’s spending.';
  }
}

// Shared text is untrusted. Only suggest values for explicit money movements.
({int amount, String note})? parseAlert(String text) {
  if (RegExp(
    r'\b(otp|failed|declined|pending|request|reversed|password|unsuccessful|attempted)\b',
    caseSensitive: false,
  ).hasMatch(text)) {
    return null;
  }
  final debit = RegExp(
    r'\b(debited|spent|paid|sent|withdrawn)\b',
    caseSensitive: false,
  ).hasMatch(text);
  final credit = RegExp(
    r'\b(credited|received|deposited)\b',
    caseSensitive: false,
  ).hasMatch(text);
  if (debit == credit) return null;
  final currency = RegExp(
    r'(?:₹|\b(?:rs\.?|inr))\s*([0-9]+(?:,[0-9]+)*(?:\.[0-9]+)?)',
    caseSensitive: false,
  );
  final balance = RegExp(
    r'\b(?:(?:avl|avail|available|closing|current|remaining)\.?\s*)?(?:bal\b\.?|balance\b|limit\b)(?:\s+(?:is|of|now))*\s*[:=\-]?\s*$',
    caseSensitive: false,
  );
  final amounts = currency
      .allMatches(text)
      .where((match) => !balance.hasMatch(text.substring(0, match.start)))
      .map((match) => paise(match[1]!))
      .toSet();
  if (amounts.length != 1) return null;
  final value = amounts.single;
  if (value == null || value == 0) return null;
  return (
    amount: debit ? -value : value,
    note: text.toLowerCase().contains('upi')
        ? 'UPI payment'
        : 'Bank transaction',
  );
}

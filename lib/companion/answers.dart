import '../ledger.dart';

// Keep financial answers grounded in saved entries. Dates and category names
// can qualify a question, and unsupported requests get an example instead.
String answer(Ledger ledger, String question, DateTime now) {
  final query = question.trim().toLowerCase();
  bool has(String pattern) => RegExp('\\b(?:$pattern)\\b').hasMatch(query);
  if (has('balance|balances|where.s my money')) {
    final matching = ledger.accounts.where(
      (a) => query.contains(a.name.toLowerCase()),
    );
    final accounts = matching.isEmpty ? ledger.accounts : matching;
    return accounts
        .map((a) => '${a.name}  ${money(ledger.accountBalance(a.name))}')
        .join('\n');
  }
  final today = dateOnly(now);
  final previous = has('last month|previous month');
  final month = DateTime(now.year, now.month - (previous ? 1 : 0));
  final day = has('today')
      ? today
      : has('yesterday')
      ? DateTime(now.year, now.month, now.day - 1)
      : null;
  final period = day == null ? monthName(month) : dayName(day);
  final rows = day == null
      ? ledger.history(month: month)
      : ledger.entries.where((e) => e.date == day);
  final summary = Summary(rows);
  if (has('how am i doing|habit|streak|days')) {
    final logged = ledger.entries.map((e) => e.date).toSet();
    var streak = 0;
    while (logged.contains(DateTime(now.year, now.month, now.day - streak))) {
      streak++;
    }
    return 'You logged entries on ${summary.days.length} days in $period. ${streak == 0 ? 'Anything to add today?' : 'Current streak of $streak ${streak == 1 ? 'day' : 'days'}.'}';
  }
  if (has('income|came in|earned|earn|received|cash flow|saved')) {
    return '$period · Income ${money(summary.income)}. Net cash flow ${money(summary.income - summary.expenses, signed: true)}.';
  }
  for (final category in ledger.categories) {
    if (has(RegExp.escape(category.toLowerCase()))) {
      return '$period · You spent ${money(summary.spent[category] ?? 0)} on $category.';
    }
  }
  if (has('spent|spend|expenses|spending|expense|biggest')) {
    if (summary.expenses == 0) return 'No expenses recorded for $period.';
    final largest = summary.ranked.first;
    return '$period · You spent ${money(summary.expenses)}. $largest was the largest category at ${money(summary.spent[largest]!)}.';
  }
  return 'I can check balances, income, spending and streaks. Try “What did I spend on Food last month?”';
}

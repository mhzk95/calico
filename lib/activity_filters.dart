import 'package:flutter/material.dart';

import 'ledger.dart';
import 'style.dart';

class ActivityFilters {
  const ActivityFilters({
    this.account,
    this.category,
    this.dates,
    this.minimum,
    this.maximum,
  });

  final String? account, category;
  final DateTimeRange? dates;
  final int? minimum, maximum;

  int get count => [
    account,
    category,
    dates,
    if (minimum != null || maximum != null) true,
  ].whereType<Object>().length;

  bool matches(Entry entry) {
    final range = dates;
    final amount = entry.amount.abs();
    final min = minimum;
    final max = maximum;
    return (category == null || entry.category == category) &&
        (range == null ||
            (!entry.date.isBefore(range.start) &&
                !dateOnly(entry.date).isAfter(range.end))) &&
        (min == null || amount >= min) &&
        (max == null || amount <= max);
  }
}

class ActivityFilterSheet extends StatefulWidget {
  const ActivityFilterSheet({
    super.key,
    required this.book,
    required this.filters,
  });

  final Ledger book;
  final ActivityFilters filters;

  @override
  State<ActivityFilterSheet> createState() => _ActivityFilterSheetState();
}

class _ActivityFilterSheetState extends State<ActivityFilterSheet> {
  final form = GlobalKey<FormState>();
  late String? account = widget.filters.account;
  late String? category = widget.filters.category;
  late DateTimeRange? dates = widget.filters.dates;
  late String minimum = _input(widget.filters.minimum);
  late String maximum = _input(widget.filters.maximum);

  String _input(int? amount) => amount == null ? '' : decimal(amount);

  String? validateAmount(String? raw) {
    if (raw == null || raw.trim().isEmpty || paise(raw) != null) return null;
    return 'Enter a valid rupee amount';
  }

  Future<void> chooseDates() async {
    final first = widget.book.entries.fold(
      DateTime(2000),
      (earliest, entry) =>
          entry.date.isBefore(earliest) ? dateOnly(entry.date) : earliest,
    );
    final value = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: dateOnly(DateTime.now()),
      initialDateRange: dates,
    );
    if (mounted && value != null) setState(() => dates = value);
  }

  void apply() {
    if (!form.currentState!.validate()) return;
    Navigator.pop(
      context,
      ActivityFilters(
        account: account,
        category: category,
        dates: dates,
        minimum: paise(minimum),
        maximum: paise(maximum),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final range = dates;
    return Form(
      key: form,
      child: Sheet([
        Text('Activity filters', style: title(25)),
        DropdownButtonFormField<String>(
          initialValue: account ?? '',
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Account'),
          items: [
            const DropdownMenuItem(value: '', child: Text('All accounts')),
            for (final account in widget.book.accounts)
              DropdownMenuItem(
                value: account.name,
                child: Text(account.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) =>
              setState(() => account = value == '' ? null : value),
        ),
        DropdownButtonFormField<String>(
          initialValue: category ?? '__all__',
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Category'),
          items: [
            const DropdownMenuItem(
              value: '__all__',
              child: Text('All categories'),
            ),
            for (final name in widget.book.categories)
              DropdownMenuItem(
                value: name,
                child: Text(name, overflow: TextOverflow.ellipsis),
              ),
            const DropdownMenuItem(value: '', child: Text('Transfers')),
          ],
          onChanged: (value) =>
              setState(() => category = value == '__all__' ? null : value),
        ),
        OutlinedButton.icon(
          onPressed: chooseDates,
          icon: const Icon(Icons.date_range_outlined),
          label: Text(
            range == null
                ? 'Choose date range'
                : '${dayName(range.start)} – ${dayName(range.end)}',
          ),
        ),
        if (range != null)
          TextButton(
            onPressed: () => setState(() => dates = null),
            child: const Text('Clear date range'),
          ),
        TextFormField(
          initialValue: minimum,
          decoration: const InputDecoration(labelText: 'Minimum amount (₹)'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) => minimum = value,
          validator: validateAmount,
        ),
        TextFormField(
          initialValue: maximum,
          decoration: const InputDecoration(labelText: 'Maximum amount (₹)'),
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (value) => maximum = value,
          validator: (value) {
            final error = validateAmount(value);
            if (error != null) return error;
            final min = paise(minimum);
            final max = paise(value ?? '');
            if (min != null && max != null && max < min) {
              return 'Enter at least the minimum amount';
            }
            return null;
          },
        ),
        FilledButton(onPressed: apply, child: const Text('Apply filters')),
        if (widget.filters.count > 0)
          TextButton(
            onPressed: () => Navigator.pop(context, const ActivityFilters()),
            child: const Text('Clear all filters'),
          ),
      ]),
    );
  }
}

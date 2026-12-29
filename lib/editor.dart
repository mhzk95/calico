import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ledger.dart';
import 'payment_location.dart';
import 'device.dart';
import 'sms_draft.dart';
import 'style.dart';

typedef Commit = Future<bool> Function(void Function(Ledger) update);

enum EntryResult { income, expense, edited, deleted }

class EntryEditor extends StatefulWidget {
  const EntryEditor({
    super.key,
    required this.ledger,
    required this.commit,
    required this.onSaveFailed,
    this.original,
    this.alert,
    this.alertDate,
    this.sms,
    this.draft,
    this.account,
    this.transfer = false,
    this.startWithIncome = false,
    this.possibleDuplicate = false,
  });
  final Ledger ledger;
  final Commit commit;
  final VoidCallback onSaveFailed;
  final Entry? original;
  final ({int amount, String note})? alert;
  final DateTime? alertDate;
  final SmsDetails? sms;
  final SmsDraft? draft;
  final String? account;
  final bool transfer, startWithIncome, possibleDuplicate;
  @override
  State<EntryEditor> createState() => _EntryEditorState();
}

class _EntryEditorState extends State<EntryEditor> {
  late final Entry? old = widget.original;
  late final initial = old?.amount ?? widget.alert?.amount;
  late bool income = initial == null ? widget.startWithIncome : initial! > 0;
  bool get isSmsDraft => widget.sms != null && old == null;
  late final String? matchedAccount = isSmsDraft
      ? widget.ledger.matchedSmsAccount(widget.sms!)
      : null;
  late bool rememberAccount = matchedAccount != null;
  late String account =
      old?.account ??
      matchedAccount ??
      widget.account ??
      (isSmsDraft && widget.ledger.accounts.length > 1
          ? ''
          : widget.ledger.accounts.first.name);
  bool get isTransfer => widget.transfer || old?.isTransfer == true;
  late String destination =
      old?.destination ??
      widget.ledger.accounts.firstWhere((a) => a.name != account).name;
  late String category =
      old?.category ??
      (income
          ? 'Salary'
          : widget.alert != null
          ? 'Other'
          : 'Food');
  late DateTime date =
      old?.date ?? widget.alertDate ?? dateOnly(DateTime.now());
  late bool repeat = old?.monthly ?? false;
  late bool trackRepayment = old?.tracksRepayment ?? false;
  late final List<_ShareDraft> shareDrafts = [
    if (old != null)
      for (final s in old!.shares)
        _ShareDraft(
          name: s.name ?? '',
          amount: decimal(s.amount),
          repaid: s.repaid,
          repaidAt: s.repaidAt,
        ),
  ];
  int splitPeople = 2;
  late String note = old?.note ?? widget.alert?.note ?? '';
  late String raw = initial == null ? '' : decimal(initial!);
  final form = GlobalKey<FormState>();
  late PaymentLocation? location = old?.location ?? widget.draft?.location;
  bool updatingLocation = false;
  bool findingLocation = false;
  bool autoTagged = false;
  String? locationMessage;

  @override
  void initState() {
    super.initState();
    if (widget.ledger.tagNewTransactions &&
        widget.original == null &&
        widget.alert == null &&
        !widget.transfer) {
      findingLocation = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !findingLocation) return;
        try {
          final fix = await readPaymentLocation();
          if (mounted &&
              findingLocation &&
              !saving &&
              date == dateOnly(DateTime.now()) &&
              location == null &&
              fix != null) {
            setState(() {
              location = fix;
              autoTagged = true;
            });
          }
        } on PlatformException catch (e) {
          if (mounted && findingLocation) {
            setState(() => locationMessage = paymentLocationError(e.code));
          }
        } on MissingPluginException {
          // The Android location bridge is unavailable on other platforms.
        } finally {
          if (mounted && findingLocation) {
            setState(() => findingLocation = false);
          }
        }
      });
    }
  }

  @override
  void dispose() {
    for (final draft in shareDrafts) {
      draft.dispose();
    }
    if (findingLocation) {
      unawaited(device.invokeMethod<void>('cancelPaymentLocation'));
    }
    super.dispose();
  }

  void _toggleRepayment(bool enabled) {
    setState(() {
      trackRepayment = enabled;
      if (enabled && shareDrafts.isEmpty) {
        final total = paise(raw) ?? 0;
        shareDrafts.add(
          _ShareDraft(amount: total > 0 ? decimal(total) : ''),
        );
      }
    });
  }

  void _applyFullRepayment() {
    final total = paise(raw) ?? 0;
    if (total <= 0) return;
    final existingName = shareDrafts.isNotEmpty ? shareDrafts.first.name.text : '';
    final existingRepaid = shareDrafts.isNotEmpty ? shareDrafts.first.repaid : 0;
    final existingAt = shareDrafts.isNotEmpty ? shareDrafts.first.repaidAt : null;
    for (final draft in shareDrafts) {
      draft.dispose();
    }
    setState(() {
      shareDrafts
        ..clear()
        ..add(
          _ShareDraft(
            name: existingName,
            amount: decimal(total),
            repaid: existingRepaid.clamp(0, total),
            repaidAt: existingRepaid > 0 ? existingAt : null,
          ),
        );
    });
  }

  void _applyEqualSplit(int people) {
    final total = paise(raw) ?? 0;
    if (total < people || people < 2) return;
    final each = total ~/ people;
    final existingNames = [for (final d in shareDrafts) d.name.text];
    for (final draft in shareDrafts) {
      draft.dispose();
    }
    setState(() {
      splitPeople = people;
      shareDrafts.clear();
      for (var i = 0; i < people - 1; i++) {
        shareDrafts.add(
          _ShareDraft(
            name: i < existingNames.length ? existingNames[i] : '',
            amount: decimal(each),
          ),
        );
      }
    });
  }

  void _addShareDraft() {
    setState(() => shareDrafts.add(_ShareDraft()));
  }

  void _removeShareDraft(int index) {
    setState(() {
      final removed = shareDrafts.removeAt(index);
      removed.dispose();
      if (shareDrafts.isEmpty) trackRepayment = false;
    });
  }

  List<RepaymentShare>? _buildShares(int totalPaise) {
    if (!trackRepayment || income || isTransfer) return const [];
    final built = <RepaymentShare>[];
    var sum = 0;
    for (final draft in shareDrafts) {
      final shareAmount = paise(draft.amount.text) ?? 0;
      if (shareAmount <= 0 || shareAmount < draft.repaid) return null;
      sum += shareAmount;
      final cleanName = draft.name.text.trim();
      built.add(
        RepaymentShare(
          name: cleanName.isEmpty ? null : cleanName,
          amount: shareAmount,
          repaid: draft.repaid,
          repaidAt: draft.repaidAt,
        ),
      );
    }
    if (built.isEmpty || sum > totalPaise) return null;
    return built;
  }

  void stopLocationLookup() {
    if (!findingLocation) return;
    setState(() => findingLocation = false);
    unawaited(device.invokeMethod<void>('cancelPaymentLocation'));
  }

  Future<void> changeLocation(PaymentLocation? value) async {
    setState(() => updatingLocation = true);
    try {
      if (widget.draft case final draft?) {
        await device.invokeMethod<bool>('setDraftLocation', {
          'id': draft.id,
          'location': value?.toJson(),
        });
      }
      if (mounted) {
        setState(() {
          location = value;
          autoTagged = false;
          locationMessage = null;
        });
      }
    } on PlatformException {
      if (mounted) {
        notice(
          context,
          'Could not update the draft location. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => updatingLocation = false);
    }
  }

  bool saving = false;
  String? error;
  Future<void> save({bool delete = false}) async {
    if (saving || (!delete && !form.currentState!.validate())) return;
    if (delete) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Delete entry?', style: title(24)),
          content: Text(
            repeat
                ? 'Future repeats will also stop. Previously posted entries stay in your ledger.'
                : 'This will update your balance and reports.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }
    if (!delete) {
      final totalPaise = paise(raw) ?? 0;
      final builtShares = _buildShares(totalPaise);
      if (builtShares == null) {
        setState(() {
          error = 'Check the shared amounts — others cannot owe more than the total.';
        });
        return;
      }
    }
    final result = delete
        ? EntryResult.deleted
        : old != null
        ? EntryResult.edited
        : income && !isTransfer
        ? EntryResult.income
        : EntryResult.expense;
    final totalPaise = delete ? 0 : paise(raw)!;
    final shares = delete ? const <RepaymentShare>[] : _buildShares(totalPaise)!;
    stopLocationLookup();
    setState(() => saving = true);
    final ok = await widget.commit((book) {
      if (delete) {
        book.remove(old!.id);
        return;
      }
      book.put(
        Entry(
          id: old?.id ?? book.nextId,
          account: account,
          category: isTransfer ? '' : category,
          amount: totalPaise * (income && !isTransfer ? 1 : -1),
          note: note.trim(),
          date: date,
          monthly: repeat && !isTransfer,
          source: old?.source,
          destination: isTransfer ? destination : null,
          location: location,
          shares: shares,
          sms: widget.sms ?? old?.sms,
        ),
        DateTime.now(),
      );
      if (isSmsDraft && rememberAccount) {
        book.rememberSmsAccount(widget.sms!, account);
      } else if (isSmsDraft && account == matchedAccount) {
        book.rememberSmsAccount(widget.sms!, null);
      }
    });
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, result);
    } else {
      setState(() {
        saving = false;
        error = 'Save failed. Please try again.';
      });
      widget.onSaveFailed();
    }
  }

  @override
  Widget build(BuildContext context) => Form(
    key: form,
    child: Sheet([
      Text(
        isTransfer
            ? (old == null ? 'New transfer' : 'Edit transfer')
            : old != null
            ? 'Edit transaction'
            : widget.alert != null
            ? (widget.sms?.source == null
                  ? 'Review bank alert'
                  : 'Review payment alert')
            : 'New transaction',
        style: title(26),
      ),
      if (widget.alert != null)
        const Text('Check the amount, date and account before saving.'),
      if (!isTransfer)
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Expense')),
            ButtonSegment(value: true, label: Text('Income')),
          ],
          selected: {income},
          onSelectionChanged: (value) => setState(() {
            income = value.first;
            category = income ? 'Salary' : 'Food';
          }),
        ),
      TextFormField(
        initialValue: raw,
        onChanged: (value) => setState(() => raw = value),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: title(30),
        decoration: const InputDecoration(
          labelText: 'Amount',
          prefixText: '₹ ',
        ),
        validator: (s) => (paise(s ?? '') ?? 0) <= 0
            ? 'Enter a positive amount with up to two decimals'
            : null,
      ),
      DropdownButtonFormField<String>(
        initialValue: account.isEmpty ? null : account,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: isTransfer ? 'From account' : 'Account',
        ),
        items: [
          for (final a in widget.ledger.accounts)
            DropdownMenuItem(
              value: a.name,
              child: Text(a.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        validator: (value) => value == null ? 'Choose an account' : null,
        onChanged: (v) => setState(() {
          if (isTransfer && destination == v) destination = account;
          account = v!;
          rememberAccount = account == matchedAccount;
        }),
      ),
      if (isSmsDraft &&
          widget.sms!.accountMatchKey != null &&
          account.isNotEmpty)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: Text('Remember $account for ${widget.sms!.accountLabel}'),
          subtitle: account == matchedAccount
              ? const Text('Clear this to forget the match when you save.')
              : null,
          value: rememberAccount,
          onChanged: saving
              ? null
              : (value) => setState(() => rememberAccount = value!),
        ),
      if (isTransfer)
        DropdownButtonFormField<String>(
          key: ValueKey(account),
          initialValue: destination,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'To account'),
          items: [
            for (final a in widget.ledger.accounts)
              if (a.name != account)
                DropdownMenuItem(value: a.name, child: Text(a.name)),
          ],
          onChanged: (v) => setState(() => destination = v!),
        ),
      if (!isTransfer)
        Wrap(
          spacing: 7,
          children: [
            for (final item in widget.ledger.categories)
              ChoiceChip(
                label: Text(item),
                selected: category == item,
                onSelected: (_) => setState(() => category = item),
              ),
          ],
        ),
      TextFormField(
        initialValue: note,
        onChanged: (v) => note = v,
        inputFormatters: [LengthLimitingTextInputFormatter(90)],
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Description (optional)'),
      ),
      OutlinedButton.icon(
        icon: const Icon(Icons.event_rounded),
        label: Text(dayName(date)),
        onPressed: () async {
          final picked = await showDatePicker(
            context: context,
            initialDate: date,
            firstDate: DateTime(2000),
            lastDate: DateTime.now(),
          );
          if (picked != null && mounted) {
            if (picked != dateOnly(DateTime.now())) stopLocationLookup();
            setState(() {
              date = picked;
              if (autoTagged && picked != dateOnly(DateTime.now())) {
                location = null;
                autoTagged = false;
              }
            });
          }
        },
      ),
      if ((widget.sms ?? old?.sms) case final sms?)
        SmsSourceDetails(
          details: sms,
          possibleDuplicate: widget.possibleDuplicate,
        ),
      if (!isTransfer) ...[
        if (findingLocation) const Text('Looking for a location estimate…'),
        if (locationMessage case final message?) Text(message),
        if (location case final place?)
          Text(describePaymentLocation(context, place)),
        Wrap(
          children: [
            TextButton.icon(
              icon: const Icon(Icons.place_outlined),
              label: Text(
                location == null
                    ? 'Add payment location'
                    : 'Change payment location',
              ),
              onPressed: saving || updatingLocation
                  ? null
                  : () async {
                      stopLocationLookup();
                      final picked = await sheet<PaymentLocation>(
                        context,
                        LocationPicker(
                          initial: location,
                          recentPlaces: _recentPlaces(),
                        ),
                      );
                      if (mounted && picked != null) {
                        await changeLocation(picked);
                      }
                    },
            ),
            if (location != null)
              TextButton(
                onPressed: saving || updatingLocation
                    ? null
                    : () => changeLocation(null),
                child: const Text('Remove location'),
              ),
          ],
        ),
      ],
      if (!income && !isTransfer) ...[
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.handshake_outlined),
          title: const Text('Track repayment'),
          subtitle: const Text('Split or track who owes you'),
          value: trackRepayment,
          onChanged: saving ? null : _toggleRepayment,
        ),
        if (trackRepayment) _buildRepaymentEditor(context),
      ],
      if (!isTransfer && old?.source == null)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Repeat monthly'),
          subtitle: repeat
              ? const Text(
                  'Starts next month on this day, or the last day of a shorter month.',
                )
              : null,
          value: repeat,
          onChanged: (v) => setState(() => repeat = v),
        ),
      if (error != null) Text(error!),
      FilledButton(
        onPressed: saving || updatingLocation ? null : () => save(),
        child: Text(
          old != null
              ? 'Save changes'
              : isTransfer
              ? 'Save transfer'
              : 'Save entry',
        ),
      ),
      if (old != null)
        TextButton(
          onPressed: saving || updatingLocation
              ? null
              : () => save(delete: true),
          child: const Text('Delete entry'),
        ),
    ]),
  );

  List<({String label, PaymentLocation location})> _recentPlaces() {
    final seen = <String>{};
    final places = <({String label, PaymentLocation location})>[];
    for (final entry in widget.ledger.entries.reversed) {
      final place = entry.location;
      if (place == null || !seen.add(place.coordinates)) continue;
      final label = entry.note.isNotEmpty
          ? entry.note
          : (entry.sms?.counterparty ?? entry.category);
      places.add((
        label: '$label · ${place.coordinates}',
        location: place,
      ));
      if (places.length >= 5) break;
    }
    return places;
  }

  Widget _buildRepaymentEditor(BuildContext context) {
    final total = paise(raw) ?? 0;
    var others = 0;
    for (final draft in shareDrafts) {
      others += paise(draft.amount.text) ?? 0;
    }
    final ownShare = total - others;
    final knownNames = widget.ledger.repaymentNames;
    final scheme = Theme.of(context).colorScheme;
    return Panel(
      padding: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ActionChip(
                label: const Text('Full amount'),
                onPressed: saving || total <= 0 ? null : _applyFullRepayment,
              ),
              for (final count in [2, 3, 4])
                ActionChip(
                  label: Text('Split $count'),
                  onPressed: saving || total < count
                      ? null
                      : () => _applyEqualSplit(count),
                ),
            ],
          ),
          for (var i = 0; i < shareDrafts.length; i++)
            _ShareDraftRow(
              draft: shareDrafts[i],
              index: i,
              saving: saving,
              knownNames: knownNames,
              onChanged: () => setState(() {}),
              onRemove: () => _removeShareDraft(i),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: saving ? null : _addShareDraft,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: const Text('Add person'),
            ),
          ),
          if (total > 0)
            Text(
              ownShare >= 0
                  ? 'Your share: ${money(ownShare)} · Others owe: ${money(others)}'
                  : 'Shares exceed total by ${money(-ownShare)}',
              style: body(
                13,
                color: ownShare >= 0 ? scheme.onSurfaceVariant : scheme.error,
              ),
            ),
        ],
      ),
    );
  }
}

class _ShareDraft {
  _ShareDraft({
    String name = '',
    String amount = '',
    this.repaid = 0,
    this.repaidAt,
  }) : name = TextEditingController(text: name),
       amount = TextEditingController(text: amount);

  final TextEditingController name;
  final TextEditingController amount;
  final int repaid;
  final DateTime? repaidAt;

  void dispose() {
    name.dispose();
    amount.dispose();
  }
}

class _ShareDraftRow extends StatelessWidget {
  const _ShareDraftRow({
    required this.draft,
    required this.index,
    required this.saving,
    required this.knownNames,
    required this.onChanged,
    required this.onRemove,
  });

  final _ShareDraft draft;
  final int index;
  final bool saving;
  final List<String> knownNames;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Expanded(
          flex: 3,
          child: TextFormField(
            controller: draft.name,
            enabled: !saving,
            textCapitalization: TextCapitalization.words,
            inputFormatters: [LengthLimitingTextInputFormatter(32)],
            decoration: InputDecoration(
              labelText: 'Person ${index + 1} (optional)',
              suffixIcon: knownNames.isEmpty
                  ? null
                  : PopupMenuButton<String>(
                      tooltip: 'Choose saved name',
                      icon: const Icon(Icons.arrow_drop_down),
                      onSelected: (value) {
                        draft.name.text = value;
                        onChanged();
                      },
                      itemBuilder: (_) => [
                        for (final name in knownNames)
                          PopupMenuItem(value: name, child: Text(name)),
                      ],
                    ),
            ),
          ),
        ),
        Expanded(
          flex: 2,
          child: TextFormField(
            controller: draft.amount,
            enabled: !saving,
            onChanged: (_) => onChanged(),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Owes',
              prefixText: '₹ ',
            ),
            validator: (value) {
              final share = paise(value ?? '') ?? 0;
              if (share <= 0) return 'Enter amount';
              if (share < draft.repaid) {
                return 'Min ${money(draft.repaid)}';
              }
              return null;
            },
          ),
        ),
        IconButton(
          tooltip: 'Remove share',
          onPressed: saving ? null : onRemove,
          icon: const Icon(Icons.close_rounded),
        ),
      ],
    );
  }
}

Future<bool?> addItem(
  BuildContext context,
  Ledger ledger,
  Commit commit, {
  required bool account,
}) async {
  final form = GlobalKey<FormState>();
  var name = '';
  var amount = '';
  final names = account
      ? ledger.accounts.map((a) => a.name)
      : ledger.categories;
  var busy = false;
  String? error;
  return sheet<bool>(
    context,
    StatefulBuilder(
      builder: (context, redraw) => Form(
        key: form,
        child: Sheet([
          Text(account ? 'New account' : 'New category', style: title(25)),
          TextFormField(
            onChanged: (v) => name = v.trim(),
            textCapitalization: TextCapitalization.words,
            inputFormatters: [
              LengthLimitingTextInputFormatter(account ? 32 : 20),
            ],
            decoration: InputDecoration(
              labelText: account ? 'Account name' : 'Category name',
            ),
            validator: (_) => name.isEmpty
                ? 'Enter a name'
                : names.any((n) => n.toLowerCase() == name.toLowerCase())
                ? 'This name already exists'
                : null,
          ),
          if (account)
            TextFormField(
              onChanged: (v) => amount = v,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Opening balance',
                prefixText: '₹ ',
                hintText: '0',
              ),
              validator: (_) => amount.isNotEmpty && paise(amount) == null
                  ? 'Enter a valid amount'
                  : null,
            ),
          if (error != null) Text(error!),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (!form.currentState!.validate()) return;
                    redraw(() => busy = true);
                    final ok = await commit((book) {
                      if (account) {
                        book.accounts.add(Account(name, paise(amount) ?? 0));
                      } else {
                        book.categories.add(name);
                      }
                    });
                    if (!context.mounted) return;
                    if (ok) {
                      Navigator.pop(context, true);
                    } else {
                      redraw(() {
                        busy = false;
                        error = 'Please try again.';
                      });
                    }
                  },
            child: Text(account ? 'Add account' : 'Add category'),
          ),
        ]),
      ),
    ),
  );
}

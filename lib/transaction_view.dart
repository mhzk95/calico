import 'package:flutter/material.dart';

import 'ledger.dart';
import 'payment_location.dart';
import 'style.dart';

IconData _categoryIcon(Entry entry) {
  if (entry.isTransfer) return Icons.swap_horiz_rounded;
  return switch (entry.category.trim().toLowerCase()) {
    'food' => Icons.restaurant_rounded,
    'travel' => Icons.directions_transit_rounded,
    'shopping' => Icons.shopping_bag_rounded,
    'home' => Icons.cottage_rounded,
    'bills' => Icons.receipt_long_rounded,
    'health' => Icons.medical_services_rounded,
    'fun' => Icons.celebration_rounded,
    'salary' => Icons.work_rounded,
    _ => Icons.sell_rounded,
  };
}

String _amount(Entry e, String? account) {
  if (!e.isTransfer) return money(e.amount, signed: true);
  if (account == null) return money(e.amount.abs());
  return money(e.amountFor(account), signed: true);
}

class _Badge extends StatelessWidget {
  const _Badge(this.entry, this.color, this.size);
  final Entry entry;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tile = Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * .22),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(size * .32),
      ),
      child: FittedBox(child: Icon(_categoryIcon(entry), color: ink)),
    );
    return MediaQuery.disableAnimationsOf(context)
        ? tile
        : Hero(tag: 'category-${entry.id}', child: tile);
  }
}

class TransactionRow extends StatelessWidget {
  const TransactionRow({
    super.key,
    required this.entry,
    required this.color,
    required this.filteredAccount,
    required this.showDate,
    required this.onOpen,
  });
  final Entry entry;
  final Color color;
  final String? filteredAccount;
  final bool showDate;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final category = e.isTransfer ? 'Transfer' : e.category;
    final subtitle = [
      if (showDate) dayName(e.date),
      if (e.note.isNotEmpty) category,
      e.isTransfer ? '${e.account} → ${e.destination}' : e.account,
      if (e.monthly || e.source != null) 'Monthly',
      if (e.repayment case final repayment?) repayment.label,
    ].join(' · ');
    final amount = Text(_amount(e, filteredAccount), style: title(18));
    final card = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        padding: 0,
        child: InkWell(
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                _Badge(e, color, 44),
                const SizedBox(width: 12),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final name = Text(
                        e.note.isEmpty ? category : e.note,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: body(16),
                      );
                      final wide =
                          bounds.maxWidth >=
                          MediaQuery.textScalerOf(context).scale(235);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (wide)
                            Row(
                              children: [
                                Expanded(child: name),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: amount,
                                  ),
                                ),
                              ],
                            )
                          else
                            name,
                          Text(
                            subtitle,
                            style: body(
                              13,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          if (!wide) amount,
                        ],
                      );
                    },
                  ),
                ),
                const Icon(Icons.chevron_right_rounded, size: 18),
              ],
            ),
          ),
        ),
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return card;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      child: card,
      builder: (_, progress, child) => Transform.translate(
        offset: Offset(0, 8 * (1 - progress)),
        child: child,
      ),
    );
  }
}

enum TransactionAction { edit, toggleRepayment }

Route<TransactionAction> transactionRoute(
  BuildContext context,
  Entry e,
  Color color,
  String? account, {
  Future<bool> Function(int shareIndex, int repaidAmount)? onShareRepaid,
}) {
  final duration = MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 340);
  return PageRouteBuilder<TransactionAction>(
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    transitionsBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
      child: child,
    ),
    pageBuilder: (context, animation, _) => _TransactionDetailsPage(
      entry: e,
      color: color,
      account: account,
      animation: animation,
      onShareRepaid: onShareRepaid,
    ),
  );
}

Future<int?> promptPartialRepayment(
  BuildContext context,
  RepaymentShare share,
) {
  final form = GlobalKey<FormState>();
  var raw = decimal(share.repaid > 0 ? share.repaid : share.amount);
  return showDialog<int>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Repayment from ${share.displayName}', style: title(22)),
      content: Form(
        key: form,
        child: TextFormField(
          initialValue: raw,
          autofocus: true,
          onChanged: (value) => raw = value,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Repaid so far (of ${money(share.amount)})',
            prefixText: '₹ ',
          ),
          validator: (value) {
            final amount = paise(value ?? '');
            if (amount == null || amount < 0 || amount > share.amount) {
              return 'Enter between ₹0 and ${money(share.amount)}';
            }
            return null;
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!form.currentState!.validate()) return;
            Navigator.pop(context, paise(raw)!);
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}

class ShareRepaymentTile extends StatelessWidget {
  const ShareRepaymentTile({
    super.key,
    required this.share,
    required this.onToggle,
    required this.onPartial,
  });

  final RepaymentShare share;
  final VoidCallback? onToggle;
  final VoidCallback? onPartial;

  @override
  Widget build(BuildContext context) {
    final subtitle = share.isRepaid
        ? 'Repaid ${money(share.amount)}'
        : share.repaid > 0
        ? '${money(share.remaining)} left of ${money(share.amount)}'
        : '${money(share.amount)} awaiting';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(share.displayName, style: body(15)),
        Text(
          subtitle,
          style: body(
            13,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Wrap(
          spacing: 4,
          children: [
            TextButton.icon(
              onPressed: onToggle,
              icon: Icon(
                share.isRepaid ? Icons.undo_rounded : Icons.check_rounded,
                size: 18,
              ),
              label: Text(share.isRepaid ? 'Reopen' : 'Mark as repaid'),
            ),
            if (onPartial != null)
              TextButton(onPressed: onPartial, child: const Text('Partial')),
          ],
        ),
      ],
    );
  }
}

class _TransactionDetailsPage extends StatefulWidget {
  const _TransactionDetailsPage({
    required this.entry,
    required this.color,
    required this.account,
    required this.animation,
    this.onShareRepaid,
  });

  final Entry entry;
  final Color color;
  final String? account;
  final Animation<double> animation;
  final Future<bool> Function(int shareIndex, int repaidAmount)? onShareRepaid;

  @override
  State<_TransactionDetailsPage> createState() =>
      _TransactionDetailsPageState();
}

class _TransactionDetailsPageState extends State<_TransactionDetailsPage> {
  late Entry e = widget.entry;

  Future<void> _updateShare(int index, int repaidAmount) async {
    final callback = widget.onShareRepaid;
    if (callback == null) return;
    if (!await callback(index, repaidAmount) || !mounted) return;
    final updated = List<RepaymentShare>.of(e.shares);
    updated[index] = repaidAmount == 0
        ? updated[index].copyWith(repaid: 0, clearRepaidAt: true)
        : updated[index].copyWith(
            repaid: repaidAmount,
            repaidAt: DateTime.now(),
          );
    setState(() {
      e = Entry.read({
        ...e.toJson(),
        'shares': [for (final s in updated) s.toJson()],
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Transaction details'),
        actions: [
          IconButton(
            tooltip: 'Edit transaction',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.pop(context, TransactionAction.edit),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                Panel(
                  color: Color.alphaBlend(
                    color.withValues(alpha: .18),
                    Theme.of(context).colorScheme.surface,
                  ),
                  child: Column(
                    spacing: 10,
                    children: [
                      SizedBox.square(
                        dimension: 104,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            ScaleTransition(
                              scale: widget.animation
                                  .drive(CurveTween(curve: Curves.easeOutCubic))
                                  .drive(Tween(begin: .62, end: 1.0)),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: color.withValues(alpha: .32),
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                            _Badge(e, color, 68),
                          ],
                        ),
                      ),
                      Text(
                        e.isTransfer ? 'Transfer' : e.category,
                        style: body(18),
                      ),
                      Text(
                        _amount(e, widget.account),
                        textAlign: TextAlign.center,
                        style: title(36),
                      ),
                      Text(
                        e.isTransfer
                            ? 'Account transfer'
                            : e.amount < 0
                            ? 'Expense'
                            : 'Income',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (e.repayment case final repayment?) ...[
                  Panel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 8,
                      children: [
                        Text(repayment.label, style: title(22)),
                        Text(
                          e.ownShareAmount > 0
                              ? 'Your share ${money(e.ownShareAmount)} · Owed ${money(e.owedAmount)} · Remaining ${money(e.outstandingAmount)}'
                              : 'Full amount owed ${money(e.owedAmount)} · Remaining ${money(e.outstandingAmount)}',
                          style: body(
                            13,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        for (var i = 0; i < e.shares.length; i++)
                          ShareRepaymentTile(
                            share: e.shares[i],
                            onToggle: widget.onShareRepaid == null
                                ? null
                                : () => _updateShare(
                                    i,
                                    e.shares[i].isRepaid
                                        ? 0
                                        : e.shares[i].amount,
                                  ),
                            onPartial: widget.onShareRepaid == null
                                ? null
                                : () async {
                                    final amount = await promptPartialRepayment(
                                      context,
                                      e.shares[i],
                                    );
                                    if (amount != null) {
                                      await _updateShare(i, amount);
                                    }
                                  },
                          ),
                        FilledButton.tonalIcon(
                          onPressed: () => Navigator.pop(
                            context,
                            TransactionAction.toggleRepayment,
                          ),
                          icon: Icon(
                            repayment == Repayment.repaid
                                ? Icons.undo_rounded
                                : Icons.check_rounded,
                          ),
                          label: Text(
                            repayment == Repayment.repaid
                                ? 'Reopen repayment'
                                : 'Mark as repaid',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],
                Panel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 14,
                    children: [
                      for (final (label, value) in [
                        ('Date', dayName(e.date)),
                        if (e.location case final place?)
                          (
                            'Payment location',
                            describePaymentLocation(context, place),
                          ),
                        (e.isTransfer ? 'From account' : 'Account', e.account),
                        if (e.destination != null)
                          ('To account', e.destination!),
                        if (e.note.isNotEmpty) ('Note', e.note),
                        if (e.monthly || e.source != null)
                          ('Repeat', 'Monthly'),
                        if (e.sms?.counterparty case final String merchant)
                          ('Counterparty', merchant),
                        if (e.sms?.reference case final String ref)
                          ('Payment reference', ref),
                      ])
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              style: body(
                                13,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            Text(value, style: body(17)),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

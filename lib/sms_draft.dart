import 'package:flutter/material.dart';

import 'ledger.dart';
import 'payment_capture.dart';
import 'style.dart';

class SmsDraft {
  SmsDraft.read(Map<Object?, Object?> row)
    : location = PaymentLocation.parse(row['location']),
      possibleDuplicate = row['possibleDuplicate'] == true,
      id = row['id'] as String,
      amount = row['amount'] as int,
      details = SmsDetails.read(row);

  final String id;
  final int amount;
  final SmsDetails details;
  final PaymentLocation? location;
  final bool possibleDuplicate;

  String get title => details.counterparty ?? 'UPI payment';
}

String paymentDraftSource(SmsDetails details) =>
    paymentAppNames[details.source] ?? 'SMS';

String smsReceiptTime(BuildContext context, SmsDetails details) {
  final formatted = MaterialLocalizations.of(context).formatTimeOfDay(
    TimeOfDay.fromDateTime(details.received),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${dayName(details.received)} at $formatted';
}

class SmsSourceDetails extends StatelessWidget {
  const SmsSourceDetails({
    super.key,
    required this.details,
    this.possibleDuplicate = false,
  });

  final SmsDetails details;
  final bool possibleDuplicate;

  @override
  Widget build(BuildContext context) {
    final date = DateTime.tryParse(details.transactionDate ?? '');
    final time = details.transactionTime;
    final account = details.accountLabel;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          Text('From ${paymentDraftSource(details)}', style: title(16)),
          if (possibleDuplicate)
            const Text(
              'Possible duplicate. Check your inbox and Activity before saving.',
            ),
          if (details.counterparty != null) Text(details.counterparty!),
          if (account.isNotEmpty) Text(account),
          if (date != null)
            Text(
              'Transaction ${dayName(date)}${time == null ? '' : ' at $time'}',
            ),
          Text('Received ${smsReceiptTime(context, details)}'),
          if (details.reference != null)
            Text('UPI reference ${details.reference}'),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'device.dart';
import 'style.dart';

const paymentAppNames = {
  'googlePay': 'Google Pay',
  'paytm': 'Paytm',
  'phonePe': 'PhonePe',
};

class PaymentCaptureSettings extends StatefulWidget {
  const PaymentCaptureSettings({super.key});

  @override
  State<PaymentCaptureSettings> createState() => _PaymentCaptureSettingsState();
}

class _PaymentCaptureSettingsState extends State<PaymentCaptureSettings>
    with WidgetsBindingObserver {
  Map<String, bool>? _status;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final status = await device.invokeMapMethod<String, bool>(
        'paymentCaptureStatus',
      );
      if (mounted) {
        setState(() {
          _status = status;
          if (status == null) {
            _error = 'Payment capture settings are unavailable.';
          }
        });
      }
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not check notification access.');
      }
    }
  }

  Future<void> _change(String method, [Object? arguments]) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ok = await device.invokeMethod<bool>(method, arguments);
      if (!mounted) return;
      if (ok != true) {
        setState(() => _error = 'Could not change payment capture settings.');
      }
      await _refresh();
    } on PlatformException {
      if (mounted) {
        setState(() => _error = 'Could not change payment capture settings.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAccess(bool alreadyGranted) async {
    if (!alreadyGranted) {
      final consent = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Allow payment app capture?'),
          content: const SingleChildScrollView(
            child: Text(
              'Android can give Calico access to notifications across apps, '
              'including while Calico is closed. Calico reads notification text '
              'from the payment apps you select and keeps the amount, time, '
              'payment app, and any merchant name or UPI reference it recognizes '
              'in your local Payment inbox. Calico does not upload or share '
              'notification text. You can turn capture off in Calico or revoke '
              'notification access in Android settings.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Continue to Android Settings'),
            ),
          ],
        ),
      );
      if (!mounted || consent != true) return;
    }
    await _change('openNotificationAccess');
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final access = status?['access'] == true;
    return Sheet([
      Text('Payment app capture', style: title(25)),
      const Text(
        'Android notification access lets Calico receive notifications across apps. '
        'Calico processes only new notifications from the payment apps you choose. '
        'Draft details stay on this device, and you review each draft before saving.',
      ),
      const Text(
        'This pilot recognizes certain payment alerts in English. '
        'You can still share or paste a payment alert when capture misses it.',
      ),
      if (_error case final error?) Text(error),
      if (status != null) ...[
        Text(
          access ? 'Notification access is on' : 'Notification access is off',
        ),
        for (final app in paymentAppNames.entries)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(app.value),
            value: status[app.key] == true,
            onChanged: _busy
                ? null
                : (enabled) => _change('setPaymentSource', {
                    'source': app.key,
                    'enabled': enabled,
                  }),
          ),
      ],
      FilledButton.tonal(
        onPressed: _busy || status == null ? null : () => _openAccess(access),
        child: Text(
          access ? 'Manage Android access' : 'Open Android notification access',
        ),
      ),
    ]);
  }
}

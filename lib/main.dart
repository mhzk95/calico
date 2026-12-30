import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'companion/calico_companion.dart';
import 'companion/christmas_banner.dart';
import 'companion/transaction_feedback.dart';
import 'companion/calico_scene.dart';
import 'dashboard.dart';
import 'device.dart';
import 'ledger.dart';
import 'style.dart';

void main() => runApp(const CalicoApp());

class CalicoApp extends StatefulWidget {
  const CalicoApp({super.key});
  @override
  State<CalicoApp> createState() => _CalicoAppState();
}

class _CalicoAppState extends State<CalicoApp> with WidgetsBindingObserver {
  final navigator = GlobalKey<NavigatorState>();
  final messages = GlobalKey<ScaffoldMessengerState>();
  final dashboard = GlobalKey<DashboardState>();
  final feedback = ValueNotifier<TransactionFeedback?>(null);
  Ledger? ledger;
  Map<String, bool>? status;
  var error = false;
  int session = 0;
  ThemeMode theme = ThemeMode.system;
  bool saving = false;
  bool opening = false;
  bool autoBiometrics = true;
  int biometricOpening = 0;
  Timer? midnight;
  Timer? backgroundLock;
  String? pendingBackupNotice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    device.setMethodCallHandler((call) async {
      if (call.method == 'received') await dashboard.currentState?.readShared();
      if (call.method == 'widgetAction') {
        unawaited(dashboard.currentState?.readWidgetAction());
      }
      if (call.method == 'reviewPayment') {
        unawaited(dashboard.currentState?.readPaymentReview());
      }
      if (call.method == 'smsDraftsChanged') {
        await dashboard.currentState?.refreshSmsDrafts();
      }
      if (call.method == 'sessionExpired' && ledger != null) lock();
      if (call.method == 'offerBiometricUnlock' && ledger == null) {
        setState(() {
          autoBiometrics = true;
          biometricOpening++;
        });
      }
      if (call.method == 'background' && ledger == null) {
        setState(() => session++);
        unawaited(device.invokeMethod<void>('lock'));
        load();
      }
    });
    load();
    checkInterruptedBackup();
  }

  Future<void> load() async {
    try {
      final info = await device.invokeMapMethod<String, bool>('status');
      if (mounted) {
        setState(() {
          status = info!;
          error = false;
        });
        flushBackupNotice();
      }
    } catch (_) {
      if (mounted) setState(() => error = true);
    }
  }

  Future<void> checkInterruptedBackup() async {
    try {
      if (await device.invokeMethod<bool>('takeInterruptedBackup') == true) {
        backupNotice('Backup operation interrupted. Please try again.');
      }
    } on PlatformException {
      // Status and unlock still work if the optional recovery check fails.
    } on MissingPluginException {
      // A Flutter hot restart can briefly run with an older Android host.
    }
  }

  void backupNotice(String message) {
    if (!mounted) return;
    pendingBackupNotice = message;
    flushBackupNotice();
  }

  void onOpeningChanged(bool playing) {
    opening = playing;
    if (!playing) flushBackupNotice();
  }

  void flushBackupNotice() {
    if (pendingBackupNotice == null || status == null || opening) return;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted || opening || status == null) return;
      final state = binding.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      final messenger = messages.currentState;
      final message = pendingBackupNotice;
      if (messenger == null || message == null) return;
      pendingBackupNotice = null;
      messenger.showSnackBar(SnackBar(content: Text(message)));
    });
    binding.ensureVisualUpdate();
  }

  Future<void> backup(BackupAction action, String password) async {
    try {
      if (action == BackupAction.export) {
        if (await device.invokeMethod<bool>('export', password) == true) {
          backupNotice('Encrypted backup saved');
        }
      } else if (action == BackupAction.verify) {
        final payload = await device.invokeMethod<String>(
          'verifyBackup',
          password,
        );
        if (!mounted || payload == null) return;
        Ledger.decode(payload);
        backupNotice('Backup verified. Your ledger was not changed.');
      }
    } on PlatformException catch (e) {
      backupNotice(backupError(e.code));
    } on FormatException {
      backupNotice('The backup doesn’t contain a valid Calico ledger.');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      backgroundLock?.cancel();
      backgroundLock = null;
      load();
      flushBackupNotice();
      dashboard.currentState?.refreshSmsDrafts();
      if (ledger != null && midnight?.isActive != true) unawaited(postDue());
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (ledger != null && status?['liteLock'] != true) {
        backgroundLock ??= Timer(const Duration(minutes: 1), lock);
      }
    }
  }

  void lock({bool manual = false}) {
    backgroundLock?.cancel();
    backgroundLock = null;
    session++;
    midnight?.cancel();
    navigator.currentState?.popUntil((route) => route.isFirst);
    messages.currentState?.clearSnackBars();
    feedback.value = null;
    setState(() {
      ledger = null;
      autoBiometrics = !manual;
    });
    unawaited(device.invokeMethod<void>('lock'));
    load();
  }

  void scheduleDay() {
    midnight?.cancel();
    final now = DateTime.now();
    midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      postDue,
    );
  }

  Future<void> postDue() async {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.paused)
      return;
    final current = ledger;
    if (current == null) return;
    if (saving) {
      midnight = Timer(const Duration(seconds: 1), postDue);
      return;
    }
    final generation = session;
    final now = DateTime.now();
    final next = Ledger.decode(current.encode());
    final firstNew = next.entries.length;
    if (next.applyDue(now)) {
      final ok = await change((book) => book.applyDue(now));
      if (!mounted || generation != session) return;
      if (ok) announceRecurring(next, firstNew);
    }
    if (!mounted || generation != session) return;
    setState(() {});
    scheduleDay();
  }

  void announceRecurring(Ledger next, int firstNew) {
    final expenses = next.entries
        .skip(firstNew)
        .where((entry) => entry.amount < 0)
        .length;
    if (expenses > 0) {
      feedback.value = TransactionFeedback(
        TransactionReaction.recurring,
        count: expenses,
      );
    }
  }

  Future<void> opened(Ledger book) async {
    final generation = session;
    final firstNew = book.entries.length;
    if (book.applyDue(DateTime.now())) {
      await device.invokeMethod('save', book.encode());
    }
    if (!mounted || generation != session) return;
    setState(() {
      opening = false;
      ledger = book;
      status!['exists'] = true;
      theme = ThemeMode.values.byName(book.theme);
    });
    flushBackupNotice();
    announceRecurring(book, firstNew);
    scheduleDay();
  }

  Future<bool> change(
    void Function(Ledger) update, {
    bool showError = true,
    String? smsId,
  }) async {
    if (saving || ledger == null) return false;
    saving = true;
    final generation = session;
    try {
      final next = Ledger.decode(ledger!.encode());
      update(next);
      final encoded = next.encode();
      await device.invokeMethod(
        'save',
        smsId == null ? encoded : {'ledger': encoded, 'smsId': smsId},
      );
      if (!mounted || generation != session) return false;
      setState(() {
        ledger = next;
        theme = ThemeMode.values.byName(next.theme);
      });
      return true;
    } catch (_) {
      if (showError && mounted && generation == session) {
        messages.currentState?.showSnackBar(
          const SnackBar(content: Text('Could not save. Please try again.')),
        );
      }
      return false;
    } finally {
      saving = false;
    }
  }

  @override
  void dispose() {
    midnight?.cancel();
    backgroundLock?.cancel();
    feedback.dispose();
    device.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Calico',
    debugShowCheckedModeBanner: false,
    navigatorKey: navigator,
    scaffoldMessengerKey: messages,
    theme: calicoTheme(Brightness.light),
    darkTheme: calicoTheme(Brightness.dark),
    themeMode: theme,
    builder: (context, child) =>
        TransactionFeedbackLayer(events: feedback, child: child!),
    home: ledger != null
        ? Dashboard(
            key: dashboard,
            ledger: ledger!,
            change: change,
            entryChange: (update) => change(update, showError: false),
            smsEntryChange: (id, update) =>
                change(update, showError: false, smsId: id),
            onFeedback: (event) => feedback.value = event,
            onBackup: backup,
            lock: () => lock(manual: true),
            biometric: status!['enabled']!,
            supported: status!['supported']!,
            onBiometric: (enabled) =>
                setState(() => status!['enabled'] = enabled),
            liteLock: status!['liteLock'] ?? false,
            smsCapture: status!['smsCapture'] ?? false,
            paymentAlerts: status!['paymentAlerts'] ?? false,
            widgetSpending: status!['widgetSpending'] ?? false,
            onWidgetSpending: (visible) =>
                setState(() => status!['widgetSpending'] = visible),
            onPaymentAlerts: (enabled) =>
                setState(() => status!['paymentAlerts'] = enabled),
            onLockMode: (lite) => setState(() => status!['liteLock'] = lite),
            onSmsCapture: (enabled) =>
                setState(() => status!['smsCapture'] = enabled),
          )
        : status != null
        ? Access(
            status: status!,
            session: session,
            onOpen: opened,
            onBiometricUnavailable: load,
            onOpeningChanged: onOpeningChanged,
            autoBiometrics: autoBiometrics,
            biometricOpening: biometricOpening,
          )
        : Scaffold(
            body: Center(
              child: error
                  ? FilledButton(
                      onPressed: load,
                      child: const Text('Retry opening Calico'),
                    )
                  : const CircularProgressIndicator(),
            ),
          ),
  );
}

class Access extends StatefulWidget {
  const Access({
    super.key,
    required this.status,
    required this.session,
    required this.onOpen,
    this.onBiometricUnavailable,
    this.onOpeningChanged,
    this.autoBiometrics = true,
    this.biometricOpening = 0,
  });
  final int session;
  final Map<String, bool> status;
  final Future<void> Function(Ledger) onOpen;
  final VoidCallback? onBiometricUnavailable;
  final ValueChanged<bool>? onOpeningChanged;
  final bool autoBiometrics;
  final int biometricOpening;
  @override
  State<Access> createState() => _AccessState();
}

class _AccessState extends State<Access> with WidgetsBindingObserver {
  final banner = GlobalKey();
  final cat = GlobalKey<CalicoCompanionState>();
  final name = TextEditingController();
  final pin = TextEditingController();
  final confirm = TextEditingController();
  final account = TextEditingController(text: 'Cash');
  final amount = TextEditingController();
  Ledger? restored;
  String? _googleEmail;
  List<Map<String, dynamic>> _driveBackups = const [];
  bool _skipDriveRestore = false;
  bool busy = false;
  bool _triedAutomaticBiometrics = false;
  bool _openingPlaying = false;
  String? error;
  bool get exists => widget.status['exists']!;
  bool get biometricsAvailable =>
      exists &&
      widget.status['enabled'] == true &&
      widget.status['supported'] == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _offerAutomaticBiometrics();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _offerAutomaticBiometrics();
  }

  void _onOpeningChanged(bool playing) {
    _openingPlaying = playing;
    widget.onOpeningChanged?.call(playing);
    if (!playing && mounted) _offerAutomaticBiometrics();
  }

  void _offerAutomaticBiometrics() {
    if (!widget.autoBiometrics ||
        !biometricsAvailable ||
        _triedAutomaticBiometrics) {
      return;
    }
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      if (!mounted ||
          !widget.autoBiometrics ||
          !biometricsAvailable ||
          _triedAutomaticBiometrics ||
          _openingPlaying ||
          busy ||
          pin.text.isNotEmpty) {
        return;
      }
      final state = binding.lifecycleState;
      if (state != null && state != AppLifecycleState.resumed) return;
      submit(biometric: true);
    });
    binding.ensureVisualUpdate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in [name, pin, confirm, account, amount]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(Access oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      pin.clear();
      confirm.clear();
    }
    if (oldWidget.biometricOpening != widget.biometricOpening) {
      _triedAutomaticBiometrics = false;
    }
    _offerAutomaticBiometrics();
  }

  Future<void> run(
    Future<void> Function() task, {
    bool openingBackup = false,
  }) async {
    if (busy) return;
    final attempt = widget.session;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await task();
    } on PlatformException catch (e) {
      if (!mounted || attempt != widget.session) return;
      if (e.code == 'unavailable') widget.onBiometricUnavailable?.call();
      if (e.code == 'locked') pin.clear();
      error = openingBackup
          ? backupError(e.code)
          : switch (e.code) {
              'locked' => pinCooldown(e.details),
              'unavailable' => 'Biometrics unavailable. Use your PIN.',
              _ =>
                'Could not open the data. Check your file or password and retry.',
            };
    } on FormatException {
      error = openingBackup
          ? 'The backup doesn’t contain a valid Calico ledger.'
          : 'Could not load your data. Please retry.';
    } catch (_) {
      error = 'Could not load your data. Please retry.';
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (error != null) cat.currentState?.react(CalicoAction.retry);
      }
    }
  }

  String pinCooldown(Object? detail) {
    if (detail is! int || detail <= 0) {
      return 'Too many attempts. Try again later.';
    }
    final seconds = (detail / 1000).ceil();
    final wait = seconds >= 60 ? (seconds / 60).ceil() : seconds;
    final unit = seconds >= 60 ? 'minute' : 'second';
    return 'Too many attempts. Try again in $wait $unit${wait == 1 ? '' : 's'}.';
  }

  Future<void> submit({bool biometric = false}) => run(() async {
    _triedAutomaticBiometrics = true;
    final attempt = widget.session;
    FocusScope.of(context).unfocus();
    if (!biometric && pin.text.length != 6) {
      error = 'Enter a six-digit PIN.';
      return;
    }
    if (exists) {
      final json = await device.invokeMethod<String>(
        biometric ? 'biometric' : 'unlock',
        biometric ? 'unlock' : pin.text,
      );
      if (!mounted || attempt != widget.session) return;
      if (json == null) {
        if (!biometric) {
          error = 'Incorrect PIN. Try again.';
          pin.clear();
        }
        return;
      }
      await widget.onOpen(Ledger.decode(json));
    } else {
      if (pin.text != confirm.text) {
        error = 'Your PINs don’t match.';
        return;
      }
      final opening = paise(amount.text.isEmpty ? '0' : amount.text);
      if (restored == null &&
          (name.text.trim().isEmpty ||
              account.text.trim().isEmpty ||
              opening == null)) {
        error = 'Enter your name, account name and a valid opening balance.';
        return;
      }
      final book =
          restored ??
          Ledger(name.text.trim(), Account(account.text.trim(), opening!));
      await device.invokeMethod('create', {
        'pin': pin.text,
        'ledger': book.encode(),
      });
      if (mounted && attempt == widget.session) {
        await widget.onOpen(book);
      }
    }
  });

  Future<void> restore() async {
    final secret = await passwordSheet(context, action: BackupAction.restore);
    if (secret == null || !mounted) return;
    await run(() async {
      final data = await device.invokeMethod<String>('restore', secret);
      if (data != null && mounted) restored = Ledger.decode(data);
    }, openingBackup: true);
  }

  Future<void> signInWithGoogle() => run(() async {
    final email = await device.invokeMethod<String>('driveSignIn');
    if (!mounted || email == null) return;
    _googleEmail = email;
    _skipDriveRestore = false;
    if (name.text.trim().isEmpty) {
      final local = email.split('@').first.trim();
      if (local.isNotEmpty) {
        name.text = local[0].toUpperCase() + local.substring(1);
      }
    }
    try {
      final files = await device.invokeListMethod<Map<dynamic, dynamic>>(
        'driveListBackups',
      );
      if (mounted && files != null) {
        _driveBackups = [
          for (final item in files) Map<String, dynamic>.from(item),
        ];
      }
    } on PlatformException {
      _driveBackups = const [];
    }
  });

  Future<void> restoreFromDrive([String? chosenId]) async {
    if (_driveBackups.isEmpty) return;
    String? fileId = chosenId ?? _driveBackups.first['id'] as String?;
    if (chosenId == null && _driveBackups.length > 1) {
      fileId = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Choose a Drive backup', style: title(22)),
          children: [
            for (final file in _driveBackups)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, file['id'] as String),
                child: Text(file['name'] as String? ?? 'Backup'),
              ),
          ],
        ),
      );
    }
    if (fileId == null || !mounted) return;
    final secret = await passwordSheet(context, action: BackupAction.restore);
    if (secret == null || !mounted) return;
    await run(() async {
      final data = await device.invokeMethod<String>('driveRestoreBackup', {
        'fileId': fileId,
        'password': secret,
      });
      if (data != null && mounted) restored = Ledger.decode(data);
    }, openingBackup: true);
  }

  Future<void> continueAsGuest() async {
    final form = GlobalKey<FormState>();
    var guestPin = '';
    var guestConfirm = '';
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Continue as guest', style: title(22)),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              const Text(
                'Guest mode keeps your ledger on this device only. Sign in with Google later in Settings to enable Drive backups.',
              ),
              TextFormField(
                obscureText: true,
                onChanged: (v) => guestPin = v,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: const InputDecoration(labelText: '6-digit PIN'),
                validator: (v) =>
                    (v ?? '').length != 6 ? 'Enter a 6-digit PIN' : null,
              ),
              TextFormField(
                obscureText: true,
                onChanged: (v) => guestConfirm = v,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: const InputDecoration(labelText: 'Confirm PIN'),
                validator: (_) =>
                    guestConfirm != guestPin ? 'PINs do not match' : null,
              ),
            ],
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
              Navigator.pop(context, guestPin);
            },
            child: const Text('Start as guest'),
          ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    await run(() async {
      final attempt = widget.session;
      final book = Ledger('Guest', const Account('Cash', 0));
      await device.invokeMethod('create', {
        'pin': chosen,
        'ledger': book.encode(),
      });
      if (mounted && attempt == widget.session) {
        await widget.onOpen(book);
      }
    });
  }

  Widget secret(TextEditingController c, String label) => TextField(
    controller: c,
    obscureText: true,
    enableSuggestions: false,
    autocorrect: false,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(6),
    ],
    decoration: InputDecoration(
      labelText: label,
      prefixIcon: const Icon(Icons.lock_outline_rounded),
    ),
  );

  @override
  Widget build(BuildContext context) => CalicoOpening(
    autoplay: widget.session == 0,
    banner: banner,
    onPlayingChanged: _onOpeningChanged,
    child: Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 450),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  Panel(
                    color: lilac,
                    padding: 0,
                    child: SizedBox(
                      height: 170,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ChristmasBanner(key: banner, cat: cat),
                          Positioned(
                            left: 18,
                            top: 32,
                            child: MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.1,
                              child: Text(
                                'Calico',
                                style: title(43, color: ink),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Text(
                    exists
                        ? 'Welcome back'
                        : restored != null
                        ? 'Welcome, ${restored!.owner}'
                        : _googleEmail != null
                        ? 'Finish setup'
                        : 'Create your account',
                    style: title(29),
                  ),
                  if (!exists &&
                      _googleEmail != null &&
                      _driveBackups.isNotEmpty &&
                      restored == null &&
                      !_skipDriveRestore) ...[
                    Panel(
                      padding: 12,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: 8,
                        children: [
                          Text(
                            'Signed in as $_googleEmail',
                            style: body(14),
                          ),
                          const Text(
                            'We found backups in your Google Drive. Restore one or start fresh.',
                          ),
                          for (final file in _driveBackups.take(3))
                            FilledButton.tonalIcon(
                              onPressed: busy
                                  ? null
                                  : () => restoreFromDrive(
                                        file['id'] as String?,
                                      ),
                              icon: const Icon(Icons.cloud_download_outlined),
                              label: Text(
                                'Restore ${file['name'] ?? 'backup'}',
                              ),
                            ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => setState(() => _skipDriveRestore = true),
                            child: const Text('Start fresh instead'),
                          ),
                        ],
                      ),
                    ),
                  ] else ...[
                    if (!exists) ...[
                      if (_googleEmail == null && restored == null) ...[
                        OutlinedButton.icon(
                          onPressed: busy ? null : signInWithGoogle,
                          icon: const Icon(Icons.login_rounded),
                          label: const Text('Continue with Google'),
                        ),
                        Text(
                          'Without Google Sign-In, your data stays on this device only and will not sync with Google Drive.',
                          style: body(
                            13,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ] else if (_googleEmail != null)
                        Panel(
                          padding: 10,
                          child: Text(
                            'Signed in as $_googleEmail · Set your opening budget and 6-digit PIN to continue.',
                            style: body(13),
                          ),
                        )
                      else
                        const Text(
                          'Backup loaded. Choose a new PIN for this device.',
                        ),
                      if (restored == null) ...[
                        TextField(
                          controller: name,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Your name',
                          ),
                          inputFormatters: [
                            LengthLimitingTextInputFormatter(36),
                          ],
                        ),
                        TextField(
                          controller: account,
                          decoration: const InputDecoration(
                            labelText: 'First account',
                          ),
                          inputFormatters: [
                            LengthLimitingTextInputFormatter(32),
                          ],
                        ),
                        TextField(
                          controller: amount,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Opening balance',
                            prefixText: '₹ ',
                            hintText: '0',
                          ),
                        ),
                      ],
                    ],
                    secret(pin, '6-digit PIN'),
                    if (!exists) secret(confirm, 'Confirm PIN'),
                    if (error != null)
                      Text(
                        error!,
                        style: body(
                          15,
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    FilledButton(
                      onPressed: busy ? null : () => submit(),
                      child: Text(
                        busy
                            ? 'Please wait…'
                            : exists
                            ? 'Unlock'
                            : _googleEmail != null
                            ? 'Finish setup'
                            : 'Create account',
                      ),
                    ),
                    if (biometricsAvailable)
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => submit(biometric: true),
                        icon: const Icon(Icons.fingerprint),
                        label: const Text('Use biometrics'),
                      ),
                    if (!exists && restored == null && _googleEmail == null) ...[
                      TextButton(
                        onPressed: busy ? null : restore,
                        child: const Text('Restore an encrypted backup'),
                      ),
                      TextButton(
                        onPressed: busy ? null : continueAsGuest,
                        child: const Text('Skip & continue as guest'),
                      ),
                    ],
                    if (restored != null)
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() => restored = null),
                        child: const Text('Cancel restore'),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

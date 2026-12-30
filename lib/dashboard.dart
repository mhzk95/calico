import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'activity_filters.dart';
import 'app_updater.dart';
import 'drive_backup.dart';
import 'collection.dart';
import 'collection_item.dart';
import 'companion/christmas_banner.dart';
import 'companion/transaction_feedback.dart';
import 'companion/calico_companion.dart';
import 'companion/calico_scene.dart';
import 'companion/answers.dart';
import 'editor.dart';
import 'ledger.dart';
import 'device.dart';
import 'sms_draft.dart';
import 'payment_capture.dart';
import 'style.dart';
import 'transaction_view.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({
    super.key,
    required this.ledger,
    required this.change,
    required this.entryChange,
    required this.smsEntryChange,
    required this.onFeedback,
    required this.onBackup,
    required this.lock,
    required this.biometric,
    required this.supported,
    required this.onBiometric,
    required this.liteLock,
    required this.smsCapture,
    required this.onLockMode,
    required this.onSmsCapture,
    required this.paymentAlerts,
    required this.onPaymentAlerts,
    required this.widgetSpending,
    required this.onWidgetSpending,
  });
  final Ledger ledger;
  final Commit change, entryChange;
  final Future<bool> Function(String id, void Function(Ledger) update)
  smsEntryChange;
  final ValueChanged<TransactionFeedback> onFeedback;
  final Future<void> Function(BackupAction action, String password) onBackup;
  final VoidCallback lock;
  final bool biometric, supported;
  final ValueChanged<bool> onBiometric;
  final bool liteLock, smsCapture, paymentAlerts, widgetSpending;
  final ValueChanged<bool> onLockMode, onSmsCapture, onPaymentAlerts;
  final ValueChanged<bool> onWidgetSpending;
  @override
  State<Dashboard> createState() => DashboardState();
}

class DashboardState extends State<Dashboard> {
  Ledger get book => widget.ledger;
  final _banner = GlobalKey();
  final _homeCat = GlobalKey<CalicoCompanionState>();
  final _sectionCat = GlobalKey<CalicoCompanionState>();
  final _drafts = ValueNotifier<List<SmsDraft>>([]);
  int _draftRequest = 0;
  bool _inboxOpen = false;
  bool _readingPaymentReview = false;
  bool _editingDraft = false;
  bool _changingPaymentAlerts = false;
  bool _changingWidgetSpending = false;
  int _replay = 0;
  int tab = 0;
  bool _settingsOpen = false;
  DriveBackupStatus? _driveStatus;
  AppVersion? _appVersion;
  final _activitySearch = TextEditingController();
  bool _searching = false;
  ActivityFilters _activityFilters = const ActivityFilters();

  void react(CalicoAction action) {
    (tab == 0 ? _homeCat : _sectionCat).currentState?.react(action);
  }

  void replay() {
    setState(() {
      tab = 0;
      _settingsOpen = false;
      account = null;
      selected = null;
      focus = null;
      _replay++;
    });
  }

  Future<void> add({required bool account}) async {
    final saved = await addItem(context, book, widget.change, account: account);
    if (mounted && saved == true) {
      react(account ? CalicoAction.celebrate : CalicoAction.wink);
    }
  }

  String? account;
  String? selected;
  DateTime? focus;
  bool authenticating = false;
  bool changingLock = false;
  bool changingSms = false;
  final tabs = ['Home', 'Activity', 'Reports', 'Accounts', 'Saved'];
  DateTime get month => focus ?? DateTime.now();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      react(CalicoAction.wave);
      if (!await readWidgetAction() && mounted) {
        if (!await readPaymentReview() && mounted) readShared();
      }
      if (mounted) refreshSmsDrafts();
    });
  }

  Future<bool> readWidgetAction() async {
    try {
      final action = await device.invokeMethod<String>('takeWidgetAction');
      if (!mounted || action == null) return false;
      switch (action) {
        case 'expense':
        case 'income':
          await edit(widgetIncome: action == 'income');
        case 'inbox':
          await reviewSms();
        default:
          return false;
      }
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      if (mounted) notice(context, 'Could not open the widget action.');
      return true;
    }
  }

  bool _readingShare = false;
  Future<void> readShared() async {
    if (_readingShare) return;
    _readingShare = true;
    try {
      while (mounted) {
        final shared = await device.invokeMapMethod<String, dynamic>('shared');
        if (!mounted || shared == null) break;
        final text = (shared['text'] as String? ?? '').trim();
        final image = shared['image'] as Uint8List?;
        final match = RegExp(
          r'https?://[^\s<>"]+',
          caseSensitive: false,
        ).firstMatch(text)?.group(0);
        final link = match == null ? null : webLink(match);
        final alert = parseAlert(text);
        if (alert != null && image == null && link == null) {
          await edit(alert: alert);
          continue;
        }
        final kind = image != null
            ? SavedKind.image
            : link != null
            ? SavedKind.link
            : SavedKind.note;
        final saved = await sheet<bool>(
          context,
          CollectionEditor(
            kind: kind,
            image: image,
            sharedText: link?.toString() ?? text,
            commit: widget.change,
          ),
        );
        if (mounted && saved == true) {
          setState(() => tab = 4);
          notice(context, 'Saved to collection');
        }
      }
    } on PlatformException {
      if (mounted) {
        notice(
          context,
          'Could not read the shared item. Please share it again.',
        );
      }
    } on MissingPluginException {
      // The host may not support Android sharing.
    } finally {
      _readingShare = false;
    }
  }

  Future<void> edit({
    Entry? item,
    ({int amount, String note})? alert,
    DateTime? alertDate,
    SmsDraft? smsDraft,
    bool transfer = false,
    bool? widgetIncome,
  }) async {
    final changed = await sheet<EntryResult>(
      context,
      EntryEditor(
        ledger: book,
        commit: smsDraft == null
            ? widget.entryChange
            : (update) => widget.smsEntryChange(smsDraft.id, update),
        onSaveFailed: () => widget.onFeedback(
          const TransactionFeedback(TransactionReaction.failed),
        ),
        original: item,
        alert: alert,
        alertDate: alertDate,
        sms: smsDraft?.details,
        draft: smsDraft,
        possibleDuplicate: smsDraft?.possibleDuplicate ?? false,
        transfer: transfer,
        startWithIncome: widgetIncome == true,
        account: smsDraft == null && widgetIncome == null && tab == 1
            ? _activityFilters.account
            : null,
      ),
    );
    if (!mounted || changed == null) return;
    if (smsDraft != null) await refreshSmsDrafts();
    if (!mounted) return;
    if (changed == EntryResult.deleted) {
      react(CalicoAction.bow);
      notice(context, 'Entry deleted');
    } else {
      widget.onFeedback(
        TransactionFeedback(
          changed == EntryResult.edited
              ? TransactionReaction.updated
              : TransactionReaction.saved,
        ),
      );
    }
    setState(() => selected = null);
  }

  Future<void> lockMode(bool lite) async {
    if (changingLock) return;
    setState(() => changingLock = true);
    try {
      if (await device.invokeMethod<bool>('lockMode', lite) == true &&
          mounted) {
        widget.onLockMode(lite);
      }
    } on PlatformException {
      if (mounted) notice(context, 'Could not change the lock mode.');
    } finally {
      if (mounted) setState(() => changingLock = false);
    }
  }

  Future<void> smsCapture(bool enabled) async {
    if (changingSms) return;
    setState(() => changingSms = true);
    try {
      if (enabled) {
        final consent = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Detect UPI payments from SMS?'),
            content: const SingleChildScrollView(
              child: Text(
                'Calico uses Android SMS access to check new incoming messages '
                'for supported UPI alerts, including while Calico is closed. '
                'It keeps recognized payment details and duplicate identifiers '
                'on this device so you can review drafts. Calico does not '
                'upload or share your SMS messages. You can turn detection off '
                'in Accounts.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Continue'),
              ),
            ],
          ),
        );
        if (!mounted || consent != true) return;
      }
      final ok = await device.invokeMethod<bool>('smsCapture', enabled);
      if (!mounted) return;
      if (ok == true) {
        widget.onSmsCapture(enabled);
      } else if (enabled) {
        notice(
          context,
          'Allow SMS access in Android settings to detect UPI alerts.',
        );
      }
    } on PlatformException {
      if (mounted) notice(context, 'Could not change UPI SMS detection.');
    } finally {
      if (mounted) setState(() => changingSms = false);
    }
  }

  Future<void> changePaymentAlerts(bool enabled) async {
    if (_changingPaymentAlerts) return;
    setState(() => _changingPaymentAlerts = true);
    try {
      final active = await device.invokeMethod<bool>('paymentAlerts', enabled);
      if (!mounted) return;
      widget.onPaymentAlerts(active == true);
      if (enabled && active != true) {
        notice(
          context,
          'Allow Calico payment notifications in Android settings.',
        );
      }
    } on PlatformException {
      if (mounted) notice(context, 'Could not change payment notifications.');
    } finally {
      if (mounted) setState(() => _changingPaymentAlerts = false);
    }
  }

  Future<void> changeWidgetSpending(bool visible) async {
    if (_changingWidgetSpending) return;
    setState(() => _changingWidgetSpending = true);
    try {
      final saved = await device.invokeMethod<bool>('widgetSpending', visible);
      if (mounted && saved == true) widget.onWidgetSpending(visible);
    } on PlatformException {
      if (mounted) notice(context, 'Could not update the widget setting.');
    } finally {
      if (mounted) setState(() => _changingWidgetSpending = false);
    }
  }

  Future<bool> readPaymentReview() async {
    if (_readingPaymentReview || _editingDraft) return true;
    _readingPaymentReview = true;
    try {
      final id = await device.invokeMethod<String>('takePaymentReview');
      if (!mounted || id == null) return false;
      await refreshSmsDrafts(showError: true);
      if (!mounted) return true;
      final draft = _drafts.value.where((draft) => draft.id == id).firstOrNull;
      if (draft == null) {
        await reviewSms();
      } else {
        await openDraft(draft);
      }
      return true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      if (mounted) notice(context, 'Could not open the payment inbox.');
      return true;
    } finally {
      _readingPaymentReview = false;
    }
  }

  Future<void> openDraft(SmsDraft draft) async {
    if (_editingDraft) return;
    _editingDraft = true;
    try {
      await edit(
        alert: (amount: draft.amount, note: draft.title),
        alertDate: draft.details.date,
        smsDraft: draft,
      );
    } finally {
      if (mounted) await refreshSmsDrafts();
      _editingDraft = false;
    }
  }

  Future<void> refreshSmsDrafts({bool showError = false}) async {
    final request = ++_draftRequest;
    try {
      final rows = await device.invokeListMethod<Map<Object?, Object?>>(
        'smsDrafts',
      );
      if (!mounted || request != _draftRequest) return;
      final drafts = rows?.map(SmsDraft.read).toList() ?? <SmsDraft>[];
      setState(() => _drafts.value = drafts);
    } on PlatformException {
      if (mounted && showError) {
        notice(context, 'Could not open the payment inbox.');
      }
    } on MissingPluginException {
      // A hot restart may temporarily run with an older Android host.
    }
  }

  Future<void> dismissSms(SmsDraft draft) async {
    try {
      await device.invokeMethod<bool>('dismissSms', draft.id);
      if (mounted) await refreshSmsDrafts(showError: true);
    } on PlatformException {
      if (mounted) notice(context, 'Could not dismiss the draft.');
    }
  }

  Future<void> reviewSms() async {
    if (_inboxOpen) return;
    _inboxOpen = true;
    try {
      await refreshSmsDrafts(showError: true);
      if (!mounted) return;
      await sheet<void>(
        context,
        ValueListenableBuilder(
          valueListenable: _drafts,
          builder: (context, drafts, _) => Sheet([
            if (drafts.isEmpty) ...[
              Text('Payment inbox', style: title(25)),
              const Text('No UPI payment alerts to review.'),
            ] else
              Panel(
                color: lilac,
                padding: 12,
                child: Column(
                  children: [
                    const ExcludeSemantics(
                      child: SizedBox.square(
                        dimension: 132,
                        child: CalicoCompanion(
                          greeting: CalicoAction.receipt,
                          interactive: false,
                        ),
                      ),
                    ),
                    Text('Payment inbox', style: title(25, color: ink)),
                    Text(
                      money(_draftTotal(drafts)),
                      style: title(34, color: ink),
                    ),
                    Text(
                      'Total across ${drafts.length} ${drafts.length == 1 ? 'draft' : 'drafts'}',
                      style: body(14, color: ink),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${money(drafts.where((draft) => draft.amount < 0).fold(0, (total, draft) => total - draft.amount))} outgoing'
                      ' · ${money(drafts.where((draft) => draft.amount > 0).fold(0, (total, draft) => total + draft.amount))} incoming',
                      style: body(13, color: ink),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            for (final draft in drafts)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(draft.title),
                subtitle: Text(
                  '${money(draft.amount, signed: true)} · ${dayName(draft.details.date)}'
                  '${draft.details.transactionTime == null ? '' : ' at ${draft.details.transactionTime}'}\n'
                  '${paymentDraftSource(draft.details)} · ${smsReceiptTime(context, draft.details)}'
                  '${draft.possibleDuplicate ? '\nPossible duplicate' : ''}',
                ),
                onTap: () => openDraft(draft),
                trailing: IconButton(
                  tooltip: 'Ignore draft',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => dismissSms(draft),
                ),
              ),
          ]),
        ),
      );
    } finally {
      _inboxOpen = false;
    }
  }

  int _draftTotal(List<SmsDraft> drafts) =>
      drafts.fold(0, (total, draft) => total + draft.amount.abs());

  String get draftLabel {
    final count = _drafts.value.length;
    return count == 1 ? '1 payment to review' : '$count payments to review';
  }

  @override
  void dispose() {
    _activitySearch.dispose();
    _drafts.dispose();
    super.dispose();
  }

  Future<void> biometric(bool value) async {
    if (authenticating) return;
    setState(() => authenticating = true);
    try {
      final ok = await device.invokeMethod<bool>(
        value ? 'biometric' : 'disable',
        value ? 'enable' : null,
      );
      if (mounted && ok == true) widget.onBiometric(value);
    } on PlatformException {
      if (mounted) {
        notice(context, 'Check your Android biometric settings and try again.');
      }
    } finally {
      if (mounted) setState(() => authenticating = false);
    }
  }

  Future<void> backup(BackupAction action) async {
    final pass = await passwordSheet(context, action: action);
    if (pass == null || !mounted) return;
    await widget.onBackup(action, pass);
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final rows = book.history(
      month: tab == 2 ? month : now,
      account: tab == 2 ? account : null,
    );
    final summary = Summary(rows);
    final showSectionCat =
        tab != 1 ||
        (MediaQuery.sizeOf(context).width >= 390 &&
            MediaQuery.textScalerOf(context).scale(16) <= 22);
    return CalicoOpening(
      banner: _banner,
      replay: _replay,
      child: PopScope(
        canPop: !_settingsOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _settingsOpen) setState(() => _settingsOpen = false);
        },
        child: Scaffold(
          appBar: AppBar(
            leading: _settingsOpen
                ? BackButton(
                    onPressed: () => setState(() => _settingsOpen = false),
                  )
                : null,
            title: Row(
              children: [
                if (tab == 0) ...[
                  Transform.rotate(
                    angle: -.24,
                    child: const Icon(
                      Icons.pets_rounded,
                      color: Color(0xff9267ec),
                      size: 27,
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else if (showSectionCat && !_settingsOpen) ...[
                  SizedBox.square(
                    dimension: 48,
                    child: CalicoCompanion(
                      key: _sectionCat,
                      greeting: CalicoAction.inspect,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    _settingsOpen
                        ? 'Settings'
                        : tab == 0
                        ? 'Calico'
                        : tabs[tab],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            actions: [
              if (!_settingsOpen)
                IconButton(
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: () {
                    setState(() => _settingsOpen = true);
                    _refreshSettingsMeta();
                  },
                ),
              if (tab == 0) ...[
                Semantics(
                  liveRegion: true,
                  child: IconButton(
                    tooltip: _drafts.value.isEmpty
                        ? 'Payment inbox'
                        : 'Payment inbox, $draftLabel',
                    onPressed: reviewSms,
                    icon: Badge.count(
                      count: _drafts.value.length,
                      isLabelVisible: _drafts.value.isNotEmpty,
                      child: const Icon(Icons.inbox_outlined),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Ask Calico',
                  onPressed: chat,
                  icon: const Icon(Icons.chat_bubble_outline_rounded),
                ),
              ],
              if (tab == 1) ...[
                IconButton(
                  tooltip: _searching ? 'Close search' : 'Search Activity',
                  onPressed: () => setState(() {
                    _searching = !_searching;
                    if (!_searching) _activitySearch.clear();
                  }),
                  icon: Icon(_searching ? Icons.close : Icons.search),
                ),
                IconButton(
                  tooltip: _activityFilters.count == 0
                      ? 'Filter Activity'
                      : 'Filter Activity, ${_activityFilters.count} active',
                  onPressed: filterActivity,
                  icon: Badge.count(
                    count: _activityFilters.count,
                    isLabelVisible: _activityFilters.count > 0,
                    child: const Icon(Icons.filter_list_rounded),
                  ),
                ),
              ],
              if (tab != 0)
                PopupMenuButton<VoidCallback>(
                  tooltip: 'More actions',
                  onSelected: (action) => action(),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: chat, child: const Text('Ask Calico')),
                    PopupMenuItem(
                      value: reviewSms,
                      child: const Text('Payment inbox'),
                    ),
                  ],
                ),
              IconButton(
                tooltip: 'Lock Calico',
                onPressed: widget.lock,
                icon: const Icon(Icons.lock_outline_rounded),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 600),
                child: ListView(
                  key: ValueKey((tab, _settingsOpen)),
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                  children: _settingsOpen
                      ? settings()
                      : switch (tab) {
                          0 => home(now, summary),
                          1 => activity(),
                          2 => reports(rows, summary),
                          3 => accounts(),
                          _ => [
                            SavedCollection(
                              items: book.collection,
                              commit: widget.change,
                            ),
                          ],
                        },
                ),
              ),
            ),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (value) => setState(() {
              if (value != 0 && tab != 0 && value != tab) {
                react(CalicoAction.inspect);
              }
              tab = value;
              _settingsOpen = false;
              selected = null;
              account = null;
              focus = null;
            }),
            destinations: [
              for (final (i, icon) in [
                Icons.home_rounded,
                Icons.receipt_long_rounded,
                Icons.donut_large_rounded,
                Icons.account_balance_wallet_rounded,
                Icons.bookmarks_rounded,
              ].indexed)
                NavigationDestination(
                  icon: Icon(icon, color: i == tab ? ink : null),
                  label: tabs[i],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget heading(String label, {Widget? trailing}) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 12),
    child: Row(
      children: [
        Expanded(child: Text(label, style: title(23))),
        ?trailing,
      ],
    ),
  );

  List<Widget> home(DateTime now, Summary s) {
    final history = book.history();
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Text('Hello, ${book.owner}', style: body(17)),
      ),
      Panel(
        color: lilac,
        padding: 0,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final narrow =
                bounds.maxWidth < MediaQuery.textScalerOf(context).scale(320);
            return Stack(
              children: [
                Positioned.fill(
                  child: ChristmasBanner(key: _banner, cat: _homeCat),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    17,
                    20,
                    bounds.maxWidth * .405,
                    27,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Total balance', style: body(16, color: ink)),
                      const SizedBox(height: 5),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          money(book.balance),
                          style: title(43, color: ink),
                        ),
                      ),
                      const SizedBox(height: 28),
                      FilledButton.icon(
                        onPressed: () => edit(),
                        icon: const Icon(Icons.add_rounded, size: 20),
                        label: Text(narrow ? 'Add' : 'Add entry'),
                        style: FilledButton.styleFrom(
                          backgroundColor: ink,
                          foregroundColor: cream,
                          padding: const EdgeInsets.symmetric(horizontal: 15),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
      if (_drafts.value.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Panel(
            color: mint,
            padding: 4,
            child: ListTile(
              textColor: ink,
              iconColor: ink,
              leading: const Icon(Icons.inbox_outlined),
              title: Text(draftLabel),
              subtitle: Text('${money(_draftTotal(_drafts.value))} in drafts'),
              trailing: const Icon(Icons.arrow_forward_rounded),
              onTap: reviewSms,
            ),
          ),
        ),
      heading(
        monthName(now),
        trailing: IconButton(
          tooltip: 'View report',
          icon: const Icon(Icons.arrow_outward_rounded),
          onPressed: () => setState(() => tab = 2),
        ),
      ),
      totals(s),
      const SizedBox(height: 15),
      Panel(
        padding: 0,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: 6,
          ),
          leading: const CircleAvatar(
            backgroundColor: yellow,
            child: Icon(Icons.pets_rounded, color: ink),
          ),
          title: Text(s.insight, style: body(15)),
          subtitle: Text(
            '${s.days.length} ${s.days.length == 1 ? 'day' : 'days'} logged',
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: chat,
        ),
      ),
      heading(
        'Recent activity',
        trailing: TextButton(
          onPressed: () => setState(() => tab = 1),
          child: const Text('See all'),
        ),
      ),
      if (history.isEmpty)
        empty('Add income or an expense to start your activity.'),
      for (final e in history.take(4)) transaction(e),
    ];
  }

  Widget totals(Summary s) {
    Widget amount(bool incoming) => Panel(
      color: incoming ? mint : peach,
      padding: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                incoming ? Icons.south_west_rounded : Icons.north_east_rounded,
                color: ink,
                size: 21,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  incoming ? 'Income' : 'Expenses',
                  style: body(15, color: ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              money(incoming ? s.income : s.expenses),
              style: title(25, color: ink),
            ),
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (bounds.maxWidth < MediaQuery.textScalerOf(context).scale(280)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [amount(true), amount(false)],
          );
        }
        return Row(
          spacing: 12,
          children: [
            Expanded(child: amount(true)),
            Expanded(child: amount(false)),
          ],
        );
      },
    );
  }

  Widget empty(String text) => Panel(child: Text(text, style: body(16)));
  Color categoryColor(String category) =>
      colors[book.categories.indexOf(category) % colors.length];
  Widget transaction(Entry e) {
    final filteredAccount = tab == 1 ? _activityFilters.account : null;
    final color = e.isTransfer ? mint : categoryColor(e.category);
    return TransactionRow(
      key: ValueKey(e.id),
      entry: e,
      color: color,
      filteredAccount: filteredAccount,
      showDate: tab != 1,
      onOpen: () async {
        final shouldEdit = await Navigator.of(context).push(
          transactionRoute(
            context,
            e,
            color,
            filteredAccount,
            onShareRepaid: (shareIndex, repaidAmount) =>
                setShareRepaid(e, shareIndex, repaidAmount),
          ),
        );
        if (!mounted) return;
        if (shouldEdit == TransactionAction.edit) await edit(item: e);
        if (shouldEdit == TransactionAction.toggleRepayment) {
          await toggleRepayment(e);
        }
      },
    );
  }

  Future<bool> toggleRepayment(Entry entry) {
    final next = entry.repayment == Repayment.repaid
        ? Repayment.awaiting
        : Repayment.repaid;
    return widget.change((book) => book.setRepayment(entry.id, next));
  }

  Future<bool> setShareRepaid(Entry entry, int shareIndex, int repaidAmount) {
    return widget.change(
      (book) => book.setShareRepaid(entry.id, shareIndex, repaidAmount),
    );
  }

  Future<void> repayments() => sheet<void>(
    context,
    StatefulBuilder(
      builder: (context, redraw) {
        final tracked = book
            .history()
            .where((entry) => entry.tracksRepayment)
            .toList();
        final outstanding = tracked.fold(
          0,
          (total, entry) => total + entry.outstandingAmount,
        );
        return Sheet([
          Text('Repayments', style: title(26)),
          Panel(
            color: mint,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Awaiting repayment', style: body(15, color: ink)),
                Text(money(outstanding), style: title(34, color: ink)),
              ],
            ),
          ),
          if (tracked.isEmpty)
            const Text(
              'Turn on Track repayment when adding an expense to see it here.',
            ),
          for (final status in Repayment.values)
            if (tracked.any((entry) => entry.repayment == status)) ...[
              Text(status.label, style: title(20)),
              for (final entry in tracked.where((e) => e.repayment == status))
                Panel(
                  padding: 12,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      Text(
                        entry.note.isEmpty ? entry.category : entry.note,
                        style: body(16),
                      ),
                      Text(
                        '${money(entry.amount.abs())} · ${dayName(entry.date)}',
                        style: body(13),
                      ),
                      Text(
                        entry.ownShareAmount > 0
                            ? 'Your share ${money(entry.ownShareAmount)} · Owed ${money(entry.owedAmount)}'
                            : 'Full amount owed ${money(entry.owedAmount)}',
                        style: body(
                          13,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      for (var i = 0; i < entry.shares.length; i++)
                        ShareRepaymentTile(
                          share: entry.shares[i],
                          onToggle: () async {
                            final share = entry.shares[i];
                            final next = share.isRepaid ? 0 : share.amount;
                            if (await setShareRepaid(entry, i, next) &&
                                context.mounted) {
                              redraw(() {});
                            }
                          },
                          onPartial: () async {
                            final share = entry.shares[i];
                            final amount = await promptPartialRepayment(
                              context,
                              share,
                            );
                            if (amount == null || !context.mounted) return;
                            if (await setShareRepaid(entry, i, amount) &&
                                context.mounted) {
                              redraw(() {});
                            }
                          },
                        ),
                      if (entry.shares.length > 1)
                        TextButton.icon(
                          icon: Icon(
                            status == Repayment.repaid
                                ? Icons.undo_rounded
                                : Icons.done_all_rounded,
                          ),
                          label: Text(
                            status == Repayment.repaid
                                ? 'Reopen all'
                                : 'Mark all repaid',
                          ),
                          onPressed: () async {
                            if (await toggleRepayment(entry) &&
                                context.mounted) {
                              redraw(() {});
                            }
                          },
                        ),
                    ],
                  ),
                ),
            ],
        ]);
      },
    ),
  );

  Widget accountSelector() => DropdownButtonFormField<String>(
    key: ValueKey(account),
    initialValue: account ?? '',
    isExpanded: true,
    decoration: const InputDecoration(labelText: 'Account'),
    items: [
      const DropdownMenuItem(value: '', child: Text('All accounts')),
      for (final a in book.accounts)
        DropdownMenuItem(
          value: a.name,
          child: Text(a.name, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: (name) => setState(() {
      react(CalicoAction.inspect);
      account = name == '' ? null : name;
      selected = null;
    }),
  );

  Future<void> filterActivity() async {
    FocusScope.of(context).unfocus();
    final filters = await sheet<ActivityFilters>(
      context,
      ActivityFilterSheet(book: book, filters: _activityFilters),
    );
    if (mounted && filters != null) {
      setState(() => _activityFilters = filters);
      react(CalicoAction.inspect);
    }
  }

  List<Widget> activity() {
    final query = _activitySearch.text.trim().toLowerCase();
    final history = book.history(account: _activityFilters.account).where((
      row,
    ) {
      if (!_activityFilters.matches(row)) return false;
      return query.isEmpty ||
          row.note.toLowerCase().contains(query) ||
          (row.sms?.counterparty?.toLowerCase().contains(query) ?? false) ||
          row.shares.any(
            (share) => (share.name ?? '').toLowerCase().contains(query),
          );
    }).toList();
    return [
      if (_searching) ...[
        TextField(
          controller: _activitySearch,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Search merchant or note',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _activitySearch.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () => setState(_activitySearch.clear),
                    icon: const Icon(Icons.clear),
                  ),
          ),
        ),
        const SizedBox(height: 14),
      ],
      FilledButton.icon(
        onPressed: () => edit(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add transaction'),
      ),
      if (!_searching) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: repayments,
          icon: const Icon(Icons.handshake_outlined),
          label: const Text('Repayments'),
        ),
      ],
      const SizedBox(height: 12),
      if (history.isEmpty)
        empty(
          query.isEmpty && _activityFilters.count == 0
              ? 'No entries yet.'
              : 'No transactions match your search or filters.',
        ),
      for (final (index, row) in history.indexed) ...[
        if (index == 0 ||
            dateOnly(history[index - 1].date) != dateOnly(row.date))
          heading(dayName(row.date)),
        transaction(row),
      ],
    ];
  }

  void setReportMonth(DateTime date) {
    react(CalicoAction.inspect);
    setState(() {
      focus = date;
      selected = null;
    });
  }

  Future<void> chooseReportMonth() async {
    final now = DateTime.now();
    var year = month.year;
    final date = await sheet<DateTime>(
      context,
      StatefulBuilder(
        builder: (context, update) => Sheet([
          Text('Choose report month', style: title(25)),
          DropdownButtonFormField<int>(
            initialValue: year,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Year'),
            items: [
              for (var option = now.year; option >= 2000; option--)
                DropdownMenuItem(value: option, child: Text('$option')),
            ],
            onChanged: (value) => update(() => year = value!),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final (index, name) in months.indexed)
                ChoiceChip(
                  label: Text(name),
                  selected: month.year == year && month.month == index + 1,
                  onSelected: year == now.year && index + 1 > now.month
                      ? null
                      : (_) =>
                            Navigator.pop(context, DateTime(year, index + 1)),
                ),
            ],
          ),
        ]),
      ),
    );
    if (mounted && date != null) setReportMonth(date);
  }

  List<Widget> reports(List<Entry> rows, Summary s) {
    final now = DateTime.now();
    final current = month;
    void step(int n) =>
        setReportMonth(DateTime(current.year, current.month + n));
    final prior = Summary(
      book.history(
        account: account,
        month: DateTime(current.year, current.month - 1),
      ),
    );
    final difference = s.expenses - prior.expenses;
    return [
      accountSelector(),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Previous month',
              onPressed: current.year == 2000 && current.month == 1
                  ? null
                  : () => step(-1),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Expanded(
              child: Tooltip(
                message: 'Choose report month',
                child: TextButton(
                  onPressed: chooseReportMonth,
                  child: Text(
                    monthName(current),
                    textAlign: TextAlign.center,
                    style: title(23),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Next month',
              onPressed: current.year == now.year && current.month == now.month
                  ? null
                  : () => step(1),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
      ),
      totals(s),
      const SizedBox(height: 12),
      Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Net cash flow', style: body(16)),
            Text(money(s.income - s.expenses, signed: true), style: title(27)),
            if (prior.days.isNotEmpty)
              Text(
                difference == 0
                    ? 'Spending matched last month.'
                    : '${money(difference.abs())} ${difference > 0 ? 'more' : 'less'} spent than last month.',
              ),
          ],
        ),
      ),
      heading('Spending by category'),
      if (s.expenses == 0) empty('No expenses in this month.'),
      if (s.expenses > 0) ...[
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Row(
            children: [
              for (final name in s.ranked)
                Expanded(
                  flex: s.spent[name]!,
                  child: ColoredBox(
                    color: categoryColor(name),
                    child: const SizedBox(height: 26),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final name in s.ranked) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              radius: 12,
              backgroundColor: categoryColor(name),
            ),
            title: Text(name, style: body(17)),
            subtitle: Text(
              '${money(s.spent[name]!)} · ${(s.spent[name]! * 100 / s.expenses).round()}%',
            ),
            trailing: Icon(
              name == selected ? Icons.expand_less : Icons.expand_more,
            ),
            onTap: () {
              react(CalicoAction.inspect);
              setState(() => selected = selected == name ? null : name);
            },
          ),
          if (selected == name)
            for (final row in rows.where(
              (e) => e.category == name && e.amount < 0,
            ))
              transaction(row),
        ],
      ],
    ];
  }

  Future<void> confirmDeleteAccount(Account target) async {
    if (book.accounts.length == 1) {
      notice(context, 'Add another account before deleting this one.');
      return;
    }
    final affected = book.history(account: target.name);
    final ids = affected.map((entry) => entry.id).toSet();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${target.name}?'),
        content: Text(
          affected.isEmpty
              ? 'This removes the account and its opening balance from Calico.'
              : 'This permanently deletes ${affected.length} ${affected.length == 1 ? 'transaction' : 'transactions'}, including transfers connected to this account. Balances and reports will update, and monthly repeats in this account will stop.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              affected.isEmpty
                  ? 'Delete account'
                  : 'Delete account and entries',
            ),
          ),
        ],
      ),
    );
    if (!mounted || confirm != true) return;
    if (await widget.change((book) => book.deleteAccount(target.name, ids)) &&
        mounted) {
      setState(() {
        if (account == target.name) account = null;
        if (_activityFilters.account == target.name) {
          _activityFilters = const ActivityFilters();
        }
      });
      notice(context, 'Account deleted');
    }
  }

  List<Widget> settingsGroup(String name, List<Widget> rows) => [
    heading(name),
    Panel(
      padding: 12,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, row) in rows.indexed) ...[
            if (index > 0) const Divider(height: 1),
            row,
          ],
        ],
      ),
    ),
  ];

  List<Widget> accounts() => [
    for (final (i, a) in book.accounts.indexed)
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Panel(
          color: colors[(i + 3) % colors.length],
          padding: 0,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 8,
            ),
            title: Text(a.name, style: body(16, color: ink)),
            subtitle: Text(
              money(book.accountBalance(a.name)),
              style: title(25, color: ink),
            ),
            trailing: PopupMenuButton<String>(
              tooltip: 'Manage ${a.name}',
              color: Theme.of(context).colorScheme.surface,
              iconColor: ink,
              onSelected: (_) => confirmDeleteAccount(a),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'delete', child: Text('Delete account')),
              ],
            ),
            onTap: () => setState(() {
              tab = 1;
              _activityFilters = ActivityFilters(account: a.name);
              _searching = false;
              _activitySearch.clear();
            }),
          ),
        ),
      ),
    OutlinedButton.icon(
      onPressed: () => add(account: true),
      icon: const Icon(Icons.add_rounded),
      label: const Text('Add account'),
    ),
    if (book.accounts.length > 1)
      OutlinedButton.icon(
        onPressed: () => edit(transfer: true),
        icon: const Icon(Icons.swap_horiz_rounded),
        label: const Text('Transfer between accounts'),
      ),
    heading('Categories'),
    Wrap(
      spacing: 6,
      children: [
        for (final c in book.categories)
          Chip(
            backgroundColor: categoryColor(c),
            side: BorderSide.none,
            label: Text(c, style: body(14, color: ink)),
          ),
        ActionChip(
          avatar: const Icon(Icons.add_rounded),
          label: const Text('Add category'),
          onPressed: () => add(account: false),
        ),
      ],
    ),
    if (book.entries.any((e) => e.monthly)) ...[
      heading('Monthly repeats'),
      for (final row in book.entries.where((e) => e.monthly)) transaction(row),
    ],
  ];

  Future<void> _refreshSettingsMeta() async {
    final version = await readAppVersion();
    DriveBackupStatus? drive;
    try {
      final raw = await device.invokeMapMethod<String, dynamic>(
        'driveBackupStatus',
      );
      if (raw != null) drive = DriveBackupStatus.fromMap(raw);
    } on MissingPluginException {
      drive = null;
    }
    if (!mounted) return;
    setState(() {
      _appVersion = version ?? _appVersion;
      _driveStatus = drive ?? _driveStatus;
    });
  }

  String _driveSubtitle(BuildContext context) {
    final status = _driveStatus;
    if (status == null || !status.signedIn) {
      return 'Not signed in · Data stays on this device';
    }
    if (!status.enabled) {
      return 'Signed in as ${status.email} · Daily backup off';
    }
    if (status.lastError case final err?) {
      return 'Sync error: $err';
    }
    if (status.lastBackupAt case final dt?) {
      return 'Last synced ${dayName(dt)} at ${TimeOfDay.fromDateTime(dt).format(context)}';
    }
    return 'Signed in as ${status.email} · Waiting for first sync';
  }

  List<Widget> settings() => [
    ...settingsGroup('Security and backup', [
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Lock mode'),
        subtitle: Text(
          widget.liteLock
              ? 'Unlock once per session'
              : 'Lock after one minute away',
        ),
        trailing: DropdownButton<bool>(
          value: widget.liteLock,
          items: const [
            DropdownMenuItem(value: false, child: Text('Strict')),
            DropdownMenuItem(value: true, child: Text('Lite')),
          ],
          onChanged: changingLock ? null : (value) => lockMode(value!),
        ),
      ),
      if (widget.supported || widget.biometric)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Biometric unlock'),
          value: widget.biometric,
          onChanged: authenticating ? null : biometric,
        ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.cloud_upload_outlined),
        title: const Text('Encrypted backup'),
        subtitle: const Text('Save a copy to a folder or cloud drive'),
        onTap: () => backup(BackupAction.export),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.cloud_sync_outlined),
        title: const Text('Google Drive backup'),
        subtitle: Text(_driveSubtitle(context)),
        onTap: () async {
          await sheet<void>(context, const DriveBackupSheet());
          if (mounted) await _refreshSettingsMeta();
        },
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.verified_outlined),
        title: const Text('Verify a backup'),
        subtitle: const Text('Check a backup without changing your ledger'),
        onTap: () => backup(BackupAction.verify),
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.system_update_outlined),
        title: const Text('App updates'),
        subtitle: Text(
          _appVersion != null
              ? 'Installed ${_appVersion!.label} · Check GitHub Releases'
              : 'Check GitHub Releases for a newer version',
        ),
        onTap: () => sheet<void>(context, const AppUpdateSheet()),
      ),
    ]),
    ...settingsGroup('Payments and location', [
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.receipt_long_outlined),
        title: const Text('Payment inbox'),
        subtitle: _drafts.value.isEmpty ? null : Text(draftLabel),
        onTap: reviewSms,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Detect UPI payments from SMS'),
        subtitle: const Text(
          'Use SMS access to draft new UPI payments on this device.',
        ),
        value: widget.smsCapture,
        onChanged: changingSms ? null : smsCapture,
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.notifications_active_outlined),
        title: const Text('Payment app capture'),
        subtitle: const Text('Opt-in pilot for Google Pay, Paytm, and PhonePe'),
        onTap: () => sheet<void>(context, const PaymentCaptureSettings()),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Payment notifications'),
        subtitle: const Text(
          'Alert me when a payment draft is ready. Remind me around 10 a.m. and 6 p.m. while drafts are pending.',
        ),
        value: widget.paymentAlerts,
        onChanged: _changingPaymentAlerts ? null : changePaymentAlerts,
      ),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.sms_outlined),
        title: const Text('Import a bank alert'),
        subtitle: const Text(
          'Share payment text from your messaging app to Calico. Review it before saving.',
        ),
        onTap: paste,
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: const Icon(Icons.place_outlined),
        title: const Text('Tag new transactions with location'),
        subtitle: const Text(
          'Try a location estimate while you enter a payment. Android Location must be on.',
        ),
        value: book.tagNewTransactions,
        onChanged: (enabled) =>
            widget.change((book) => book.tagNewTransactions = enabled),
      ),
    ]),
    ...settingsGroup('Appearance and widgets', [
      DropdownButtonFormField<String>(
        key: ValueKey(book.theme),
        initialValue: book.theme,
        decoration: const InputDecoration(labelText: 'Appearance'),
        items: [
          for (final option in ThemeMode.values)
            DropdownMenuItem(
              value: option.name,
              child: Text(
                option.name[0].toUpperCase() + option.name.substring(1),
              ),
            ),
        ],
        onChanged: (value) => widget.change((book) => book.theme = value!),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Show spending on widget'),
        subtitle: const Text(
          'Show this month’s total on the Quick actions widget, even when Calico is locked.',
        ),
        value: widget.widgetSpending,
        onChanged: _changingWidgetSpending ? null : changeWidgetSpending,
      ),
      if (!MediaQuery.disableAnimationsOf(context))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.pets_rounded),
          title: const Text('Replay opening'),
          onTap: replay,
        ),
    ]),
  ];

  Future<void> paste() async {
    var input = '';
    final alert = await sheet<({int amount, String note})>(
      context,
      Sheet([
        Text('Read a payment alert', style: title(24)),
        const Text(
          'Paste a debit or credit message. Only the entry you confirm is saved.',
        ),
        TextField(
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'Payment text'),
          onChanged: (v) => input = v,
          enableSuggestions: false,
          autocorrect: false,
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, parseAlert(input)),
          child: const Text('Review entry'),
        ),
      ]),
    );
    if (!mounted) return;
    if (alert != null) {
      await edit(alert: alert);
    } else if (input.isNotEmpty) {
      notice(context, 'Couldn’t identify a payment. Enter it manually.');
    }
  }

  void chat() {
    final cat = GlobalKey<CalicoCompanionState>();
    var answerText = 'Hi ${book.owner}! What would you like to check?';
    var question = '';
    const topics = [
      'What did I spend?',
      'How much came in?',
      'Where’s my money?',
      'How am I doing?',
    ];
    sheet<void>(
      context,
      StatefulBuilder(
        builder: (context, refresh) {
          void ask(String text) {
            FocusScope.of(context).unfocus();
            refresh(() => answerText = answer(book, text, DateTime.now()));
            cat.currentState?.react(CalicoAction.answer);
          }

          return Sheet([
            Text('Ask Calico', style: title(27)),
            Panel(
              color: lilac,
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 62,
                    child: CalicoCompanion(
                      key: cat,
                      greeting: CalicoAction.inspect,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(answerText, style: body(17, color: ink)),
                    ),
                  ),
                ],
              ),
            ),
            TextField(
              onChanged: (v) => question = v,
              onSubmitted: ask,
              textInputAction: TextInputAction.send,
              decoration: InputDecoration(
                labelText: 'Ask about your ledger',
                hintText: 'Food spending today?',
                suffixIcon: IconButton(
                  tooltip: 'Ask',
                  onPressed: () => ask(question),
                  icon: const Icon(Icons.send_rounded),
                ),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final q in topics)
                  ActionChip(label: Text(q), onPressed: () => ask(q)),
              ],
            ),
          ]);
        },
      ),
    );
  }
}

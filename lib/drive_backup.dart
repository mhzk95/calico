import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'device.dart';
import 'ledger.dart';
import 'style.dart';

class DriveBackupStatus {
  const DriveBackupStatus({
    required this.signedIn,
    this.email,
    required this.enabled,
    this.lastBackupAt,
    this.lastError,
  });

  final bool signedIn;
  final String? email;
  final bool enabled;
  final DateTime? lastBackupAt;
  final String? lastError;

  factory DriveBackupStatus.fromMap(Map<String, dynamic> map) {
    final ts = map['lastBackupAt'] as int?;
    return DriveBackupStatus(
      signedIn: map['signedIn'] == true,
      email: map['email'] as String?,
      enabled: map['enabled'] == true,
      lastBackupAt: ts == null ? null : DateTime.fromMillisecondsSinceEpoch(ts),
      lastError: map['lastError'] as String?,
    );
  }
}

class DriveBackupSheet extends StatefulWidget {
  const DriveBackupSheet({super.key});

  @override
  State<DriveBackupSheet> createState() => _DriveBackupSheetState();
}

class _DriveBackupSheetState extends State<DriveBackupSheet> {
  DriveBackupStatus? _status;
  bool _busy = false;
  String? _message;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final raw = await device.invokeMapMethod<String, dynamic>(
        'driveBackupStatus',
      );
      if (!mounted || raw == null) return;
      setState(() => _status = DriveBackupStatus.fromMap(raw));
    } on MissingPluginException {
      if (mounted) {
        setState(() => _error = 'Google Drive backup is only available on Android.');
      }
    }
  }

  Future<void> _signIn() async {
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final email = await device.invokeMethod<String>('driveSignIn');
      if (!mounted) return;
      if (email != null) {
        setState(() => _message = 'Signed in as $email.');
      }
      await _refresh();
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _error = e.message ?? 'Google sign-in failed.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await device.invokeMethod<bool>('driveSignOut');
      if (!mounted) return;
      setState(() => _message = 'Signed out from Google Drive.');
      await _refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleDaily(bool enable) async {
    if (!enable) {
      setState(() {
        _busy = true;
        _error = null;
        _message = null;
      });
      try {
        await device.invokeMethod<bool>('disableDriveBackup');
        if (mounted) {
          setState(() => _message = 'Daily Drive backup turned off.');
        }
        await _refresh();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    final password = await _promptPassphrase(context);
    if (password == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = 'Enabling and uploading first backup…';
    });
    try {
      await device.invokeMethod<int>('enableDriveBackup', password);
      if (!mounted) return;
      setState(
        () => _message = 'Daily Drive backup enabled and uploaded.',
      );
      notice(context, 'Daily Drive backup enabled and synced.');
      await _refresh();
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _message = null;
          _error = e.message ?? 'Could not upload to Google Drive.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backupNow() async {
    setState(() {
      _busy = true;
      _error = null;
      _message = 'Uploading encrypted backup…';
    });
    try {
      await device.invokeMethod<int>('driveBackupNow');
      if (!mounted) return;
      setState(() => _message = 'Backup uploaded to Google Drive.');
      notice(context, 'Backup synced to Google Drive.');
      await _refresh();
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() {
          _message = null;
          _error = e.message ?? 'Upload failed.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _promptPassphrase(BuildContext context) {
    final form = GlobalKey<FormState>();
    var first = '';
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Auto-backup passphrase', style: title(22)),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              const Text(
                'Calico encrypts daily Drive backups with this passphrase. Save it in your password manager so you can restore on a new phone.',
              ),
              TextFormField(
                obscureText: true,
                onChanged: (v) => first = v,
                decoration: const InputDecoration(
                  labelText: 'Passphrase (min 12 characters)',
                ),
                validator: (v) => (v ?? '').length < 12
                    ? 'Use at least 12 characters'
                    : null,
              ),
              TextFormField(
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Confirm passphrase',
                ),
                validator: (v) =>
                    v != first ? 'Passphrases do not match' : null,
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
              Navigator.pop(context, first);
            },
            child: const Text('Enable'),
          ),
        ],
      ),
    );
  }

  Future<void> _viewBackups() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final raw = await device.invokeListMethod<Map<dynamic, dynamic>>(
        'driveListBackups',
      );
      if (!mounted) return;
      final files = [
        for (final item in raw ?? const []) Map<String, dynamic>.from(item),
      ];
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Drive backups', style: title(22)),
          content: files.isEmpty
              ? const Text('No backups found in "Calico Backups" yet.')
              : SizedBox(
                  width: double.maxFinite,
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: files.length,
                    itemBuilder: (_, i) {
                      final f = files[i];
                      final size = f['size'] as int?;
                      final kb = size == null ? '' : ' · ${(size / 1024).ceil()} KB';
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.lock_outline_rounded),
                        title: Text(f['name'] as String? ?? 'Backup'),
                        subtitle: Text('${f['modifiedTime'] ?? ''}$kb'),
                      );
                    },
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _error = e.message ?? 'Could not list Drive backups.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return Sheet([
      Text('Google Drive backup', style: title(26)),
      const Text(
        'Encrypted CAL2 snapshots are saved daily to a "Calico Backups" folder in your own Google Drive.',
      ),
      if (status == null)
        const Center(child: CircularProgressIndicator())
      else if (!status.signedIn)
        FilledButton.icon(
          onPressed: _busy ? null : _signIn,
          icon: const Icon(Icons.login_rounded),
          label: const Text('Sign in with Google'),
        )
      else ...[
        Panel(
          padding: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(status.email ?? 'Signed in', style: body(16)),
              if (status.lastBackupAt case final dt?)
                Text(
                  'Last backup: ${dayName(dt)} at ${TimeOfDay.fromDateTime(dt).format(context)}',
                  style: body(13),
                )
              else
                Text('No Drive backup uploaded yet', style: body(13)),
              if (status.lastError case final err?)
                Text(
                  'Last error: $err',
                  style: body(13, color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Daily automatic backup'),
          subtitle: const Text('Uploads once a day when online (keeps 30 days)'),
          value: status.enabled,
          onChanged: _busy ? null : _toggleDaily,
        ),
        if (status.enabled)
          FilledButton.icon(
            onPressed: _busy ? null : _backupNow,
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('Back up now'),
          ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _viewBackups,
          icon: const Icon(Icons.folder_outlined),
          label: const Text('View Drive backups'),
        ),
        TextButton(
          onPressed: _busy ? null : _signOut,
          child: const Text('Sign out of Google'),
        ),
      ],
      if (_message != null) Text(_message!),
      if (_error != null)
        Text(
          _error!,
          style: body(14, color: Theme.of(context).colorScheme.error),
        ),
    ]);
  }
}

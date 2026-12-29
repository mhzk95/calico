import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'style.dart';

const device = MethodChannel('calico/device');

enum BackupAction { export, verify, restore }

String backupError(String code) => switch (code) {
  'backup_unsupported' => 'This backup format is unsupported.',
  'backup_invalid' => 'This file is incomplete or is too large.',
  'backup_authentication' =>
    'Couldn’t open the backup. Check the password or try another copy.',
  'busy' => 'A backup operation is already open.',
  _ => 'Couldn’t access the backup file. Try a different file or folder.',
};

Future<String?> passwordSheet(
  BuildContext context, {
  BackupAction action = BackupAction.export,
}) async {
  final form = GlobalKey<FormState>();
  final exporting = action == BackupAction.export;
  var pass = '';
  return sheet<String>(
    context,
    Form(
      key: form,
      child: Sheet([
        Text(switch (action) {
          BackupAction.export => 'Back up Calico',
          BackupAction.verify => 'Verify backup',
          BackupAction.restore => 'Restore backup',
        }, style: title(25)),
        Text(switch (action) {
          BackupAction.export =>
            'Choose a separate password and save it safely. You’ll need it to restore your ledger. Pick a local folder or a connected cloud drive.',
          BackupAction.verify =>
            'Enter your backup password and choose your .calico file. Verifying checks the file without importing its entries.',
          BackupAction.restore =>
            'Enter your backup password, then select your .calico file.',
        }),
        TextFormField(
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          decoration: const InputDecoration(labelText: 'Backup password'),
          onChanged: (s) => pass = s,
          validator: (s) =>
              pass.length < 12 ? 'Use at least 12 characters' : null,
        ),
        if (exporting)
          TextFormField(
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Confirm password'),
            validator: (s) => s != pass ? 'Passwords don’t match' : null,
          ),
        FilledButton(
          onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(context, pass);
          },
          child: Text(exporting ? 'Choose destination' : 'Choose file'),
        ),
      ]),
    ),
  );
}

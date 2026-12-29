import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'device.dart';
import 'style.dart';

const defaultUpdateRepo = 'mhzk95/calico';

class AppVersion {
  const AppVersion({required this.versionName, required this.versionCode});

  final String versionName;
  final int versionCode;

  String get label => 'v$versionName ($versionCode)';
}

class ReleaseInfo {
  const ReleaseInfo({
    required this.versionName,
    required this.versionCode,
    required this.apkUrl,
    this.sha256,
    this.notes = '',
  });

  final String versionName;
  final int versionCode;
  final String apkUrl;
  final String? sha256;
  final String notes;
}

({String versionName, int versionCode})? parseVersionTag(String raw) {
  final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final match = RegExp(
    r'^([0-9]+(?:\.[0-9]+)*)\+([0-9]+)$',
  ).firstMatch(cleaned);
  if (match == null) return null;
  final code = int.tryParse(match.group(2)!);
  if (code == null || code <= 0) return null;
  return (versionName: match.group(1)!, versionCode: code);
}

ReleaseInfo? parseReleaseJson(Map<String, dynamic> data) {
  final tag = data['tag_name'] as String?;
  if (tag == null) return null;
  final parsed = parseVersionTag(tag);
  if (parsed == null) return null;
  final assets = (data['assets'] as List?)?.cast<Map<String, dynamic>>() ?? [];
  Map<String, dynamic>? apk;
  for (final asset in assets) {
    final name = (asset['name'] as String? ?? '').toLowerCase();
    if (name.endsWith('.apk')) {
      apk = asset;
      break;
    }
  }
  final url = apk?['browser_download_url'] as String?;
  if (url == null || !url.startsWith('https://')) return null;
  final rawDigest = apk?['digest'] as String?;
  final sha256 = rawDigest != null && rawDigest.startsWith('sha256:')
      ? rawDigest.substring('sha256:'.length)
      : rawDigest;
  return ReleaseInfo(
    versionName: parsed.versionName,
    versionCode: parsed.versionCode,
    apkUrl: url,
    sha256: sha256,
    notes: (data['body'] as String? ?? '').trim(),
  );
}

bool isValidRepoSlug(String value) =>
    RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(value.trim());

Future<AppVersion?> readAppVersion() async {
  try {
    final raw = await device.invokeMapMethod<String, dynamic>('appVersion');
    if (raw == null) return null;
    final name = raw['versionName'] as String? ?? '';
    final code = raw['versionCode'] as int? ?? 0;
    if (name.isEmpty || code <= 0) return null;
    return AppVersion(versionName: name, versionCode: code);
  } on MissingPluginException {
    return null;
  }
}

class AppUpdateSheet extends StatefulWidget {
  const AppUpdateSheet({super.key});

  @override
  State<AppUpdateSheet> createState() => _AppUpdateSheetState();
}

class _AppUpdateSheetState extends State<AppUpdateSheet> {
  AppVersion? _current;
  bool _checking = false;
  bool _downloading = false;
  double? _progress;
  ReleaseInfo? _release;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    final version = await readAppVersion();
    if (!mounted) return;
    setState(() => _current = version);
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _error = null;
      _status = null;
      _release = null;
    });
    final client = HttpClient();
    try {
      final uri = Uri.https(
        'api.github.com',
        '/repos/$defaultUpdateRepo/releases/latest',
      );
      final request = await client.getUrl(uri);
      request.headers.set('Accept', 'application/vnd.github+json');
      request.headers.set('User-Agent', 'Calico-Android');
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode == 404) {
        if (mounted) setState(() => _status = 'No published releases found.');
        return;
      }
      if (response.statusCode != 200) {
        if (mounted) {
          setState(
            () => _error = 'Update check failed (HTTP ${response.statusCode}).',
          );
        }
        return;
      }
      final decoded = jsonDecode(body) as Map<String, dynamic>;
      final release = parseReleaseJson(decoded);
      if (release == null) {
        if (mounted) {
          setState(
            () => _error =
                'Latest release is missing a vX.Y.Z+code tag or .apk asset.',
          );
        }
        return;
      }
      if (!mounted) return;
      final currentCode = _current?.versionCode ?? 0;
      if (release.versionCode > currentCode) {
        setState(() {
          _release = release;
          _status = 'Update available: v${release.versionName}';
        });
      } else {
        setState(() => _status = 'Calico is up to date.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not reach GitHub. Check your network.');
      }
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _downloadAndInstall(ReleaseInfo release) async {
    setState(() {
      _downloading = true;
      _progress = null;
      _error = null;
      _status = 'Downloading update…';
    });
    final client = HttpClient();
    try {
      final cacheDir = await device.invokeMethod<String>('updateCacheDir');
      if (cacheDir == null) throw StateError('No cache dir');
      final apkFile = File('$cacheDir/calico-${release.versionCode}.apk');
      final request = await client.getUrl(Uri.parse(release.apkUrl));
      request.headers.set('User-Agent', 'Calico-Android');
      final response = await request.close();
      if (response.statusCode != 200) {
        if (mounted) {
          setState(
            () => _error = 'Download failed (HTTP ${response.statusCode}).',
          );
        }
        return;
      }
      final total = response.contentLength;
      var received = 0;
      final sink = apkFile.openWrite();
      await for (final chunk in response) {
        sink.add(chunk);
        received += chunk.length;
        if (mounted && total > 0) {
          setState(() => _progress = received / total);
        }
      }
      await sink.close();
      if (!mounted) return;
      setState(() => _status = 'Opening Android installer…');
      final outcome = await device.invokeMethod<String>('installApk', {
        'path': apkFile.path,
        if (release.sha256 != null) 'sha256': release.sha256,
      });
      if (!mounted) return;
      setState(() {
        _status = switch (outcome) {
          'permission_required' =>
            'Allow "Install unknown apps" for Calico in Android Settings, then tap Install again.',
          'checksum_mismatch' => null,
          'missing' => null,
          _ => 'Installer opened. Follow the Android prompt to update.',
        };
        _error = switch (outcome) {
          'checksum_mismatch' => 'Downloaded APK failed SHA-256 verification.',
          'missing' => 'Downloaded APK file was not found.',
          _ => null,
        };
      });
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not download or start the installer.');
      }
    } finally {
      client.close(force: true);
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Sheet([
    Text('App updates', style: title(26)),
    if (_current case final version?) Text('Installed: ${version.label}'),
    FilledButton.icon(
      onPressed: _checking || _downloading ? null : _check,
      icon: const Icon(Icons.system_update_outlined),
      label: Text(_checking ? 'Checking…' : 'Check for updates'),
    ),
    if (_downloading) LinearProgressIndicator(value: _progress),
    if (_status != null) Text(_status!),
    if (_error != null)
      Text(
        _error!,
        style: body(14, color: Theme.of(context).colorScheme.error),
      ),
    if (_release case final release?) ...[
      if (release.notes.isNotEmpty)
        Panel(padding: 12, child: Text(release.notes, style: body(14))),
      FilledButton.tonalIcon(
        onPressed: _downloading ? null : () => _downloadAndInstall(release),
        icon: const Icon(Icons.download_rounded),
        label: Text('Download & install v${release.versionName}'),
      ),
    ],
  ]);
}

import 'package:calico/app_updater.dart';
import 'package:calico/drive_backup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parseVersionTag and isValidRepoSlug validate GitHub releases', () {
    expect(parseVersionTag('v0.2.3+14'), (versionName: '0.2.3', versionCode: 14));
    expect(parseVersionTag('0.2.3+14'), (versionName: '0.2.3', versionCode: 14));
    expect(parseVersionTag('v0.2.3'), isNull);
    expect(parseVersionTag('v0.2.3+0'), isNull);

    expect(isValidRepoSlug('mhzk95/calico'), isTrue);
    expect(isValidRepoSlug('bad repo'), isFalse);
    expect(isValidRepoSlug('onlyname'), isFalse);
  });

  test('parseReleaseJson extracts APK URL, version and sha256 digest', () {
    final release = parseReleaseJson({
      'tag_name': 'v0.2.3+14',
      'body': 'Repayments & Drive backup',
      'assets': [
        {
          'name': 'checksums.txt',
          'browser_download_url': 'https://example.com/checksums.txt',
        },
        {
          'name': 'calico-0.2.3.apk',
          'browser_download_url': 'https://example.com/calico-0.2.3.apk',
          'digest': 'sha256:abcdef012345',
        },
      ],
    });
    expect(release, isNotNull);
    expect(release!.versionName, '0.2.3');
    expect(release.versionCode, 14);
    expect(release.apkUrl, 'https://example.com/calico-0.2.3.apk');
    expect(release.sha256, 'abcdef012345');
    expect(release.notes, 'Repayments & Drive backup');

    expect(
      parseReleaseJson({
        'tag_name': 'v0.2.3+14',
        'assets': [
          {
            'name': 'calico-0.2.3.apk',
            'browser_download_url': 'http://insecure.example.com/app.apk',
          },
        ],
      }),
      isNull,
    );
  });

  test('DriveBackupStatus.fromMap decodes status fields', () {
    final status = DriveBackupStatus.fromMap({
      'signedIn': true,
      'email': 'demo@example.com',
      'enabled': true,
      'lastBackupAt': 1700000000000,
      'lastError': null,
    });
    expect(status.signedIn, isTrue);
    expect(status.email, 'demo@example.com');
    expect(status.enabled, isTrue);
    expect(status.lastBackupAt, DateTime.fromMillisecondsSinceEpoch(1700000000000));
    expect(status.lastError, isNull);
  });
}

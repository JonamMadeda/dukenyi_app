import 'package:flutter_test/flutter_test.dart';
import 'package:dukenyi/updater/app_updater.dart';

void main() {
  group('formatReleaseNotes', () {
    test('converts common Markdown into readable plain text', () {
      expect(
        formatReleaseNotes(
          '## **What is new**\n\n- Fixed *stock* counts\n- '
          '[Read more](https://example.com)\n`v2.3.5`',
        ),
        'What is new\n\n• Fixed stock counts\n• Read more\nv2.3.5',
      );
    });

    test('handles empty notes and HTML line breaks', () {
      expect(formatReleaseNotes(null), '');
      expect(formatReleaseNotes('First<br>Second'), 'First\nSecond');
    });
  });

  group('isNewerVersion', () {
    test('detects newer patch/minor/major', () {
      expect(isNewerVersion('1.0.1', '1.0.0'), isTrue);
      expect(isNewerVersion('1.1.0', '1.0.9'), isTrue);
      expect(isNewerVersion('2.0.0', '1.9.9'), isTrue);
      expect(isNewerVersion('v1.0.1', '1.0.0'), isTrue);
    });

    test('numeric compare, not lexical', () {
      expect(isNewerVersion('1.10.0', '1.9.0'), isTrue);
      expect(isNewerVersion('1.9.0', '1.10.0'), isFalse);
    });

    test('equal or older is not newer', () {
      expect(isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(isNewerVersion('0.9.9', '1.0.0'), isFalse);
      expect(isNewerVersion('1.0', '1.0.0'), isFalse);
    });

    test('build number breaks ties and survives +suffix parsing', () {
      // Regression: '15+20' used to parse via int.tryParse as 0, making
      // v2.3.15+20 compare as 2.3.0 and never offer the update.
      expect(isNewerVersion('2.3.15+20', '2.3.14+19'), isTrue);
      expect(isNewerVersion('2.3.14+20', '2.3.14+19'), isTrue);
      expect(isNewerVersion('v2.3.14+19', '2.3.14+19'), isFalse);
      expect(isNewerVersion('2.3.14+18', '2.3.14+19'), isFalse);
      expect(isNewerVersion('2.3.14', '2.3.14+99'), isFalse);
    });

    test('isNewerRelease respects installed build number', () {
      expect(isNewerRelease('2.3.15', null, '2.3.14', '19'), isTrue);
      expect(isNewerRelease('2.3.14', 20, '2.3.14', '19'), isTrue);
      expect(isNewerRelease('2.3.14', null, '2.3.14', '19'), isFalse);
      expect(isNewerRelease('2.3.14', 19, '2.3.14', '19'), isFalse);
    });
  });

  group('parseLatestRelease hardening', () {
    test('reads build number from a +NN tag', () {
      final info = parseLatestRelease({
        'tag_name': 'v2.3.15+20',
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example.com/app-release.apk',
          },
        ],
      });
      expect(info!.version, '2.3.15');
      expect(info.buildNumber, 20);
    });

    test('never selects a debug APK', () {
      final info = parseLatestRelease({
        'tag_name': 'v1.0.0',
        'assets': [
          {
            'name': 'app-debug.apk',
            'browser_download_url': 'https://example.com/debug.apk',
          },
        ],
      });
      expect(info, isNull);
    });

    test('matches .APK assets case-insensitively', () {
      final info = parseLatestRelease({
        'tag_name': 'v1.0.0',
        'assets': [
          {
            'name': 'Dukenyi-Release.APK',
            'browser_download_url': 'https://example.com/release.APK',
          },
        ],
      });
      expect(info!.assetName, 'Dukenyi-Release.APK');
    });

    test('UpdateInfo JSON round-trips', () {
      const info = UpdateInfo(
        version: '2.3.15',
        buildNumber: 20,
        downloadUrl: 'https://example.com/app-release.apk',
        assetName: 'app-release.apk',
        notes: 'fixes',
        releaseUrl: 'https://github.com/x/releases/tag/v2.3.15',
        sha256Checksum:
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      );
      final restored = UpdateInfo.fromJson(info.toJson());
      expect(restored, isNotNull);
      expect(restored!.version, info.version);
      expect(restored.buildNumber, info.buildNumber);
      expect(restored.downloadUrl, info.downloadUrl);
      expect(restored.sha256Checksum, info.sha256Checksum);
      expect(UpdateInfo.fromJson(const {}), isNull);
    });

    test('totalFromContentRange parses resumed-download totals', () {
      expect(totalFromContentRange('bytes 100-199/500'), 500);
      expect(totalFromContentRange('bytes 0-99/123456'), 123456);
      expect(totalFromContentRange('bytes 0-99/*'), isNull);
      expect(totalFromContentRange(null), isNull);
      expect(totalFromContentRange('garbage'), isNull);
    });
  });

  group('parseLatestRelease', () {
    final payload = <String, dynamic>{
      'tag_name': 'v1.2.0',
      'html_url': 'https://github.com/JonamMadeda/dukenyi/releases/tag/v1.2.0',
      'body': 'Bug fixes',
      'assets': [
        {
          'name': 'source.zip',
          'browser_download_url': 'https://example.com/src.zip'
        },
        {
          'name': 'app-release.apk',
          'browser_download_url': 'https://example.com/app-release.apk',
          'digest':
              'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        },
      ],
    };

    test('picks the apk asset and strips the v prefix', () {
      final info = parseLatestRelease(payload);
      expect(info, isNotNull);
      expect(info!.version, '1.2.0');
      expect(info.assetName, 'app-release.apk');
      expect(info.downloadUrl, endsWith('app-release.apk'));
      expect(info.notes, 'Bug fixes');
      expect(
        info.sha256Checksum,
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
      );
    });

    test('returns null without an apk asset', () {
      final noApk = {...payload, 'assets': <dynamic>[]};
      expect(parseLatestRelease(noApk), isNull);
    });

    test('returns null without a tag', () {
      expect(parseLatestRelease(const {}), isNull);
    });

    test('prefers universal asset over abi-specific splits', () {
      final withSplits = <String, dynamic>{
        ...payload,
        'assets': [
          {
            'name': 'Dukenyi-v1.2.0-arm64-v8a.apk',
            'browser_download_url': 'https://example.com/arm64.apk'
          },
          {
            'name': 'Dukenyi-v1.2.0.apk',
            'browser_download_url': 'https://example.com/universal.apk'
          },
          {
            'name': 'Dukenyi-v1.2.0-armeabi-v7a.apk',
            'browser_download_url': 'https://example.com/armeabi.apk'
          },
        ],
      };
      final info = parseLatestRelease(withSplits, deviceAbi: 'armeabi-v7a');
      expect(info!.assetName, 'Dukenyi-v1.2.0.apk');
    });

    test('falls back to device abi asset when no universal exists', () {
      final splitsOnly = <String, dynamic>{
        ...payload,
        'assets': [
          {
            'name': 'Dukenyi-v1.2.0-arm64-v8a.apk',
            'browser_download_url': 'https://example.com/arm64.apk'
          },
          {
            'name': 'Dukenyi-v1.2.0-armeabi-v7a.apk',
            'browser_download_url': 'https://example.com/armeabi.apk'
          },
        ],
      };
      final info = parseLatestRelease(splitsOnly, deviceAbi: 'armeabi-v7a');
      expect(info!.assetName, contains('armeabi'));
    });
  });
}

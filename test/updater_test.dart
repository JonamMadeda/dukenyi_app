import 'package:flutter_test/flutter_test.dart';
import 'package:nerea_shop/updater/app_updater.dart';

void main() {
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
  });

  group('parseLatestRelease', () {
    final payload = <String, dynamic>{
      'tag_name': 'v1.2.0',
      'html_url': 'https://github.com/JonamMadeda/nerea_shop_II/releases/tag/v1.2.0',
      'body': 'Bug fixes',
      'assets': [
        {'name': 'source.zip', 'browser_download_url': 'https://example.com/src.zip'},
        {
          'name': 'app-release.apk',
          'browser_download_url': 'https://example.com/app-release.apk'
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
    });

    test('returns null without an apk asset', () {
      final noApk = {...payload, 'assets': <dynamic>[]};
      expect(parseLatestRelease(noApk), isNull);
    });

    test('returns null without a tag', () {
      expect(parseLatestRelease(const {}), isNull);
    });
  });
}

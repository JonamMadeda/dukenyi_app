import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Outcome of handing a downloaded APK to the Android installer.
enum InstallLaunchOutcome {
  launched,
  permissionRequired,
  fileMissing,
  noInstaller,
  failed,
}

/// Dart facade for the native `dukenyi/app_installer` channel
/// (MainActivity): ABI lookup, the unknown-apps install permission and
/// launching the system installer for a downloaded APK.
///
/// Launching the installer must happen from a user tap in the foreground
/// app: Android 10+ silently blocks background activity starts, which is
/// why the old flow appeared to "do nothing" when the download finished
/// with the screen off or another app in front.
class AppInstaller {
  const AppInstaller._();

  static const _channel = MethodChannel('dukenyi/app_installer');

  static bool get _supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String?> getAbi() async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<String>('getAbi');
    } catch (_) {
      return null;
    }
  }

  static Future<bool> canInstallPackages() async {
    if (!_supported) return true;
    try {
      return await _channel.invokeMethod<bool>('canInstallPackages') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Opens Android Settings → "Install unknown apps" for Dukenyi.
  static Future<void> openInstallPermissionSettings() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('openInstallPermissionSettings');
    } catch (_) {}
  }

  /// Posts the high-importance "update ready" notification whose tap
  /// reopens Dukenyi at the install prompt (used when a download
  /// finishes while the user is in another app / screen is off).
  static Future<void> showUpdateReadyNotification(String version) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('showUpdateReadyNotification', {
        'title': 'Dukenyi update ready',
        'text': 'Version $version is downloaded. Tap to install.',
      });
    } catch (_) {}
  }

  static Future<void> cancelUpdateReadyNotification() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<void>('cancelUpdateReadyNotification');
    } catch (_) {}
  }

  /// True once when the app was (re)opened by tapping the
  /// update-ready notification (buffered natively until Dart asks, so
  /// cold starts work too).
  static Future<bool> consumeInstallTap() async {
    if (!_supported) return false;
    try {
      return await _channel.invokeMethod<bool>('consumeInstallTap') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Opens the Android installer for the APK at [path]. Call only from a
  /// foreground user action.
  static Future<InstallLaunchOutcome> installApk(String path) async {
    if (!_supported) return InstallLaunchOutcome.failed;
    try {
      await _channel.invokeMethod<void>('installApk', {'path': path});
      return InstallLaunchOutcome.launched;
    } on PlatformException catch (e) {
      switch (e.code) {
        case 'permission_required':
          return InstallLaunchOutcome.permissionRequired;
        case 'file_not_found':
          return InstallLaunchOutcome.fileMissing;
        case 'no_installer':
          return InstallLaunchOutcome.noInstaller;
        default:
          return InstallLaunchOutcome.failed;
      }
    } catch (_) {
      return InstallLaunchOutcome.failed;
    }
  }
}

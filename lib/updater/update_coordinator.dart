import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_installer.dart';
import 'app_updater.dart';
import 'update_dialog.dart';
import 'update_downloader.dart';
import 'updater_config.dart';

/// Single owner of automatic update prompting for the whole process.
///
/// Attached from every top-level screen (auth, admin, shop), so a fresh
/// install detects updates on its very first launch regardless of
/// sign-in state — previously the check only existed inside the signed-in
/// shop UI, so anyone stuck on (or never reaching) that screen never got
/// prompted. Prompting is snoozed per version for 24 hours after a
/// dismissal (previously one prompt per session, never repeated while
/// the app stayed open), checks are throttled/cached inside
/// [AppUpdater], and nothing is shown while the app is backgrounded —
/// a pending prompt is delivered on the next resume instead.
class UpdateCoordinator {
  UpdateCoordinator._();

  static const _kPromptedVersion = 'updater_prompted_version';
  static const _kPromptedAtMs = 'updater_prompted_at_ms';
  static const _kInstallPromptedVersion = 'updater_install_prompted_version';
  static const _kInstallPromptedAtMs = 'updater_install_prompted_at_ms';
  static const _snooze = Duration(hours: 24);
  static const _interval = Duration(hours: 6);

  static BuildContext? _context;
  static bool _checking = false;
  static bool _dialogOpen = false;
  static bool _observerAttached = false;
  static Timer? _timer;

  /// Registers [context] as the current prompt surface and ensures the
  /// lifecycle observer is running. Safe to call on every screen
  /// change; the newest context wins.
  static void attach(BuildContext context) {
    _context = context;
    if (!_observerAttached) {
      _observerAttached = true;
      WidgetsBinding.instance.addObserver(_UpdateLifecycleObserver());
    }
  }

  /// Starts the periodic (every [_interval]) background check for apps
  /// left open in the foreground. Called once from the real app entry
  /// point (ShopBootstrap), not from [attach]: widget tests pump
  /// DukenyiApp directly and a process-wide periodic timer would leak
  /// past test disposal. Resume/attach checks cover everything else.
  static void startPeriodicChecks() {
    _timer ??= Timer.periodic(_interval, (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(maybePrompt());
      }
    });
  }

  static bool get _shouldPromptNow =>
      _context != null &&
      _context!.mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  static Future<bool> _snoozed(
      String versionKey, String atKey, String v) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(versionKey) != v) return false;
      final at = prefs.getInt(atKey);
      if (at == null) return false;
      return DateTime.now()
              .difference(DateTime.fromMillisecondsSinceEpoch(at)) <
          _snooze;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _markPrompted(
      String versionKey, String atKey, String v) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(versionKey, v);
      await prefs.setInt(atKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Called on every resume (and on attach): a tapped update-ready
  /// notification or an already-downloaded update is offered for install
  /// immediately; otherwise a throttled background check runs.
  static Future<void> onResumed() async {
    if (!const AppUpdater().isAndroid || !UpdaterConfig.isConfigured) return;
    final tapped = await AppInstaller.consumeInstallTap();
    await UpdateDownloader.instance.restorePendingIfAny();
    if (tapped) {
      if (UpdateDownloader.instance.state.isDownloading) {
        if (!_dialogOpen && _shouldPromptNow) {
          _dialogOpen = true;
          try {
            await showUpdateProgressDialog(_context!);
          } finally {
            _dialogOpen = false;
          }
        }
        return;
      }
      await _promptDownloadedInstall(force: true);
      return;
    }
    if (UpdateDownloader.instance.state.isDownloaded) {
      await _promptDownloadedInstall();
      // Whether or not the install prompt snoozed, never also pop the
      // "update available" dialog in the same resume.
      return;
    }
    await maybePrompt();
  }

  static Future<void> _promptDownloadedInstall({bool force = false}) async {
    if (_dialogOpen || !_shouldPromptNow) return;
    final state = UpdateDownloader.instance.state;
    final info = state.info;
    if (info == null || !state.isDownloaded || state.filePath == null) return;
    if (!force &&
        await _snoozed(
            _kInstallPromptedVersion, _kInstallPromptedAtMs, info.version)) {
      return;
    }
    _dialogOpen = true;
    try {
      await showUpdateProgressDialog(_context!);
      await _markPrompted(
          _kInstallPromptedVersion, _kInstallPromptedAtMs, info.version);
    } finally {
      _dialogOpen = false;
    }
  }

  /// Silent automatic check: prompts when a newer release exists and
  /// this version was not dismissed within the snooze window.
  static Future<void> maybePrompt() async {
    if (_checking || _dialogOpen) return;
    if (!const AppUpdater().isAndroid || !UpdaterConfig.isConfigured) return;
    _checking = true;
    try {
      await UpdateDownloader.instance.restorePendingIfAny();
      if (UpdateDownloader.instance.state.isDownloaded) {
        await _promptDownloadedInstall();
        return;
      }
      final info = await const AppUpdater().checkForUpdate();
      if (info == null) return;
      if (await _snoozed(_kPromptedVersion, _kPromptedAtMs, info.version)) {
        return;
      }
      if (!_shouldPromptNow) {
        // Backgrounded mid-check: deliver on the next resume (the
        // throttled/cache check there is free) instead of popping a
        // dialog over whatever the user is doing.
        return;
      }
      _dialogOpen = true;
      try {
        await showUpdateDialog(_context!, info);
        await _markPrompted(_kPromptedVersion, _kPromptedAtMs, info.version);
      } finally {
        _dialogOpen = false;
      }
    } catch (_) {
      // Update prompting must never break the app.
    } finally {
      _checking = false;
    }
  }
}

class _UpdateLifecycleObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(UpdateCoordinator.onResumed());
    }
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:ota_update/ota_update.dart';
import 'package:url_launcher/url_launcher.dart';

import '../background/background_service.dart';
import '../widgets/common.dart';
import 'app_updater.dart';
import 'updater_config.dart';

String _trimNotes(String? notes) {
  final text = formatReleaseNotes(notes);
  if (text.isEmpty) return '';
  return text.length > 600 ? '${text.substring(0, 600)}…' : text;
}

/// Shows the "update available" dialog; on confirm, downloads the new
/// APK with progress and hands off to the Android installer.
Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) async {
  final notes = _trimNotes(info.notes);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Update available'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version ${info.version} is available.',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            if (notes.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(notes),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Later'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Download & update'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await _installWithProgress(context, info);
}

Future<void> _installWithProgress(BuildContext context, UpdateInfo info) async {
  // Keep the process running (foreground service) while downloading so
  // locking the screen does not freeze and stall the download.
  await BackgroundService.start('Downloading update…');
  var lastNotifiedPercent = -1;
  try {
    while (true) {
      if (!context.mounted) return;
      final action = await showDialog<_UpdateInstallAction>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StreamBuilder<OtaEvent>(
          stream: AppUpdater().downloadAndInstall(info),
          builder: (context, snapshot) {
            String statusText = 'Downloading update…';
            double? progress;
            String? errorText;
            var finished = false;
            var canRetry = snapshot.hasError;
            final event = snapshot.data;
            if (snapshot.hasError) {
              errorText = 'Update failed: ${snapshot.error}';
            } else if (event != null) {
              switch (event.status) {
                case OtaStatus.DOWNLOADING:
                  final percent = int.tryParse(event.value ?? '');
                  progress = percent == null ? null : percent / 100;
                  statusText = percent == null
                      ? 'Downloading update…'
                      : 'Downloading… $percent%';
                  if (percent != null && percent != lastNotifiedPercent) {
                    lastNotifiedPercent = percent;
                    unawaited(BackgroundService.update(
                        'Downloading update… $percent%',
                        progress: percent));
                  }
                case OtaStatus.INSTALLING:
                  progress = 1;
                  statusText = 'Opening installer…';
                  if (lastNotifiedPercent != 100) {
                    lastNotifiedPercent = 100;
                    unawaited(BackgroundService.update('Opening installer…',
                        progress: 100));
                  }
                case OtaStatus.INSTALLATION_DONE:
                  progress = 1;
                  finished = true;
                  statusText = 'Update installed.';
                case OtaStatus.DOWNLOAD_ERROR:
                  canRetry = true;
                  errorText = 'Could not download the update: '
                      '${event.value ?? 'check your connection and try again.'}';
                case OtaStatus.INSTALLATION_ERROR:
                  errorText = 'Android could not install the update: '
                      '${event.value ?? 'check install permission and storage.'}';
                case OtaStatus.PERMISSION_NOT_GRANTED_ERROR:
                  errorText = 'The update needs permission to install apps. '
                      'Allow Dukenyi to install apps in Android settings, '
                      'then try again.';
                case OtaStatus.CHECKSUM_ERROR:
                  errorText = 'The downloaded update failed its integrity '
                      'check. Please download it again.';
                default:
                  errorText =
                      event.value ?? 'Update failed (${event.status.name}).';
              }
            }
            return AlertDialog(
              title: const Text('Updating Dukenyi'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (errorText == null) ...[
                    LinearProgressIndicator(value: progress),
                    const SizedBox(height: 12),
                    Text(statusText),
                  ] else
                    Text(errorText,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error)),
                ],
              ),
              actions: [
                if (canRetry)
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext)
                        .pop(_UpdateInstallAction.retry),
                    child: const Text('Retry download'),
                  ),
                if (errorText != null)
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext)
                        .pop(_UpdateInstallAction.openRelease),
                    child: const Text('Open GitHub release'),
                  ),
                if (errorText != null || finished)
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext)
                        .pop(_UpdateInstallAction.close),
                    child: const Text('Close'),
                  ),
              ],
            );
          },
        ),
      );

      if (action == _UpdateInstallAction.retry) continue;
      if (action == _UpdateInstallAction.openRelease && context.mounted) {
        final releaseUrl = info.releaseUrl.isEmpty
            ? UpdaterConfig.landingUrl
            : info.releaseUrl;
        var opened = false;
        try {
          opened = await launchUrl(
            Uri.parse(releaseUrl),
            mode: LaunchMode.externalApplication,
          );
        } on PlatformException {
          opened = false;
        }
        if (!opened && context.mounted) {
          showMessage(
              context,
              'Could not open the release page. Visit '
              '${UpdaterConfig.landingUrl} to download the update.');
        }
      }
      return;
    }
  } finally {
    await BackgroundService.stop();
  }
}

enum _UpdateInstallAction { retry, openRelease, close }

/// Manual "Check for updates" flow (Account page): checks GitHub Releases
/// and either offers the update or reports the app is current.
Future<void> checkForUpdatesManually(BuildContext context) async {
  if (!UpdaterConfig.isConfigured) {
    showMessage(context, 'Update checks are not configured for this build.');
    return;
  }
  showMessage(context, 'Checking for updates…');
  final result = await const AppUpdater().checkDetailed();
  if (!context.mounted) return;
  if (result.error != null) {
    showMessage(context,
        'Could not check for updates (${result.error}). Check your connection and try again.');
    return;
  }
  if (result.update == null) {
    showMessage(context, 'You are on the latest version.');
    return;
  }
  await showUpdateDialog(context, result.update!);
}

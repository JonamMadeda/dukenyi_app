import 'package:material_ui/material_ui.dart';
import 'package:ota_update/ota_update.dart';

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
  final stream = AppUpdater().downloadAndInstall(info);
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StreamBuilder<OtaEvent>(
      stream: stream,
      builder: (context, snapshot) {
        String statusText = 'Downloading update…';
        double? progress;
        String? errorText;
        var finished = false;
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
            case OtaStatus.INSTALLING:
              progress = 1;
              statusText = 'Opening installer…';
            case OtaStatus.INSTALLATION_DONE:
              progress = 1;
              finished = true;
              statusText = 'Update installed.';
            default:
              errorText =
                  event.value ?? 'Update failed (${event.status.name}).';
              if (event.status == OtaStatus.INSTALLATION_ERROR) {
                errorText =
                    '$errorText\n\nIf Android reports a signature conflict, '
                    'uninstall the old app, then download the latest APK '
                    'from ${UpdaterConfig.landingUrl} and install it fresh.';
              }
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
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ),
          actions: [
            if (errorText != null || finished)
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Close'),
              ),
          ],
        );
      },
    ),
  );
}

/// Manual "Check for updates" flow (Shop tools): checks GitHub Releases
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

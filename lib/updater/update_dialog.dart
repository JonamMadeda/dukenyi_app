import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/common.dart';
import 'app_installer.dart';
import 'app_updater.dart';
import 'update_downloader.dart';
import 'updater_config.dart';

String _trimNotes(String? notes) {
  final text = formatReleaseNotes(notes);
  if (text.isEmpty) return '';
  return text.length > 600 ? '${text.substring(0, 600)}…' : text;
}

bool _progressDialogOpen = false;

/// Shows the "update available" dialog; on confirm, downloads the new
/// APK with progress and hands off to the Android installer. When the
/// APK is already downloaded (e.g. finished in the background), goes
/// straight to the install prompt.
Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) async {
  final downloader = UpdateDownloader.instance;
  if (downloader.state.isDownloaded &&
      downloader.state.info?.downloadUrl == info.downloadUrl) {
    await showUpdateProgressDialog(context);
    return;
  }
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
  // Start here, outside any dialog: dismissing the progress dialog (or
  // backgrounding the app) must never cancel the download.
  unawaited(UpdateDownloader.instance.start(info));
  if (!context.mounted) return;
  await showUpdateProgressDialog(context);
}

/// Progress / install / error dialog for an update download.
///
/// The download lives in [UpdateDownloader], not in this dialog:
/// dismissing the dialog (or backgrounding the app, or locking the
/// phone) never cancels it — the foreground-service notification keeps
/// reporting progress and tapping it returns here. Installation is only
/// launched from the button below, i.e. from a foreground user tap,
/// because Android blocks background activity starts.
Future<void> showUpdateProgressDialog(BuildContext context) async {
  if (_progressDialogOpen || !context.mounted) return;
  final downloader = UpdateDownloader.instance;
  _progressDialogOpen = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => StreamBuilder<UpdateDownloadState>(
        stream: downloader.stream,
        initialData: downloader.state,
        builder: (context, snapshot) {
          final state = snapshot.data ??
              const UpdateDownloadState(status: UpdateDownloadStatus.idle);
          return _UpdateProgressContent(
            state: state,
            onClose: () => Navigator.of(dialogContext).pop(),
          );
        },
      ),
    );
  } finally {
    _progressDialogOpen = false;
  }
}

class _UpdateProgressContent extends StatelessWidget {
  final UpdateDownloadState state;
  final VoidCallback onClose;
  const _UpdateProgressContent({required this.state, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final downloader = UpdateDownloader.instance;
    final info = state.info;
    final String title;
    final List<Widget> actions = [];

    Widget body;
    switch (state.status) {
      case UpdateDownloadStatus.downloading:
        title = 'Updating Dukenyi';
        final percent =
            state.progress == null ? null : (state.progress! * 100).round();
        body = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinearProgressIndicator(value: state.progress),
            const SizedBox(height: 12),
            Text(percent == null
                ? 'Downloading update…'
                : 'Downloading… $percent%'),
            const SizedBox(height: 4),
            const Text(
              'You can leave Dukenyi or lock your phone — the download '
              'continues in the background.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        );
        actions.add(TextButton(
          onPressed: () {
            unawaited(downloader.cancel());
            onClose();
          },
          child: const Text('Cancel download'),
        ));
        actions.add(FilledButton(
          onPressed: onClose,
          child: const Text('Continue in background'),
        ));
      case UpdateDownloadStatus.downloaded:
        title = 'Update ready';
        body = Text('Version ${info?.version ?? ''} has been downloaded and is '
            'ready to install.');
        actions.add(TextButton(
          onPressed: onClose,
          child: const Text('Later'),
        ));
        actions.add(FilledButton(
          onPressed: () => unawaited(_install(context, onClose)),
          child: const Text('Install update'),
        ));
      case UpdateDownloadStatus.error:
        title = 'Update failed';
        body = Text(
          downloadErrorMessage(state.error),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        );
        if (info != null) {
          actions.add(TextButton(
            onPressed: () => unawaited(downloader.start(info)),
            child: const Text('Retry download'),
          ));
        }
        actions.add(TextButton(
          onPressed: () => unawaited(_openRelease(context, info)),
          child: const Text('Open GitHub release'),
        ));
        actions.add(TextButton(
          onPressed: onClose,
          child: const Text('Close'),
        ));
      case UpdateDownloadStatus.cancelled:
        title = 'Download cancelled';
        body = const Text('The download was cancelled. Your progress is kept — '
            'resuming will not download it again.');
        if (info != null) {
          actions.add(TextButton(
            onPressed: () => unawaited(downloader.start(info)),
            child: const Text('Resume download'),
          ));
        }
        actions.add(TextButton(
          onPressed: onClose,
          child: const Text('Close'),
        ));
      case UpdateDownloadStatus.idle:
        title = 'Updating Dukenyi';
        body = const Text('Preparing download…');
        actions.add(TextButton(
          onPressed: onClose,
          child: const Text('Close'),
        ));
    }

    return AlertDialog(
      title: Text(title),
      content: body,
      actions: actions,
    );
  }

  Future<void> _install(BuildContext context, VoidCallback onClose) async {
    final downloader = UpdateDownloader.instance;
    final path = downloader.state.filePath;
    if (path == null) return;
    if (!await AppInstaller.canInstallPackages()) {
      if (!context.mounted) return;
      await _showInstallPermissionHelp(context);
      return;
    }
    final outcome = await AppInstaller.installApk(path);
    switch (outcome) {
      case InstallLaunchOutcome.launched:
        await AppInstaller.cancelUpdateReadyNotification();
        onClose();
      case InstallLaunchOutcome.permissionRequired:
        if (context.mounted) await _showInstallPermissionHelp(context);
      case InstallLaunchOutcome.fileMissing:
        await downloader.discardDownloaded();
        if (context.mounted) {
          final info = downloader.state.info;
          if (info != null) unawaited(downloader.start(info));
        }
      case InstallLaunchOutcome.noInstaller:
      case InstallLaunchOutcome.failed:
        if (context.mounted) {
          await showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Could not open the installer'),
              content:
                  const Text('Android could not install this update. You can '
                      'download it manually from the release page instead.'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Close'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    unawaited(_openRelease(context, downloader.state.info));
                  },
                  child: const Text('Open GitHub release'),
                ),
              ],
            ),
          );
        }
    }
  }

  Future<void> _showInstallPermissionHelp(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Permission needed to install'),
        content: const Text('Dukenyi needs your permission to install updates. '
            'Allow "Install unknown apps" for Dukenyi, then come back '
            'here and tap Install — your download is already saved.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(AppInstaller.openInstallPermissionSettings());
            },
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
  }

  Future<void> _openRelease(BuildContext context, UpdateInfo? info) async {
    final releaseUrl = (info != null && info.releaseUrl.isNotEmpty)
        ? info.releaseUrl
        : UpdaterConfig.landingUrl;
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
      // ignore: use_build_context_synchronously
      showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Open the release page'),
          content: Text('Could not open the release page automatically. Visit '
              '${UpdaterConfig.landingUrl} to download the update.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    }
  }
}

/// Manual "Check for updates" flow (Account page): checks GitHub Releases
/// and either offers the update or reports the app is current. Bypasses
/// the automatic throttle/snooze, but not a known rate-limit window.
Future<void> checkForUpdatesManually(BuildContext context) async {
  if (!UpdaterConfig.isConfigured) {
    showMessage(context, 'Update checks are not configured for this build.');
    return;
  }
  final updater = const AppUpdater();
  if (!updater.isAndroid) {
    showMessage(
        context,
        'In-app updates are available on Android. Visit '
        '${UpdaterConfig.landingUrl} to download the latest version.');
    return;
  }
  showMessage(context, 'Checking for updates…');
  final result = await updater.checkDetailed(force: true);
  if (!context.mounted) return;

  final downloader = UpdateDownloader.instance;
  await downloader.restorePendingIfAny();
  if (!context.mounted) return;
  if (downloader.state.isDownloaded) {
    await showUpdateProgressDialog(context);
    return;
  }
  if (result.error != null && result.update == null) {
    showMessage(
        context,
        result.error == 'rate_limited'
            ? 'GitHub is rate-limiting update checks right now. '
                'Please try again later.'
            : 'Could not check for updates (${result.error}). '
                'Check your connection and try again.');
    return;
  }
  final update = result.update;
  if (update == null) {
    showSuccess(context, 'You are on the latest version.');
    return;
  }
  if (downloader.state.isDownloading) {
    await showUpdateProgressDialog(context);
    return;
  }
  // Start the download from here (not from inside the progress dialog)
  // so dismissing that dialog can never cancel it.
  unawaited(downloader.start(update));
  await showUpdateProgressDialog(context);
}

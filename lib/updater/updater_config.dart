/// GitHub distribution configuration for in-app updates.
///
/// Override at build time when building a fork:
///   --dart-define=GITHUB_REPO=JonamMadeda/dukenyi_app
///
/// Releases are published on GitHub; the app checks the latest release
/// and downloads its APK asset when the version is newer. The repository
/// must be public for unauthenticated release checks/downloads.
class UpdaterConfig {
  const UpdaterConfig._();

  static const githubRepo = String.fromEnvironment(
    'GITHUB_REPO',
    defaultValue: 'JonamMadeda/dukenyi_app',
  );

  static bool get isConfigured => githubRepo.isNotEmpty;

  static String get latestReleaseUrl =>
      'https://api.github.com/repos/$githubRepo/releases/latest';

  /// Public landing page (fallback manual download if an in-place
  /// update is rejected, e.g. by a signing-key change).
  static const landingUrl =
      'https://jonammadeda.github.io/dukenyi_landing_page/';
}

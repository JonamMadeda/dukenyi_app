/// Public Neon endpoints for the Flutter client. The production defaults
/// keep release builds connected; override them for another deployment:
///
///   --dart-define=NEON_AUTH_BASE_URL=... (value from .env.local)
///   --dart-define=NEON_API_BASE_URL=... (invocation_url from
///       `neon functions get api`)
///
/// DATABASE_URL lives only in Neon env pull / the Function runtime. It must
/// never be passed to the Flutter app.
class NeonConfig {
  const NeonConfig._();

  /// Neon Auth (Managed Better Auth) base URL, including its path.
  static const authBaseUrl = String.fromEnvironment(
    'NEON_AUTH_BASE_URL',
    defaultValue:
        'https://ep-square-heart-boudqw7m.neonauth.c-11.us-east-2.aws.neon.tech/neondb/auth',
  );

  /// Neon Function (`functions.api`) public invocation URL.
  static const apiBaseUrl = String.fromEnvironment(
    'NEON_API_BASE_URL',
    defaultValue:
        'https://br-bold-cherry-bo4bluv0-api.compute.c-11.us-east-2.aws.neon.tech',
  );

  static bool get isConfigured =>
      authBaseUrl.isNotEmpty && apiBaseUrl.isNotEmpty;
}

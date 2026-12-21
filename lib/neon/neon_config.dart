/// Public Neon endpoints for the Flutter client, supplied at build/run
/// time with `--dart-define` (never bake secrets into the client):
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
  static const authBaseUrl =
      String.fromEnvironment('NEON_AUTH_BASE_URL');

  /// Neon Function (`functions.api`) public invocation URL.
  static const apiBaseUrl = String.fromEnvironment('NEON_API_BASE_URL');

  static bool get isConfigured =>
      authBaseUrl.isNotEmpty && apiBaseUrl.isNotEmpty;
}

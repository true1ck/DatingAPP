/// Build settings, passed with `--dart-define-from-file=config/<env>.json`.
///
/// Only values that are safe to ship inside the app belong here: the Supabase
/// URL, the publishable key and the Sentry DSN. Secrets live on the server.
final class Env {
  const new({
    required this.name,
    required this.supabaseUrl,
    required this.supabaseKey,
    required this.sentryDsn,
  });

  const new fromDefines()
    : name = const String.fromEnvironment('MILA_ENV', defaultValue: 'dev'),
      supabaseUrl = const String.fromEnvironment('SUPABASE_URL'),
      supabaseKey = const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
      sentryDsn = const String.fromEnvironment('SENTRY_DSN');

  final String name;
  final String supabaseUrl;
  final String supabaseKey;
  final String sentryDsn;

  bool get hasSupabase => supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
  bool get hasSentry => sentryDsn.isNotEmpty;
}

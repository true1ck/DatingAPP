import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Build settings, passed with `--dart-define-from-file=config/<env>.json`.
///
/// Only values that are safe to ship inside the app belong here. Secrets live
/// on the server.
final class Env {
  const new({
    required this.name,
    required this.supabaseUrl,
    required this.supabaseKey,
    this.sentryDsn = '',
    this.linkHost = '',
    this.posthogKey = '',
    this.posthogHost = '',
    this.firebaseProjectId = '',
    this.firebaseSenderId = '',
    this.firebaseAndroidApiKey = '',
    this.firebaseAndroidAppId = '',
    this.firebaseIosApiKey = '',
    this.firebaseIosAppId = '',
  });

  const new fromDefines()
    : name = const String.fromEnvironment('MILA_ENV', defaultValue: 'dev'),
      supabaseUrl = const String.fromEnvironment('SUPABASE_URL'),
      supabaseKey = const String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY'),
      sentryDsn = const String.fromEnvironment('SENTRY_DSN'),
      linkHost = const String.fromEnvironment('LINK_HOST'),
      posthogKey = const String.fromEnvironment('POSTHOG_KEY'),
      posthogHost = const String.fromEnvironment('POSTHOG_HOST'),
      firebaseProjectId = const String.fromEnvironment('FIREBASE_PROJECT_ID'),
      firebaseSenderId = const String.fromEnvironment('FIREBASE_SENDER_ID'),
      firebaseAndroidApiKey = const String.fromEnvironment(
        'FIREBASE_ANDROID_API_KEY',
      ),
      firebaseAndroidAppId = const String.fromEnvironment(
        'FIREBASE_ANDROID_APP_ID',
      ),
      firebaseIosApiKey = const String.fromEnvironment('FIREBASE_IOS_API_KEY'),
      firebaseIosAppId = const String.fromEnvironment('FIREBASE_IOS_APP_ID');

  final String name;
  final String supabaseUrl;
  final String supabaseKey;
  final String sentryDsn;

  /// The domain whose links open the app.
  final String linkHost;
  final String posthogKey;
  final String posthogHost;
  final String firebaseProjectId;
  final String firebaseSenderId;
  final String firebaseAndroidApiKey;
  final String firebaseAndroidAppId;
  final String firebaseIosApiKey;
  final String firebaseIosAppId;

  bool get isDev => name == 'dev';
  bool get hasSupabase => supabaseUrl.isNotEmpty && supabaseKey.isNotEmpty;
  bool get hasSentry => sentryDsn.isNotEmpty;
  bool get hasPosthog => posthogKey.isNotEmpty && posthogHost.isNotEmpty;
  bool get hasFirebase =>
      firebaseProjectId.isNotEmpty && firebaseSenderId.isNotEmpty;
}

final envProvider = Provider<Env>((ref) => const Env.fromDefines());

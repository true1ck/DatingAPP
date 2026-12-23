import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/app.dart';
import 'package:mila/app/router.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/logger.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> bootstrap(Env env) async {
  Future<void> run() async {
    WidgetsFlutterBinding.ensureInitialized();
    if (env.hasSupabase) {
      await Supabase.initialize(
        url: env.supabaseUrl,
        publishableKey: env.supabaseKey,
      );
    }
    runApp(
      ProviderScope(
        child: MilaApp(router: createRouter(configured: env.hasSupabase)),
      ),
    );
  }

  if (!env.hasSentry) {
    await run();
    return;
  }

  await SentryFlutter.init((options) {
    options
      ..dsn = env.sentryDsn
      ..environment = env.name
      ..sendDefaultPii = false
      ..beforeSend = scrubEvent;
  }, appRunner: run);
}

/// Strips phone numbers and addresses from crash reports before they leave.
SentryEvent scrubEvent(SentryEvent event, Hint hint) {
  final message = event.message;
  if (message != null) {
    event.message = SentryMessage(redact(message.formatted));
  }
  for (final exception in event.exceptions ?? <SentryException>[]) {
    final value = exception.value;
    if (value != null) exception.value = redact(value);
  }
  // Request breadcrumbs can carry query strings with personal data.
  event.breadcrumbs = null;
  return event;
}

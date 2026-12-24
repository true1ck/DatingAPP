import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/app.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/kept.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/platform/shared.dart';
import 'package:mila/core/retry.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/ui/licenses.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

Future<void> bootstrap(Env env) async {
  Future<void> run() async {
    WidgetsFlutterBinding.ensureInitialized();
    registerMilaLicenses();
    // Real paths in the browser, under the base href.
    usePathUrlStrategy();
    // Screen readers in a browser need the semantics tree turned on.
    if (kIsWeb) SemanticsBinding.instance.ensureSemantics();
    if (!env.hasSupabase) {
      runApp(const UnconfiguredApp());
      return;
    }
    configurePlatform();
    const store = PluginSecureStore();
    await initSupabase(env, store);
    final package = await PackageInfo.fromPlatform();
    final kept = await readKept(store);
    runApp(
      ProviderScope(
        retry: providerRetry,
        overrides: [
          envProvider.overrideWithValue(env),
          appVersionProvider.overrideWithValue(package.version),
          secureStoreProvider.overrideWithValue(store),
          keptProvider.overrideWithValue(kept),
        ],
        child: const MilaApp(),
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

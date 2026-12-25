/// Providers for the platform services. Features import this file.
library;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/platform/interfaces.dart';
import 'package:mila/core/platform/platform_io.dart'
    if (dart.library.js_interop) 'package:mila/core/platform/platform_web.dart'
    as impl;
import 'package:mila/core/platform/shared.dart';

export 'package:mila/core/platform/interfaces.dart';
export 'package:mila/core/platform/platform_io.dart'
    if (dart.library.js_interop) 'package:mila/core/platform/platform_web.dart'
    show
        cachesMessages,
        configurePlatform,
        deleteCacheDatabase,
        listenForPresses,
        openCacheDatabase;

/// Whether this is a page in a browser, which needs a connection to open again.
final inBrowserProvider = Provider<bool>((ref) => kIsWeb);

/// Steps back in the browser's history, or null outside a browser.
final browserBackProvider = Provider<void Function(int steps)?>(
  (ref) => impl.browserBack,
);

final secureStoreProvider = Provider<SecureStore>(
  (ref) => const PluginSecureStore(),
);
final pushProvider = Provider<PushService>(
  (ref) => impl.createPushService(ref.watch(envProvider)),
);
final remindersProvider = Provider<LocalReminders>(
  (ref) => impl.createLocalReminders(),
);
final paymentSheetProvider = Provider<PaymentSheet>(
  (ref) => impl.createPaymentSheet(),
);
final selfieCameraProvider = Provider<SelfieCamera>(
  (ref) => impl.createSelfieCamera(),
);
final hostedPageProvider = Provider<HostedPage>((ref) => const UrlHostedPage());
final photoPickerProvider = Provider<PhotoPicker>(
  (ref) => const SystemPhotoPicker(impl.takeBytes),
);
final photoEncoderProvider = Provider<PhotoEncoder>(
  (ref) => impl.createPhotoEncoder(),
);
final sharerProvider = Provider<Sharer>((ref) => const SystemSharer());
final diallerProvider = Provider<Dialler>((ref) => const UrlDialler());
final mapsProvider = Provider<Maps>((ref) => const UrlMaps());
final smsCodeProvider = Provider<SmsCode>((ref) => impl.createSmsCode());
final linkSourceProvider = Provider<LinkSource>(
  (ref) => impl.createLinkSource(),
);
final hapticsProvider = Provider<Haptics>((ref) => const PluginHaptics());

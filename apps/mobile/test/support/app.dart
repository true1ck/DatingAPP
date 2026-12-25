/// The whole app with every outside thing replaced, for tests.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/app.dart';
import 'package:mila/app/router.dart';
import 'package:mila/core/cache.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/env.dart';
import 'package:mila/core/kept.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/retry.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/data/providers.dart';
import 'package:sembast/sembast_memory.dart';

import 'devices.dart';
import 'fakes.dart';
import 'json.dart';
import 'platform.dart';

var _databases = 0;

/// An empty cache that lives in memory. Sembast's pauses use real timers, which
/// a widget test never fires, so they are off.
OfflineCache memoryCache() {
  disableSembastCooperator();
  return OfflineCache(
    () => newDatabaseFactoryMemory().openDatabase('cache-${_databases++}'),
  );
}

/// Every repository and platform service, faked. Set what you need, then
/// [pump].
final class TestApp {
  new({String? signedInAs}) {
    auth.currentUserId = signedInAs;
  }

  /// A member past onboarding.
  new member() : this(signedInAs: userId);

  final config = FakeConfigRepository();
  final auth = FakeAuthRepository();
  final join = FakeJoinRepository();
  final consent = FakeConsentRepository();
  final verification = FakeVerificationRepository();
  final onboarding = FakeOnboardingRepository();
  final profile = FakeProfileRepository();
  final intros = FakeIntrosRepository();
  final dates = FakeDatesRepository();
  final standing = FakeStandingRepository();
  final payments = FakePaymentsRepository();
  final chat = FakeChatRepository();
  final safety = FakeSafetyRepository();
  final events = FakeEventsRepository();
  final account = FakeAccountRepository();
  final device = FakeDeviceRepository();

  final secure = MemorySecureStore();
  final push = FakePush();
  final reminders = FakeReminders();
  final links = FakeLinks();
  final paymentSheet = FakePaymentSheet();
  final selfie = FakeSelfieCamera();
  final hosted = FakeHostedPage();
  final picker = FakePhotoPicker();
  final sharer = FakeSharer();
  final dialler = FakeDialler();
  final maps = FakeMaps();
  final smsCode = FakeSmsCode();
  final haptics = FakeHaptics();
  final signer = FakePhotoSigner();
  final network = StreamController<bool>.broadcast();
  final OfflineCache cache = memoryCache();

  DateTime now = DateTime.utc(2026, 12, 23, 9);
  String version = '1.0.0';
  Env env = const Env(
    name: 'dev',
    supabaseUrl: 'http://localhost',
    supabaseKey: 'publishable',
    linkHost: 'site.test',
  );

  /// Overrides for providers a feature defines itself.
  final extra = <Override>[];

  List<Override> get overrides => [
    ...extra,
    configRepositoryProvider.overrideWithValue(config),
    authRepositoryProvider.overrideWithValue(auth),
    joinRepositoryProvider.overrideWithValue(join),
    consentRepositoryProvider.overrideWithValue(consent),
    verificationRepositoryProvider.overrideWithValue(verification),
    onboardingRepositoryProvider.overrideWithValue(onboarding),
    profileRepositoryProvider.overrideWithValue(profile),
    introsRepositoryProvider.overrideWithValue(intros),
    datesRepositoryProvider.overrideWithValue(dates),
    standingRepositoryProvider.overrideWithValue(standing),
    paymentsRepositoryProvider.overrideWithValue(payments),
    chatRepositoryProvider.overrideWithValue(chat),
    safetyRepositoryProvider.overrideWithValue(safety),
    eventsRepositoryProvider.overrideWithValue(events),
    accountRepositoryProvider.overrideWithValue(account),
    deviceRepositoryProvider.overrideWithValue(device),
    secureStoreProvider.overrideWithValue(secure),
    pushProvider.overrideWithValue(push),
    remindersProvider.overrideWithValue(reminders),
    linkSourceProvider.overrideWithValue(links),
    paymentSheetProvider.overrideWithValue(paymentSheet),
    selfieCameraProvider.overrideWithValue(selfie),
    hostedPageProvider.overrideWithValue(hosted),
    photoPickerProvider.overrideWithValue(picker),
    photoEncoderProvider.overrideWithValue(FakePhotoEncoder()),
    sharerProvider.overrideWithValue(sharer),
    diallerProvider.overrideWithValue(dialler),
    mapsProvider.overrideWithValue(maps),
    smsCodeProvider.overrideWithValue(smsCode),
    hapticsProvider.overrideWithValue(haptics),
    photoSignerProvider.overrideWithValue(signer),
    imageCacheProvider.overrideWithValue(null),
    networkChangesProvider.overrideWithValue(network.stream),
    offlineCacheProvider.overrideWithValue(cache),
    clockProvider.overrideWithValue(() => now),
    envProvider.overrideWithValue(env),
    appVersionProvider.overrideWithValue(version),
  ];

  /// For tests of providers without widgets.
  ProviderContainer container() =>
      ProviderContainer.test(overrides: overrides, retry: providerRetry);

  late ProviderContainer _container;

  /// The running app's providers, after [pump].
  ProviderContainer get running => _container;

  GoRouter get router => _container.read(routerProvider);

  String get location => router.routerDelegate.currentConfiguration.uri.path;

  /// Starts the app, as a cold start would.
  Future<void> pump(WidgetTester tester, {Device? on}) async {
    useDevice(tester, on ?? Devices.phone);
    final kept = await readKept(secure);
    await tester.pumpWidget(
      ProviderScope(
        retry: providerRetry,
        overrides: [...overrides, keptProvider.overrideWithValue(kept)],
        child: const MilaApp(),
      ),
    );
    _container = ProviderScope.containerOf(
      tester.element(find.byType(MilaApp)),
    );
    await tester.pumpAndSettle();
  }
}

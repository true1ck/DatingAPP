/// In-memory repositories, one per interface, for tests only. Set what a call
/// should answer, or `failWith` to make every call fail, then read `calls`.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';

import 'json.dart';

base class Faked {
  final calls = <String>[];
  AppError? failWith;

  Future<T> answer<T>(String call, T Function() value) async {
    calls.add(call);
    final error = failWith;
    if (error != null) throw error;
    return value();
  }

  Future<void> done(String call) => answer<void>(call, () {});

  /// The answer a test must set before the call is made.
  T need<T>(T? value, String name) =>
      value ?? (throw StateError('$runtimeType: set "$name" first'));
}

final class FakeConfigRepository extends Faked implements ConfigRepository {
  PublicConfig config = PublicConfig.fromJson(configJson());
  List<City> cityList = [
    City.fromJson(const {
      'code': 'pune',
      'name': 'Pune',
      'is_open': true,
      'weekly_matching_open': true,
    }),
  ];

  @override
  Future<PublicConfig> publicConfig() => answer('publicConfig', () => config);

  @override
  Future<List<City>> cities() => answer('cities', () => cityList);
}

final class FakeAuthRepository extends Faked implements AuthRepository {
  final _changes = StreamController<String?>.broadcast();

  @override
  String? currentUserId;

  void emit(String? userId) {
    currentUserId = userId;
    _changes.add(userId);
  }

  @override
  Stream<String?> userChanges() => _changes.stream;

  @override
  Future<void> requestCode(String phoneE164) => done('requestCode $phoneE164');

  @override
  Future<void> verifyCode({
    required String phoneE164,
    required String code,
  }) async {
    await done('verifyCode $phoneE164 $code');
    emit(userId);
  }

  @override
  Future<void> signOut() async {
    await done('signOut');
    emit(null);
  }
}

final class FakeJoinRepository extends Faked implements JoinRepository {
  CodeInfo? codeInfo;
  RedeemResult redeemed = RedeemResult.fromJson(const {
    'kind': 'invite',
    'city_code': 'pune',
  });
  WaitlistJoin? joined;
  WaitlistEntry? entry;

  @override
  Future<CodeInfo> checkCode(String code) =>
      answer('checkCode $code', () => need(codeInfo, 'codeInfo'));

  /// What a plain use of a code is refused with; saying yes to the city
  /// gets past it.
  RuleError? otherCity;

  @override
  Future<RedeemResult> redeemCode(String code, {bool moveCity = false}) =>
      answer('redeemCode $code${moveCity ? ' move' : ''}', () {
        if (!moveCity && otherCity != null) throw otherCity!;
        return redeemed;
      });

  /// What the last join said of where they came from.
  ({String? source, String? code})? from;

  @override
  Future<WaitlistJoin> joinWaitlist({
    required String cityCode,
    required Gender gender,
    String? source,
    String? code,
  }) => answer('joinWaitlist $cityCode ${gender.wire}', () {
    from = (source: source, code: code);
    return need(joined, 'joined');
  });

  @override
  Future<WaitlistEntry?> waitlist() => answer('waitlist', () => entry);
}

final class FakeConsentRepository extends Faked implements ConsentRepository {
  List<String> changes = [];

  @override
  Future<List<String>> noticeChanges() =>
      answer('noticeChanges', () => changes);

  List<ConsentRecord> records = [];

  @override
  Future<void> accept({
    required String noticeVersion,
    required Set<ConsentPurpose> purposes,
  }) => done('accept $noticeVersion ${purposes.map((p) => p.wire).join(',')}');

  @override
  Future<List<ConsentRecord>> consents() => answer('consents', () => records);

  @override
  Future<void> setConsent(ConsentPurpose purpose, {required bool granted}) =>
      done('setConsent ${purpose.wire} $granted');
}

final class FakeVerificationRepository extends Faked
    implements VerificationRepository {
  VerificationSession? session;
  VerificationStep selfieStep = VerificationStep.call;
  VerificationState state = VerificationState.fromJson(verificationJson());

  /// Thrown by the next selfie uploads, one each.
  final selfieErrors = <AppError>[];

  /// What DigiLocker was last asked for.
  IdDocument? document;

  @override
  Future<VerificationSession> start({
    required String idempotencyKey,
    IdDocument? document,
  }) => answer('start', () {
    this.document = document;
    return need(session, 'session');
  });

  @override
  Future<void> withoutDigilocker() => answer('withoutDigilocker', () {
    state = VerificationState.fromJson(
      verificationJson()
        ..addAll({'status': 'pending', 'provider': 'cashfree', 'step': 'call'}),
    );
  });

  @override
  Future<VerificationStep> submitSelfie({
    required String ref,
    required Uint8List jpeg,
    required String idempotencyKey,
  }) => answer('submitSelfie $ref', () {
    if (selfieErrors.isNotEmpty) throw selfieErrors.removeAt(0);
    return selfieStep;
  });

  @override
  Future<VerificationState> status() => answer('status', () => state);
}

final class FakeOnboardingRepository extends Faked
    implements OnboardingRepository {
  Onboarding current = Onboarding.fromJson(onboardingJson('active', '/intros'));
  List<Area> areaList = [];
  List<InterviewQuestion> questionList = [];
  Map<String, InterviewAnswer> answerMap = {};
  List<Preference> preferenceList = [];
  PreferenceImpact impact = PreferenceImpact.fromJson(const {'pool_size': 40});
  OnboardingState nextState = OnboardingState.interviewDone;
  final updates = <ProfileChanges>[];

  /// Lets a test carry an accepted change into the profile it serves.
  void Function(ProfileChanges changes)? onUpdate;

  /// Lets a test move onboarding on when an answer is saved.
  void Function(String questionId)? onAnswer;

  /// Everything sent to be saved.
  final saved = <Preference>[];
  AppError? submitError;

  @override
  Future<Onboarding> onboarding() => answer('onboarding', () => current);

  int? refusedAge;

  @override
  Future<int?> underAgeRefusal() => answer('underAgeRefusal', () => refusedAge);

  @override
  Future<OnboardingState> restoreAccount() =>
      answer('restoreAccount', () => nextState);

  @override
  Future<List<Area>> areas(String cityCode) =>
      answer('areas $cityCode', () => areaList);

  @override
  Future<List<InterviewQuestion>> questions() =>
      answer('questions', () => questionList);

  @override
  Future<Map<String, InterviewAnswer>> answers() =>
      answer('answers', () => answerMap);

  @override
  Future<void> saveAnswer(
    String questionId, {
    List<String>? choiceIds,
    int? scaleValue,
    String? written,
  }) async {
    await done('saveAnswer $questionId ${choiceIds ?? scaleValue ?? written}');
    onAnswer?.call(questionId);
  }

  @override
  Future<List<Preference>> preferences() =>
      answer('preferences', () => preferenceList);

  @override
  Future<PreferenceImpact> savePreferences(List<Preference> items) =>
      answer('savePreferences ${items.length}', () {
        saved.addAll(items);
        return impact;
      });

  @override
  Future<OnboardingState> submitInterview() => answer('submitInterview', () {
    if (submitError case final error?) throw error;
    return nextState;
  });

  @override
  Future<void> updateProfile(ProfileChanges changes) async {
    await done('updateProfile');
    updates.add(changes);
    onUpdate?.call(changes);
  }
}

final class FakeProfileRepository extends Faked implements ProfileRepository {
  OwnProfile profile = OwnProfile.fromJson(profileJson());
  List<OwnPhoto> photoList = [];
  List<Prompt> promptList = [];
  List<ProfilePrompt> myPromptList = [];
  PhotoUploadResult upload = PhotoUploadResult.fromJson(const {
    'moderation': 'approved',
    'reason': null,
  });
  OnboardingState submitted = OnboardingState.profileSubmitted;
  PublicProfile? previewProfile;

  @override
  Future<OwnProfile> me() => answer('me', () => profile);

  @override
  Future<List<OwnPhoto>> photos() => answer('photos', () => photoList);

  @override
  Future<List<Prompt>> prompts() => answer('prompts', () => promptList);

  @override
  Future<List<ProfilePrompt>> myPrompts() =>
      answer('myPrompts', () => myPromptList);

  @override
  Future<PhotoUploadResult> uploadPhoto({
    required String photoId,
    required int position,
    required Uint8List jpeg,
  }) => answer('uploadPhoto $position', () => upload);

  @override
  Future<void> reorderPhotos(List<String> photoIds) =>
      done('reorderPhotos ${photoIds.join(',')}');

  @override
  Future<void> deletePhoto(String photoId) => done('deletePhoto $photoId');

  @override
  Future<void> savePrompt({
    required int position,
    required String promptId,
    required String answer,
  }) => done('savePrompt $position $promptId');

  @override
  Future<OnboardingState> submitProfile() =>
      answer('submitProfile', () => submitted);

  @override
  Future<PublicProfile> preview() =>
      answer('preview', () => need(previewProfile, 'previewProfile'));
}

final class FakeIntrosRepository extends Faked implements IntrosRepository {
  WeekIntros weekIntros = WeekIntros.fromJson(weekJson());
  PublicProfile publicProfile = PublicProfile.fromJson(publicProfileJson());
  IntroAnswer reply = IntroAnswer.fromJson(const {'status': 'waiting'});
  final changed = StreamController<void>.broadcast();

  @override
  Future<WeekIntros> week() => answer('week', () => weekIntros);

  @override
  Future<void> markDropSeen(String runId) => done('markDropSeen $runId');

  @override
  Future<PublicProfile> profile(String userId) =>
      answer('profile $userId', () => publicProfile);

  @override
  Future<IntroAnswer> sayYes(String introId, YesTarget target, String? note) =>
      answer('sayYes $introId ${target.type.wire}', () => reply);

  @override
  Future<IntroAnswer> pass(String introId, PassReason reason) =>
      answer('pass $introId ${reason.wire}', () => reply);

  @override
  Stream<void> changes() => changed.stream;
}

final class FakeStandingRepository extends Faked implements StandingRepository {
  Standing now = const Standing();
  CancelWarning warning = CancelWarning.fromJson(const {});

  @override
  Future<Standing> standing() => answer('standing', () => now);

  @override
  Future<CancelWarning> cancelWarning(String dateId) =>
      answer('cancelWarning $dateId', () => warning);
}

final class FakeDatesRepository extends Faked implements DatesRepository {
  DateList list = DateList.fromJson({
    'upcoming': <Object>[],
    'past': <Object>[],
  });
  DateCard card = DateCard.fromJson(dateCardJson());
  DateOptions dateOptions = DateOptions.fromJson({
    'date': dateCardJson(step: 'choose_slot', status: 'pending_slot'),
    'options': [slotJson()],
  });
  final changed = StreamController<void>.broadcast();

  @override
  Future<DateList> dates() => answer('dates', () => list);

  @override
  Future<DateCard> date(String dateId) => answer('date $dateId', () => card);

  @override
  Future<DateOptions> options(String dateId) =>
      answer('options $dateId', () => dateOptions);

  @override
  Future<BookResult> book(String dateId, String slotId) => answer(
    'book $dateId $slotId',
    () => BookResult.fromJson({'date': dateCardJson(), 'needs_payment': false}),
  );

  @override
  Future<DateCard> releaseSlot(String dateId) =>
      answer('releaseSlot $dateId', () => card);

  @override
  Future<DateOptions> requestNewTimes(String dateId) =>
      answer('requestNewTimes $dateId', () => dateOptions);

  @override
  Future<CancelResult> cancel(
    String dateId, {
    required RefundIfCancel expectedRefund,
    String? reason,
  }) => answer(
    'cancel $dateId ${expectedRefund.wire}',
    () => CancelResult.fromJson({
      'date': dateCardJson(step: 'cancelled', status: 'cancelled'),
      'refund': expectedRefund.wire,
    }),
  );

  /// Like the live channel, it says "connected" as soon as it is listened to.
  @override
  Stream<void> changes() => Stream.multi((listener) {
    listener.add(null);
    final heard = changed.stream.listen(listener.add);
    listener.onCancel = heard.cancel;
  });
}

final class FakePaymentsRepository extends Faked implements PaymentsRepository {
  PaymentOrder? order;
  List<PaymentRecord> records = [];
  Receipt? written;

  @override
  Future<PaymentOrder> createOrder(
    String dateId, {
    required String idempotencyKey,
  }) => answer('createOrder $dateId', () => need(order, 'order'));

  @override
  Future<List<PaymentRecord>> history() => answer('history', () => records);

  @override
  Future<Receipt> receipt(String paymentId) =>
      answer('receipt $paymentId', () => need(written, 'receipt'));
}

final class FakeChatRepository extends Faked implements ChatRepository {
  Conversation info = Conversation.fromJson(conversationJson());
  List<Message> stored = [];
  final signals = StreamController<ChatSignal>.broadcast();

  @override
  Future<Conversation> conversation(String conversationId) =>
      answer('conversation $conversationId', () => info);

  @override
  Future<List<Message>> messages(
    String conversationId, {
    DateTime? before,
    int pageSize = 50,
  }) => answer(
    'messages $conversationId',
    () => [
      for (final message in stored.reversed)
        if (before == null || message.createdAt.isBefore(before)) message,
    ].take(pageSize).toList(),
  );

  @override
  Future<Message> send({
    required String id,
    required String conversationId,
    required String body,
  }) => answer('send $body', () {
    final message = Message.fromJson({
      ...messageJson(id: id, body: body),
      'sender_id': userId,
    });
    stored.add(message);
    return message;
  });

  @override
  Future<void> markRead(String conversationId) =>
      done('markRead $conversationId');

  @override
  Stream<ChatSignal> watch(String conversationId) => signals.stream;
}

final class FakeSafetyRepository extends Faked implements SafetyRepository {
  List<BlockedMember> blocked = [];
  List<SafetyPerson> people = [];
  List<MyReport> reports = [];
  DateTime? shared;

  /// The report goes into one already made.
  bool added = false;

  @override
  Future<List<SafetyPerson>> reportable() => answer('reportable', () => people);

  @override
  Future<DateTime?> sharedUntil(String dateId) =>
      answer('sharedUntil $dateId', () => shared);

  @override
  Future<CheckinResult> checkin(String dateId, CheckinAnswer answer_) => answer(
    'checkin $dateId ${answer_.wire}',
    () => CheckinResult.fromJson({
      'checkin': {
        'due_at': '2026-12-27T12:15:00+00:00',
        'answered_at': '2026-12-27T12:20:00+00:00',
        'answer': answer_.wire,
      },
      'emergency_number': '112',
    }),
  );

  @override
  Future<ShareLink> createShareLink(String dateId) =>
      answer('createShareLink $dateId', () {
        final link = ShareLink.fromJson(const {
          'url': 'https://site.test/s/token',
          'expires_at': '2026-12-28T12:00:00+00:00',
        });
        shared = link.expiresAt;
        return link;
      });

  @override
  Future<void> revokeShareLink(String dateId) =>
      answer('revokeShareLink $dateId', () => shared = null);

  @override
  Future<FeedbackResult> submitFeedback(String dateId, DateFeedback feedback) =>
      answer(
        'submitFeedback $dateId',
        () => FeedbackResult.fromJson(const {'both_yes': null}),
      );

  /// What `answerNoShow` gives back.
  DateCard? answered;

  @override
  Future<DateCard> answerNoShow(
    String dateId, {
    required bool wasThere,
    String? note,
  }) => answer('answerNoShow $dateId $wasThere ${note ?? ''}', () => answered!);

  @override
  Future<ReportReceipt> report({
    required String reportedId,
    required ContextType contextType,
    required String contextId,
    required ReportCategory category,
    String? details,
    bool alsoBlock = true,
  }) => answer(
    'report $reportedId ${category.wire} $alsoBlock',
    () => ReportReceipt.fromJson({
      'report_id': 'report-1',
      'reference': 'R-0001',
      'added': added,
    }),
  );

  @override
  Future<void> block(String userId) => done('block $userId');

  @override
  Future<List<BlockedMember>> blocks() => answer('blocks', () => blocked);

  @override
  Future<void> unblock(String userId) => done('unblock $userId');

  @override
  Future<List<MyReport>> myReports() => answer('myReports', () => reports);
}

final class FakeEventsRepository extends Faked implements EventsRepository {
  EventList list = EventList.fromJson({
    'upcoming': [eventJson()],
    'past': <Object>[],
  });
  Event one = Event.fromJson(eventJson());
  List<EventPerson> attendees = [];

  @override
  Future<EventList> events() => answer('events', () => list);

  @override
  Future<Event> event(String eventId) => answer('event $eventId', () => one);

  @override
  Future<Event> rsvp(String eventId, {required bool going}) =>
      answer('rsvp $eventId $going', () => one);

  @override
  Future<List<EventPerson>> people(String eventId) =>
      answer('people $eventId', () => attendees);

  @override
  Future<int> submitPicks(String eventId, List<String> pickedIds) =>
      answer('submitPicks $eventId', () => pickedIds.length);
}

final class FakeAccountRepository extends Faked implements AccountRepository {
  List<InviteRecord> inviteList = [];
  List<NotificationItem> items = [];
  NotificationSettings settings = const NotificationSettings();
  PrivateDetails? details;
  ExportStatus? export;

  @override
  Future<OnboardingState> setPause({required bool paused}) => answer(
    'setPause $paused',
    () => paused ? OnboardingState.paused : OnboardingState.active,
  );

  @override
  Future<NewInvite> createInvite() => answer(
    'createInvite',
    () => NewInvite.fromJson(const {
      'code': 'INVITE1',
      'expires_at': '2027-01-06T00:00:00+00:00',
    }),
  );

  @override
  Future<List<InviteRecord>> invites() => answer('invites', () => inviteList);

  @override
  Future<List<NotificationItem>> notifications({
    DateTime? before,
    int pageSize = 30,
  }) => answer('notifications', () => items);

  @override
  Future<int> markNotificationsRead([List<String>? ids]) =>
      answer('markNotificationsRead ${ids?.join(',') ?? 'all'}', () => 0);

  @override
  Future<NotificationSettings> notificationSettings() =>
      answer('notificationSettings', () => settings);

  @override
  Future<void> saveNotificationSettings(NotificationSettings value) async {
    await done('saveNotificationSettings');
    settings = value;
  }

  @override
  Future<PrivateDetails> privateDetails() =>
      answer('privateDetails', () => need(details, 'details'));

  @override
  Future<void> updateEmail(String? email) => done('updateEmail $email');

  /// What `my_email` answers.
  Map<String, Object?> email = {
    'email': null,
    'pending': null,
    'available': true,
  };

  /// Thrown by the next code typed, once.
  RuleError? codeError;

  @override
  Future<MemberEmail> myEmail() =>
      answer('myEmail', () => MemberEmail.fromJson(email));

  @override
  Future<bool> startEmail(String address) => answer('startEmail $address', () {
    email = {...email, 'pending': address};
    return false;
  });

  @override
  Future<void> confirmEmail(String code) => answer('confirmEmail $code', () {
    final error = codeError;
    codeError = null;
    if (error != null) throw error;
    email = {...email, 'email': email['pending'], 'pending': null};
  });

  @override
  Future<void> removeEmail() => answer('removeEmail', () {
    email = {...email, 'email': null, 'pending': null};
  });

  @override
  Future<void> setPrivatePhotos({required bool private}) =>
      done('setPrivatePhotos $private');

  @override
  Future<ExportStatus> requestExport() => answer(
    'requestExport',
    () => ExportStatus.fromJson(const {
      'request_id': 'export-1',
      'status': 'pending',
    }),
  );

  @override
  Future<ExportStatus?> exportStatus() => answer('exportStatus', () => export);

  @override
  Future<String> exportDownloadUrl(String requestId) =>
      answer('exportDownloadUrl $requestId', () => 'https://site.test/export');

  @override
  Future<String> deleteAccount({bool evenWithDate = false}) =>
      answer('deleteAccount $evenWithDate', () => '2027-01-22');

  @override
  Future<String> contactSupport(SupportTopic topic, String message) =>
      answer('contactSupport ${topic.wire}', () => 'S-0001');

  /// The JSON of the threads, so a reply can be added to one.
  List<Map<String, Object?>> threads = [];

  @override
  Future<List<SupportThread>> supportThreads() => answer(
    'supportThreads',
    () => [for (final thread in threads) SupportThread.fromJson(thread)],
  );

  @override
  Future<SupportThread> replySupport(String reference, String body) =>
      answer('replySupport $reference $body', () {
        final thread = threads.firstWhere((t) => t['reference'] == reference);
        thread['status'] = 'open';
        thread['messages'] = [
          ...thread['messages']! as List<Object?>,
          {'from': 'you', 'body': body, 'at': '2026-12-23T09:00:00+00:00'},
        ];
        return SupportThread.fromJson(thread);
      });
}

final class FakeDeviceRepository extends Faked implements DeviceRepository {
  @override
  Future<void> register({
    required String token,
    required String platform,
    String? appVersion,
  }) => done('register $token $platform $appVersion');

  @override
  Future<void> unregister(String token) => done('unregister $token');
}

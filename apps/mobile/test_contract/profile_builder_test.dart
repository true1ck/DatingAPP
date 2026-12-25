/// Photos, prompts, review and resubmission against the real functions, storage
/// and the upload function.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/core/supabase.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/onboarding.dart';
import 'package:mila/domain/profile.dart';
import 'package:mila/features/profile_builder/application/photo_prep.dart';
import 'package:mila/features/profile_builder/data/supabase_profile_repository.dart';

import 'intros_support.dart';
import 'support/stack.dart';

Matcher _rule(String code) =>
    throwsA(isA<RuleError>().having((e) => e.code, 'code', code));

/// What the app sends: a crop, made 1080 by 1350.
Uint8List _picture(int shade) => finishCrop((
  bytes: img.encodeJpg(
    img.fill(
      img.Image(width: 900, height: 1125),
      color: img.ColorRgb8(shade, 120, 200 - shade),
    ),
  ),
  left: 0,
  top: 0,
  width: 900,
  height: 1125,
))!;

void main() {
  group('a profile', skip: noStack, () {
    late SupabaseClient service;
    late Member member;
    late Reviewer reviewer;
    late SupabaseProfileRepository profile;

    setUpAll(() async {
      service = serviceClient();
      reviewer = await Reviewer.create(service);
      member = await Member.create();
      await prepare(
        service,
        member.id,
        name: 'Isha',
        gender: 'woman',
        state: 'interview_done',
      );
      profile = SupabaseProfileRepository(member.rpc, scratchCache());
    });
    tearDownAll(() async {
      await member.remove();
      await reviewer.remove(service);
      await service.dispose();
    });

    Future<PhotoUploadResult> upload(int position, [String? id]) =>
        profile.uploadPhoto(
          photoId: id ?? newId(),
          position: position,
          jpeg: _picture(40 * (position + 1)),
        );

    Future<void> decide(String decision, [String? reason]) => reviewer.rpc.call(
      'admin_review_profile',
      params: {'user_id': member.id, 'decision': decision, 'reason': ?reason},
      parse: (data) => data,
    );

    test('is built, turned down, fixed and approved', () async {
      await expectLater(profile.submitProfile(), _rule('need_3_photos'));

      final first = newId();
      final sent = await upload(0, first);
      expect(sent.moderation, ModerationStatus.pending);
      expect(sent.reason, isNull);
      // A retry after the answer was lost adds nothing.
      expect((await upload(0, first)).moderation, ModerationStatus.pending);
      await upload(1);
      await upload(2);

      var photos = await profile.photos();
      expect([for (final p in photos) p.position], [0, 1, 2]);
      expect(photos.first.id, first);
      // The member can read back their own picture.
      final urls = PhotoUrls(SupabasePhotoSigner(member.rpc), DateTime.now);
      expect(await urls.large(photos.first.storagePath), startsWith('http'));

      await profile.reorderPhotos([photos[1].id, photos[0].id, photos[2].id]);
      photos = await profile.photos();
      expect(photos[1].id, first);
      await profile.deletePhoto(photos[2].id);
      expect(await profile.photos(), hasLength(2));
      await upload(2);

      final prompts = await profile.prompts();
      await expectLater(
        profile.savePrompt(
          position: 0,
          promptId: prompts[0].id,
          answer: 'Short',
        ),
        _rule('too_short'),
      );
      await expectLater(
        profile.savePrompt(
          position: 0,
          promptId: prompts[0].id,
          answer: 'Call me on 98450 12345 tonight.',
        ),
        _rule('contains_contact_details'),
      );
      for (var i = 0; i < 3; i++) {
        await profile.savePrompt(
          position: i,
          promptId: prompts[i].id,
          answer: 'Filter coffee, then a slow walk in the park.',
        );
      }
      await expectLater(
        profile.savePrompt(
          position: 1,
          promptId: prompts[0].id,
          answer: 'The same question, somewhere else.',
        ),
        _rule('duplicate_prompt'),
      );
      expect(await profile.myPrompts(), hasLength(3));

      expect(await profile.submitProfile(), OnboardingState.profileSubmitted);
      expect((await profile.me()).onboardingState.wire, 'profile_submitted');

      await decide('request_changes', 'Use a photo where your face is clear.');
      var me = await profile.me();
      expect(me.onboardingState, OnboardingState.rejected);
      expect(me.reviewNote, 'Use a photo where your face is clear.');

      photos = await profile.photos();
      await profile.deletePhoto(photos.first.id);
      await upload(2);
      await profile.reorderPhotos([
        for (final p in (await profile.photos()).reversed) p.id,
      ]);
      expect(await profile.submitProfile(), OnboardingState.profileSubmitted);

      await decide('approve');
      me = await profile.me();
      // Straight to active where the city is already matching.
      expect(me.onboardingState.isMember, isTrue);
      final seen = await profile.preview();
      expect(seen.photos, hasLength(3));
      expect(seen.prompts, hasLength(3));
      expect(seen.intro, isNull);

      // After approval an edit is checked before others see it.
      await profile.savePrompt(
        position: 0,
        promptId: prompts[0].id,
        answer: 'A new answer that nobody has read yet.',
      );
      // Others keep the answer that was approved until the new one is read.
      final shown = (await profile.preview()).prompts;
      expect(shown, hasLength(3));
      expect(
        shown.map((p) => p.answer),
        isNot(contains('A new answer that nobody has read yet.')),
      );
      final mine = await profile.myPrompts();
      expect(mine.first.moderation, ModerationStatus.pending);
    });
  });
}

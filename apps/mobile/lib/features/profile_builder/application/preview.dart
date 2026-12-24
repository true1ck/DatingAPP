/// The member's profile as others will see it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/formats.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/features/profile_builder/application/builder.dart';

typedef Preview = ({PublicProfile profile, bool pending, bool private});

final FutureProvider<Preview> previewProvider =
    FutureProvider.autoDispose<Preview>((ref) async {
      final data = await ref.watch(builderProvider.future);
      final me = data.me;
      if (me.onboardingState.isMember) {
        // What the server shows others now: only what has been checked.
        final shown = await ref.watch(profileRepositoryProvider).preview();
        return (
          profile: shown,
          pending:
              shown.changesHeld ||
              data.photos.any(
                (p) => p.moderation == ModerationStatus.pending,
              ) ||
              data.answers.any((a) => a.moderation == ModerationStatus.pending),
          private: me.privatePhotos,
        );
      }
      // Before approval nobody can see anything, so the page is made from what
      // will be shown once it is.
      final city = me.cityCode;
      final areas = city == null
          ? const <Area>[]
          : await ref.watch(onboardingRepositoryProvider).areas(city);
      return (
        profile: draftProfile(
          data,
          area: areas.where((area) => area.id == me.areaId).firstOrNull?.name,
          today: toIst(ref.watch(clockProvider)()),
        ),
        pending: false,
        private: me.privatePhotos,
      );
    });

/// The same shape `get_profile` answers with, from the member's own rows.
PublicProfile draftProfile(
  BuilderData data, {
  required String? area,
  required DateTime today,
}) {
  final me = data.me;
  return PublicProfile.fromJson({
    'person': {
      'id': me.id,
      'first_name': me.firstName,
      'age': _age(me.birthDate, today),
      'area': area,
      'verified': true,
      'private_photos': me.privatePhotos,
    },
    'photos': [
      for (final photo in data.photos)
        if (photo.moderation != ModerationStatus.rejected)
          {
            'id': photo.id,
            'path': photo.storagePath,
            'locked': false,
            'width': photo.width,
            'height': photo.height,
          },
    ],
    'prompts': [
      for (final answer in data.answers)
        if (answer.moderation != ModerationStatus.rejected)
          {
            'id': answer.id,
            'question': data.questionOf(answer.promptId) ?? '',
            'answer': answer.answer,
          },
    ],
    'basics': me.raw,
  });
}

int _age(String? birthDate, DateTime today) {
  final born = birthDate == null ? null : DateTime.tryParse(birthDate);
  if (born == null) return 0;
  final had =
      today.month > born.month ||
      (today.month == born.month && today.day >= born.day);
  return today.year - born.year - (had ? 0 : 1);
}

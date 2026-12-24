/// Words and pictures shared by the profile screens.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/photo_urls.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/l10n/app_localizations.dart';

/// One of the member's own pictures, once it can be shown.
ImageProvider? ownPicture(WidgetRef ref, String? path) => path == null
    ? null
    : ref.watch(photoProvider((path: path, small: false))).value;

String refusalText(UploadRejection reason, AppLocalizations l10n) =>
    switch (reason) {
      UploadRejection.noFace => l10n.profileBuilderRefusedNoFace,
      UploadRejection.notMatchingSelfie => l10n.profileBuilderRefusedNotYou,
      UploadRejection.inappropriate => l10n.profileBuilderRefusedInappropriate,
      UploadRejection.tooLarge => l10n.profileBuilderRefusedTooLarge,
      UploadRejection.unsupportedFormat => l10n.profileBuilderRefusedFormat,
      UploadRejection.other => l10n.profileBuilderRefusedOther,
    };

/// Where a photo or answer stands. Before the profile is sent, and while a
/// reviewer is waiting for changes, nothing new is "in review".
String moderationText(
  ModerationStatus status,
  OnboardingState state,
  AppLocalizations l10n,
) => switch (status) {
  ModerationStatus.approved => l10n.profileBuilderApproved,
  ModerationStatus.rejected => l10n.profileBuilderRejected,
  ModerationStatus.pending =>
    state == OnboardingState.interviewDone || state == OnboardingState.rejected
        ? l10n.profileBuilderNotReviewed
        : l10n.profileBuilderInReview,
};

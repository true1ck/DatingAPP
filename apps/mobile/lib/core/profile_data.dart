/// Words a profile for `ProfileView`, so that introductions and the member's
/// own preview show a person the same way.
library;

import 'package:flutter/painting.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/domain/person.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/profile/profile_view_model.dart';

/// [image] gives the picture for a photo the viewer may see, or null while it
/// is not there. [lockedMessage] is said over a private photo.
ProfileViewData profileViewData(
  PublicProfile profile, {
  required AppLocalizations l10n,
  required ImageProvider? Function(Picture picture) image,
  String lockedMessage = '',
  String? why,
  String? notice,
}) {
  final person = profile.person;
  final pictures = profile.photos;
  final count = pictures.length;

  ProfileViewPhoto photo(int index) {
    final picture = pictures[index];
    final locked = picture.locked || picture.path == null;
    return ProfileViewPhoto(
      // A locked photo has no id of its own.
      id: picture.id ?? 'locked-$index',
      semanticLabel: l10n.coreProfilePhotoOf(
        index + 1,
        count,
        person.firstName,
      ),
      image: locked ? null : image(picture),
      lockedMessage: locked ? lockedMessage : null,
      retryLabel: l10n.coreRetry,
    );
  }

  ProfileViewPrompt prompt(PromptItem item) => ProfileViewPrompt(
    id: item.id,
    question: item.question,
    answer: item.answer,
  );

  // The first photo leads; after it, answers and photos take turns.
  final rest = count > 1 ? count - 1 : 0;
  final answers = profile.prompts;
  final items = <ProfileViewItem>[
    for (var i = 0; i < answers.length || i < rest; i++) ...[
      if (i < answers.length) prompt(answers[i]),
      if (i < rest) photo(i + 1),
    ],
  ];

  final basics = profile.basics;
  final work = [
    basics.jobTitle,
    basics.company,
    person.area,
  ].nonNulls.where((part) => part.isNotEmpty).join(' · ');

  return ProfileViewData(
    name: person.firstName,
    age: person.age,
    hero: count == 0
        ? ProfileViewPhoto(id: 'none', semanticLabel: person.firstName)
        : photo(0),
    subtitle: work.isEmpty ? null : work,
    verifiedLabel: person.verified ? l10n.coreVerified : null,
    facts: profileFacts(basics, l10n),
    why: why,
    notice: notice,
    items: items,
  );
}

/// Only what the person shared, each as a few words.
List<String> profileFacts(Basics basics, AppLocalizations l10n) {
  final height = basics.heightCm;
  final inches = height == null ? 0 : (height / 2.54).round();
  return [
    if (height != null) l10n.coreFactHeight(inches ~/ 12, inches % 12),
    ?switch (basics.diet) {
      null => null,
      Diet.veg => l10n.coreFactDietVeg,
      Diet.eggetarian => l10n.coreFactDietEggetarian,
      Diet.nonVeg => l10n.coreFactDietNonVeg,
      Diet.vegan => l10n.coreFactDietVegan,
      Diet.jain => l10n.coreFactDietJain,
    },
    ?switch (basics.smoking) {
      null => null,
      Frequency.never => l10n.coreFactSmokingNever,
      Frequency.sometimes => l10n.coreFactSmokingSometimes,
      Frequency.often => l10n.coreFactSmokingOften,
    },
    ?switch (basics.drinking) {
      null => null,
      Frequency.never => l10n.coreFactDrinkingNever,
      Frequency.sometimes => l10n.coreFactDrinkingSometimes,
      Frequency.often => l10n.coreFactDrinkingOften,
    },
    if (basics.languages.isNotEmpty) basics.languages.join(', '),
    ?switch (basics.wantsChildren) {
      null => null,
      WantsChildren.yes => l10n.coreFactChildrenYes,
      WantsChildren.no => l10n.coreFactChildrenNo,
      WantsChildren.open => l10n.coreFactChildrenOpen,
    },
    ?switch (basics.intent) {
      null => null,
      RelationshipIntent.serious => l10n.coreFactIntentSerious,
      RelationshipIntent.marriageOneToTwoYears =>
        l10n.coreFactIntentMarriageSoon,
      RelationshipIntent.marriageOpen => l10n.coreFactIntentMarriageOpen,
      RelationshipIntent.notSure => l10n.coreFactIntentNotSure,
    },
    ?basics.religion,
    ?basics.education,
  ];
}

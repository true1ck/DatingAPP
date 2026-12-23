/// The words for the server's choices, shared by the screens that show them.
library;

import 'package:mila/domain/enums.dart';
import 'package:mila/l10n/app_localizations.dart';

String genderLabel(Gender value, AppLocalizations l10n) => switch (value) {
  Gender.woman => l10n.labelsWoman,
  Gender.man => l10n.labelsMan,
  Gender.nonbinary => l10n.labelsNonbinary,
};

/// "Who would you like to meet?"
String genderPluralLabel(Gender value, AppLocalizations l10n) =>
    switch (value) {
      Gender.woman => l10n.labelsWomen,
      Gender.man => l10n.labelsMen,
      Gender.nonbinary => l10n.labelsNonbinaryPeople,
    };

String intentLabel(RelationshipIntent value, AppLocalizations l10n) =>
    switch (value) {
      RelationshipIntent.serious => l10n.labelsIntentSerious,
      RelationshipIntent.marriageOneToTwoYears => l10n.labelsIntentMarriageSoon,
      RelationshipIntent.marriageOpen => l10n.labelsIntentMarriageOpen,
      RelationshipIntent.notSure => l10n.labelsIntentNotSure,
    };

String dietLabel(Diet value, AppLocalizations l10n) => switch (value) {
  Diet.veg => l10n.labelsDietVeg,
  Diet.eggetarian => l10n.labelsDietEggetarian,
  Diet.nonVeg => l10n.labelsDietNonVeg,
  Diet.vegan => l10n.labelsDietVegan,
  Diet.jain => l10n.labelsDietJain,
};

String frequencyLabel(Frequency value, AppLocalizations l10n) =>
    switch (value) {
      Frequency.never => l10n.labelsFrequencyNever,
      Frequency.sometimes => l10n.labelsFrequencySometimes,
      Frequency.often => l10n.labelsFrequencyOften,
    };

String wantsChildrenLabel(WantsChildren value, AppLocalizations l10n) =>
    switch (value) {
      WantsChildren.yes => l10n.labelsWantsChildrenYes,
      WantsChildren.no => l10n.labelsWantsChildrenNo,
      WantsChildren.open => l10n.labelsWantsChildrenOpen,
    };

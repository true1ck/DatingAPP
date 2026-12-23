import 'package:mila/core/labels.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/enums.dart';
import 'package:mila/l10n/app_localizations.dart';

String attributeLabel(PreferenceAttribute attribute, AppLocalizations l10n) =>
    switch (attribute) {
      PreferenceAttribute.age => l10n.preferencesAge,
      PreferenceAttribute.height => l10n.preferencesHeight,
      PreferenceAttribute.travelMinutes => l10n.preferencesTravel,
      PreferenceAttribute.intent => l10n.preferencesIntent,
      PreferenceAttribute.religion => l10n.preferencesReligion,
      PreferenceAttribute.diet => l10n.preferencesDiet,
      PreferenceAttribute.smoking => l10n.preferencesSmoking,
      PreferenceAttribute.drinking => l10n.preferencesDrinking,
      PreferenceAttribute.children => l10n.preferencesChildren,
      PreferenceAttribute.languages => l10n.preferencesLanguages,
    };

/// The words for one wire value of a list preference.
String choiceLabel(
  PreferenceAttribute attribute,
  String wire,
  AppLocalizations l10n,
) {
  String? of<T extends Object>(
    List<T> values,
    String Function(T value) name,
    String Function(T value) label,
  ) => [
    for (final value in values)
      if (name(value) == wire) label(value),
  ].firstOrNull;
  return switch (attribute) {
        PreferenceAttribute.intent => of(
          RelationshipIntent.values,
          (v) => v.wire,
          (v) => intentLabel(v, l10n),
        ),
        PreferenceAttribute.diet => of(
          Diet.values,
          (v) => v.wire,
          (v) => dietLabel(v, l10n),
        ),
        PreferenceAttribute.smoking || PreferenceAttribute.drinking => of(
          Frequency.values,
          (v) => v.wire,
          (v) => frequencyLabel(v, l10n),
        ),
        PreferenceAttribute.children => of(
          WantsChildren.values,
          (v) => v.wire,
          (v) => wantsChildrenLabel(v, l10n),
        ),
        _ => null,
      } ??
      wire;
}

/// What a preference asks for, in words.
String valueText(Preference preference, AppLocalizations l10n) {
  final attribute = preference.attribute;
  return switch (preference.value) {
    RangeValue(:final min, :final max) =>
      attribute == PreferenceAttribute.height
          ? l10n.preferencesHeightRange(min, max)
          : l10n.preferencesAgeRange(min, max),
    MaxValue(:final max) => l10n.preferencesTravelUpTo(max),
    AnyOfValue(:final anyOf) => [
      for (final value in anyOf) choiceLabel(attribute, value, l10n),
    ].join(', '),
    ChildrenValue(:final hasChildren, :final anyOf) => [
      if (hasChildren == true) l10n.preferencesHasChildren,
      if (hasChildren == false) l10n.preferencesNoChildren,
      if (anyOf != null)
        l10n.preferencesWants(
          [for (final value in anyOf) choiceLabel(attribute, value, l10n)]
              .join(', '),
        ),
    ].join(' · '),
  };
}

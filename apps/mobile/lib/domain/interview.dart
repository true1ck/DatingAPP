/// Areas, interview questions and answers, and preferences.
library;

import 'package:mila/domain/json.dart';

final class Area {
  new fromJson(Json json)
    : id = json['id']! as String,
      cityCode = json['city_code']! as String,
      name = json['name']! as String;

  final String id;
  final String cityCode;
  final String name;
}

enum QuestionKind implements Wire {
  single,
  multi,
  scale,
  written,
  unknown;

  @override
  String get wire => name;
}

final class Choice {
  new fromJson(Json json)
    : id = json['id']! as String,
      label = json['label']! as String;

  final String id;
  final String label;
}

final class InterviewQuestion {
  new fromJson(Json json)
    : id = json['id']! as String,
      kind = wire(QuestionKind.values, json['kind'], QuestionKind.unknown),
      question = json['question']! as String,
      options = asList(json['options'], Choice.fromJson),
      feature = json['feature'] as String? ?? '',
      sort = asIntOrNull(json['sort']) ?? 0;

  final String id;
  final QuestionKind kind;
  final String question;
  final List<Choice> options;
  final String feature;
  final int sort;
}

final class InterviewAnswer {
  new fromJson(Json json)
    : questionId = json['question_id']! as String,
      choiceIds = json['choice_ids'] == null
          ? null
          : asStrings(json['choice_ids']),
      scaleValue = asIntOrNull(json['scale_value']),
      written = json['written'] as String?;

  final String questionId;
  final List<String>? choiceIds;
  final int? scaleValue;
  final String? written;
}

enum Importance implements Wire {
  must,
  nice,
  none;

  @override
  String get wire => name;
}

enum PreferenceAttribute implements Wire {
  age('age'),
  height('height'),
  travelMinutes('travel_minutes'),
  intent('intent'),
  religion('religion'),
  diet('diet'),
  smoking('smoking'),
  drinking('drinking'),
  children('children'),
  languages('languages');

  new(this.wire);

  @override
  final String wire;
}

/// The `value` object of a preference; its shape depends on the attribute.
sealed class PreferenceValue {
  const new();

  static PreferenceValue parse(PreferenceAttribute attribute, Json json) =>
      switch (attribute) {
        PreferenceAttribute.age || PreferenceAttribute.height => RangeValue(
          asInt(json['min']),
          asInt(json['max']),
        ),
        PreferenceAttribute.travelMinutes => MaxValue(asInt(json['max'])),
        PreferenceAttribute.children => ChildrenValue(
          hasChildren: json['has_children'] as bool?,
          anyOf: json['any_of'] == null ? null : asStrings(json['any_of']),
        ),
        _ => AnyOfValue(asStrings(json['any_of'])),
      };

  Json toJson();
}

/// Age and height.
final class RangeValue extends PreferenceValue {
  const new(this.min, this.max);

  final int min;
  final int max;

  @override
  Json toJson() => {'min': min, 'max': max};
}

/// Travel time in minutes.
final class MaxValue extends PreferenceValue {
  const new(this.max);

  final int max;

  @override
  Json toJson() => {'max': max};
}

/// Intent, diet, smoking, drinking (their wire names), religion, languages.
final class AnyOfValue extends PreferenceValue {
  const new(this.anyOf);

  final List<String> anyOf;

  @override
  Json toJson() => {'any_of': anyOf};
}

final class ChildrenValue extends PreferenceValue {
  const new({this.hasChildren, this.anyOf});

  final bool? hasChildren;

  /// Of `yes`, `no`, `open`.
  final List<String>? anyOf;

  @override
  Json toJson() => {'has_children': ?hasChildren, 'any_of': ?anyOf};
}

final class Preference {
  const new({
    required this.attribute,
    required this.importance,
    required this.value,
  });

  /// Null for an attribute this build doesn't know.
  static Preference? tryParse(Json json) {
    final attribute = wireOrNull(PreferenceAttribute.values, json['attribute']);
    if (attribute == null) return null;
    return Preference(
      attribute: attribute,
      importance: wire(Importance.values, json['importance'], Importance.nice),
      value: PreferenceValue.parse(attribute, asJson(json['value'])),
    );
  }

  final PreferenceAttribute attribute;
  final Importance importance;
  final PreferenceValue value;

  Json toJson() => {
    'attribute': attribute.wire,
    'importance': importance.wire,
    'value': value.toJson(),
  };
}

/// What `save_preferences` says about the musts.
final class PreferenceImpact {
  new fromJson(Json json)
    : poolSize = asIntOrNull(json['pool_size']),
      matching = asIntOrNull(json['matching']),
      excludedShare = {
        for (final entry
            in (asJsonOrNull(json['excluded_share']) ?? const {}).entries)
          ?wireOrNull(PreferenceAttribute.values, entry.key): asDoubleOrNull(
            entry.value,
          ),
      };

  /// People in the city pool, when the server says.
  final int? poolSize;

  /// People who meet every must together; null under 20.
  final int? matching;

  /// Musts only. Null while the pool is too small to say anything.
  final Map<PreferenceAttribute, double?> excludedShare;
}

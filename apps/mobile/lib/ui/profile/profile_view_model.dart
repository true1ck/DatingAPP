import 'package:flutter/widgets.dart';

/// What the profile view shows. Plain values only: the features map their own
/// models onto this.
@immutable
class ProfileViewData {
  const new({
    required this.name,
    required this.hero,
    this.age,
    this.subtitle,
    this.verifiedLabel,
    this.facts = const [],
    this.why,
    this.items = const [],
    this.notice,
  });

  final String name;
  final int? age;

  /// The first photo, shown large with the name on it.
  final ProfileViewPhoto hero;

  /// Job and area.
  final String? subtitle;

  /// "Verified"; null shows no tick.
  final String? verifiedLabel;

  /// Height, diet, languages and so on, each already worded.
  final List<String> facts;

  /// Why the two were introduced; null hides the band.
  final String? why;

  /// Prompts and further photos, in the order to show them.
  final List<ProfileViewItem> items;

  /// A line above the facts, such as what the other person liked.
  final String? notice;
}

/// Something on a profile a member can say yes to.
@immutable
sealed class ProfileViewItem {
  const new({required this.id});

  final String id;
}

final class ProfileViewPrompt extends ProfileViewItem {
  const new({required super.id, required this.question, required this.answer});

  final String question;
  final String answer;
}

final class ProfileViewPhoto extends ProfileViewItem {
  const new({
    required super.id,
    required this.semanticLabel,
    this.image,
    this.lockedMessage,
    this.retryLabel,
  });

  /// For example "Photo 2 of 5 of Aarav".
  final String semanticLabel;
  final ImageProvider? image;

  /// Non-null for a private photo that is not yet visible, for example
  /// "Shows when Aarav says yes".
  final String? lockedMessage;
  final String? retryLabel;

  bool get locked => lockedMessage != null;
}

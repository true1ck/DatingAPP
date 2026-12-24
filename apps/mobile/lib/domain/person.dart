/// Other people as the server shows them to this member.
library;

import 'package:mila/domain/enums.dart';
import 'package:mila/domain/intro.dart';
import 'package:mila/domain/json.dart';

/// A picture. Paths are signed on the phone, so storage policies decide again.
/// A picture the member may not see is `locked` with no path.
final class Picture {
  new fromJson(Json json)
    : id = json['id'] as String?,
      path = json['path'] as String?,
      locked = json['locked'] == true,
      width = asIntOrNull(json['width']),
      height = asIntOrNull(json['height']);

  final String? id;
  final String? path;
  final bool locked;
  final int? width;
  final int? height;
}

final class Person {
  new fromJson(Json json)
    : id = json['id']! as String,
      firstName = json['first_name']! as String,
      age = asInt(json['age']),
      area = json['area'] as String?,
      verified = json['verified'] == true,
      privatePhotos = json['private_photos'] == true,
      photo = json['photo'] == null
          ? null
          : Picture.fromJson(asJson(json['photo']));

  final String id;
  final String firstName;
  final int age;
  final String? area;
  final bool verified;
  final bool privatePhotos;
  final Picture? photo;

  /// The card of someone this member can no longer see: they ended contact, or
  /// their account is gone. The name the server sends stands for nobody.
  bool get isBlank => firstName == 'A member' && !verified && photo == null;
}

final class PromptItem {
  new fromJson(Json json)
    : id = json['id']! as String,
      question = json['question']! as String,
      answer = json['answer']! as String;

  final String id;
  final String question;
  final String answer;
}

final class Basics {
  new fromJson(Json json)
    : intent = wireOrNull(RelationshipIntent.values, json['intent']),
      jobTitle = json['job_title'] as String?,
      company = json['company'] as String?,
      education = json['education'] as String?,
      heightCm = asIntOrNull(json['height_cm']),
      languages = asStrings(json['languages']),
      religion = json['religion'] as String?,
      diet = wireOrNull(Diet.values, json['diet']),
      smoking = wireOrNull(Frequency.values, json['smoking']),
      drinking = wireOrNull(Frequency.values, json['drinking']),
      wantsChildren = wireOrNull(WantsChildren.values, json['wants_children']);

  final RelationshipIntent? intent;
  final String? jobTitle;
  final String? company;
  final String? education;
  final int? heightCm;
  final List<String> languages;
  final String? religion;
  final Diet? diet;
  final Frequency? smoking;
  final Frequency? drinking;
  final WantsChildren? wantsChildren;
}

/// `get_profile`.
final class PublicProfile {
  new fromJson(Json json)
    : person = Person.fromJson(asJson(json['person'])),
      photos = asList(json['photos'], Picture.fromJson),
      prompts = asList(json['prompts'], PromptItem.fromJson),
      basics = Basics.fromJson(asJson(json['basics'])),
      changesHeld = json['changes_held'] == true,
      intro = json['intro'] == null
          ? null
          : Intro.fromJson(asJson(json['intro']));

  final Person person;
  final List<Picture> photos;
  final List<PromptItem> prompts;
  final Basics basics;

  /// On the member's own preview: something they changed is still being
  /// checked, so this is what others see until then.
  final bool changesHeld;

  /// The latest introduction between the two; null when previewing yourself.
  final Intro? intro;
}

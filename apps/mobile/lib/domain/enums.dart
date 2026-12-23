/// Enums shared by several areas (api.md 1.2). Nullable fields parse an
/// unknown value to null; non-null fields have an explicit fallback.
library;

import 'package:mila/domain/json.dart';

enum Gender implements Wire {
  woman,
  man,
  nonbinary;

  @override
  String get wire => name;
}

/// What a member is looking for (`intent` on the wire).
enum RelationshipIntent implements Wire {
  serious('serious'),
  marriageOneToTwoYears('marriage_1_2y'),
  marriageOpen('marriage_open'),
  notSure('not_sure');

  new(this.wire);

  @override
  final String wire;
}

enum Diet implements Wire {
  veg('veg'),
  eggetarian('eggetarian'),
  nonVeg('non_veg'),
  vegan('vegan'),
  jain('jain');

  new(this.wire);

  @override
  final String wire;
}

/// Smoking and drinking.
enum Frequency implements Wire {
  never,
  sometimes,
  often;

  @override
  String get wire => name;
}

enum WantsChildren implements Wire {
  yes,
  no,
  open;

  @override
  String get wire => name;
}

enum ModerationStatus implements Wire {
  pending,
  approved,
  rejected;

  @override
  String get wire => name;
}

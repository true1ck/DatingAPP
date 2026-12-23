/// Small readers for server JSON. Unknown keys are never touched, and an
/// unknown enum string becomes the caller's fallback, so the server can add
/// values without breaking builds already installed.
library;

typedef Json = Map<String, Object?>;

/// An enum value with the exact string the server uses for it.
abstract interface class Wire {
  String get wire;
}

Json asJson(Object? value) => (value! as Map).cast<String, Object?>();

Json? asJsonOrNull(Object? value) => value == null ? null : asJson(value);

List<T> asList<T>(Object? value, T Function(Json json) parse) => [
  for (final item in value as List<Object?>? ?? const []) parse(asJson(item)),
];

List<String> asStrings(Object? value) => [
  for (final item in value as List<Object?>? ?? const []) item! as String,
];

// The server's `num` may arrive as an int or a double.
int asInt(Object? value) => (value! as num).toInt();

int? asIntOrNull(Object? value) => (value as num?)?.toInt();

double? asDoubleOrNull(Object? value) => (value as num?)?.toDouble();

DateTime asTime(Object? value) => DateTime.parse(value! as String);

DateTime? asTimeOrNull(Object? value) =>
    value == null ? null : DateTime.parse(value as String);

T wire<T extends Wire>(List<T> values, Object? raw, T fallback) =>
    wireOrNull(values, raw) ?? fallback;

T? wireOrNull<T extends Wire>(List<T> values, Object? raw) {
  for (final value in values) {
    if (value.wire == raw) return value;
  }
  return null;
}

import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// A random UUID, for photo ids, message ids and idempotency keys.
String newId() => _uuid.v4();

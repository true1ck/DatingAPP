import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef Clock = DateTime Function();

/// Everything that reads the time does it through here, so tests can stand at
/// any minute of the week.
final clockProvider = Provider<Clock>((ref) => DateTime.now);

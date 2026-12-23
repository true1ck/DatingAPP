import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/data/providers.dart';

/// Ten digits; reviewers' and test numbers start 00, real ones 6 to 9.
final _indianMobile = RegExp(r'^(?:[6-9]\d{9}|00\d{8})$');

bool isMobileNumber(String digits) => _indianMobile.hasMatch(digits);

/// The number a code was sent to, and when.
final class SentCode {
  const new(this.digits, this.at);

  final String digits;
  final DateTime at;

  String get e164 => '+91$digits';
}

final sentCodeProvider = NotifierProvider<SentCodeNotifier, SentCode?>(
  SentCodeNotifier.new,
);

class SentCodeNotifier extends Notifier<SentCode?> {
  @override
  SentCode? build() => null;

  /// Asks for a code for [digits]. Throws `AppError`.
  Future<void> send(String digits) async {
    await ref.read(authRepositoryProvider).requestCode('+91$digits');
    state = SentCode(digits, ref.read(clockProvider)());
  }
}

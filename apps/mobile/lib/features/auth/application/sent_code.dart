import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mila/core/clock.dart';
import 'package:mila/core/kept.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/domain/json.dart';

/// Ten digits; reviewers' and test numbers start 00, real ones 6 to 9.
final _indianMobile = RegExp(r'^(?:[6-9]\d{9}|00\d{8})$');

bool isMobileNumber(String digits) => _indianMobile.hasMatch(digits);

/// How long a number waits before it can be sent another code.
const resendAfter = Duration(seconds: 30);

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
  /// About as long as a code can still be typed in.
  static const _keptFor = Duration(minutes: 15);

  @override
  SentCode? build() {
    final kept = keptEntry(
      ref.read(keptProvider),
      sentCodeKey,
      now: ref.read(clockProvider)(),
      keep: _keptFor,
    );
    final digits = kept?['digits'];
    return digits is String && isMobileNumber(digits)
        ? SentCode(digits, asTime(kept!['at']))
        : null;
  }

  /// Asks for a code for [digits]. Throws `AppError`.
  Future<void> send(String digits) async {
    await ref.read(authRepositoryProvider).requestCode('+91$digits');
    final now = ref.read(clockProvider)();
    state = SentCode(digits, now);
    keep(ref.read(secureStoreProvider), sentCodeKey, {
      'digits': digits,
    }, now: now);
  }
}

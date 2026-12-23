import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/session.dart';
import 'package:mila/features/join/presentation/code_check_view.dart';
import 'package:mila/features/join/presentation/waitlist_view.dart';

/// One address for both sides of sign-in.
class JoinScreen extends ConsumerWidget {
  const new({this.code, super.key});

  /// From an invite link.
  final String? code;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedOut = ref.watch(
      sessionProvider.select((session) => session is SignedOut),
    );
    return signedOut
        ? CodeCheckView(key: ValueKey(code), initialCode: code)
        : WaitlistView(key: ValueKey(code), initialCode: code);
  }
}

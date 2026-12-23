/// The identity check, with whichever provider the local functions run:
/// manual, as `supabase/functions/.env.example` has it, or sandbox.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/ids.dart';
import 'package:mila/domain/verification.dart';
import 'package:mila/features/verification/data/supabase_verification_repository.dart';

import 'onboarding_support.dart';
import 'support/stack.dart';

/// Whether this server has `get_verification` yet.
Future<bool> _hasStatus(SupabaseVerificationRepository repository) async {
  try {
    await repository.status();
    return true;
  } on ServerError catch (error) {
    if (error.code == 'server_outdated') return false;
    rethrow;
  }
}

void main() {
  group('the identity check', skip: noStack, () {
    openCity();

    late Member member;
    late Member inviter;
    late SupabaseVerificationRepository repository;
    setUp(() async {
      (member: member, inviter: inviter) = await admittedMember();
      repository = SupabaseVerificationRepository(member.rpc);
    });
    tearDown(() async {
      await member.remove();
      await inviter.remove();
    });

    test('an attempt has a ref, and the same key is the same one', () async {
      final key = newId();
      final first = await repository.start(idempotencyKey: key);
      expect(
        first.provider,
        anyOf(VerificationProvider.manual, VerificationProvider.sandbox),
      );
      expect(first.ref, isNotEmpty);
      final again = await repository.start(idempotencyKey: key);
      expect(again.ref, first.ref);
    });

    test('the status says where the check stands', () async {
      if (!await _hasStatus(repository)) {
        markTestSkipped('this server has no get_verification yet');
        return;
      }
      final before = await repository.status();
      expect(before.status, VerificationStatus.none);
      expect(before.step, VerificationStep.start);
      expect(before.attemptsLeft, greaterThan(0));
    });

    test('a photo that is not a JPEG is refused', () async {
      if (!await _hasStatus(repository)) {
        markTestSkipped('this server has no verification-selfie yet');
        return;
      }
      final session = await repository.start(idempotencyKey: newId());
      await expectLater(
        repository.submitSelfie(
          ref: session.ref,
          jpeg: Uint8List.fromList([1, 2, 3]),
          idempotencyKey: newId(),
        ),
        rule('invalid_image'),
      );
    });
  });
}

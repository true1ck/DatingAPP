import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/verification_repository.dart';
import 'package:mila/domain/json.dart';

final class SupabaseVerificationRepository implements VerificationRepository {
  new(this._rpc);

  final Rpc _rpc;

  @override
  Future<VerificationSession> start({
    required String idempotencyKey,
    IdDocument? document,
  }) => _rpc.invoke(
    'verification-start',
    idempotencyKey: idempotencyKey,
    body: {'document': ?document?.wire},
    parse: (data) => VerificationSession.fromJson(asJson(data)),
  );

  @override
  Future<void> withoutDigilocker() =>
      _rpc.command('verification_without_digilocker');

  @override
  Future<VerificationStep> submitSelfie({
    required String ref,
    required Uint8List jpeg,
    required String idempotencyKey,
  }) => _rpc.invoke(
    'verification-selfie',
    fields: {'ref': ref},
    file: () => http.MultipartFile.fromBytes(
      'selfie',
      jpeg,
      filename: 'selfie.jpg',
      contentType: MediaType('image', 'jpeg'),
    ),
    idempotencyKey: idempotencyKey,
    timeout: const Duration(seconds: 90),
    parse: (data) => wire(
      VerificationStep.values,
      asJson(data)['step'],
      VerificationStep.unknown,
    ),
  );

  @override
  Future<VerificationState> status() => _rpc.call(
    'get_verification',
    parse: (data) => VerificationState.fromJson(asJson(data)),
  );
}

import 'dart:typed_data';

import 'package:mila/core/cache.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/logger.dart';
import 'package:mila/core/rpc.dart';
import 'package:mila/data/contracts/profile_repository.dart';
import 'package:mila/domain/json.dart';
import 'package:supabase/supabase.dart';

final class SupabaseProfileRepository implements ProfileRepository {
  new(this._rpc, this._cache);

  static const _bucket = 'photos';

  final Rpc _rpc;
  final OfflineCache _cache;

  @override
  Future<OwnProfile> me() => _cache.readThrough(
    key: 'me',
    fetch: () => _rpc.run(
      'own_profile',
      () => _rpc.client
          .from('profiles')
          .select(OwnProfile.columns)
          .eq('id', _rpc.userId)
          .single(),
    ),
    parse: (data) => OwnProfile.fromJson(asJson(data)),
  );

  @override
  Future<List<OwnPhoto>> photos() => _rpc.run(
    'own_photos',
    () async => asList(
      await _rpc.client
          .from('photos')
          .select(OwnPhoto.columns)
          .eq('user_id', _rpc.userId)
          .order('position', ascending: true),
      OwnPhoto.fromJson,
    ),
  );

  @override
  Future<List<Prompt>> prompts() => _rpc.run(
    'prompts',
    () async => asList(
      await _rpc.client
          .from('prompts')
          .select('id,question,category,sort')
          .order('sort', ascending: true),
      Prompt.fromJson,
    ),
  );

  @override
  Future<List<ProfilePrompt>> myPrompts() => _rpc.run(
    'own_prompts',
    () async => asList(
      await _rpc.client
          .from('profile_prompts')
          .select(ProfilePrompt.columns)
          .eq('user_id', _rpc.userId)
          .order('position', ascending: true),
      ProfilePrompt.fromJson,
    ),
  );

  @override
  Future<PhotoUploadResult> uploadPhoto({
    required String photoId,
    required int position,
    required Uint8List jpeg,
  }) async {
    final path = '${_rpc.userId}/$photoId.jpg';
    try {
      await _rpc.run(
        'upload_photo',
        () => _rpc.client.storage
            .from(_bucket)
            .uploadBinary(
              path,
              jpeg,
              fileOptions: const FileOptions(contentType: 'image/jpeg'),
            ),
        timeout: const Duration(seconds: 90),
      );
    } on RuleError catch (error) {
      // A retry after the file had already arrived.
      if (error.code != 'duplicate') rethrow;
    }
    return await _rpc.invoke(
      'photo-upload-complete',
      body: {'photo_id': photoId, 'position': position},
      idempotencyKey: photoId,
      timeout: const Duration(seconds: 90),
      parse: (data) => PhotoUploadResult.fromJson(asJson(data)),
    );
  }

  @override
  Future<void> reorderPhotos(List<String> photoIds) =>
      _rpc.command('reorder_photos', {'photo_ids': photoIds});

  @override
  Future<void> deletePhoto(String photoId) async {
    final path = await _rpc.call(
      'delete_photo',
      params: {'photo_id': photoId},
      parse: (data) => data as String?,
    );
    if (path == null) return;
    try {
      await _rpc.run(
        'remove_photo_file',
        () => _rpc.client.storage.from(_bucket).remove([path]),
      );
    } on AppError catch (error) {
      // The photo is gone for everyone; the server purges stray files.
      logError('photo file left behind', error);
    }
  }

  @override
  Future<void> savePrompt({
    required int position,
    required String promptId,
    required String answer,
  }) => _rpc.command('save_prompt', {
    'position': position,
    'prompt_id': promptId,
    'answer': answer,
  });

  @override
  Future<OnboardingState> submitProfile() => _rpc.call(
    'submit_profile',
    parse: (data) => wire(
      OnboardingState.values,
      asJson(data)['state'],
      OnboardingState.unknown,
    ),
  );

  @override
  Future<PublicProfile> preview() => _rpc.call(
    'get_profile',
    params: {'user_id': _rpc.userId},
    parse: (data) => PublicProfile.fromJson(asJson(data)),
  );
}

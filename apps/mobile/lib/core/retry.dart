import 'package:mila/core/errors.dart';

/// Riverpod retry policy: only reads that failed for a passing reason, three
/// times at 1, 2 and 4 seconds. Commands are never retried.
Duration? providerRetry(int retryCount, Object error) {
  final passing = switch (error) {
    NetworkError() => true,
    ServerError(:final retryable) => retryable,
    _ => false,
  };
  return passing && retryCount < 3 ? Duration(seconds: 1 << retryCount) : null;
}

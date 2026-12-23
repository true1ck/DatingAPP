import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/banner.dart';
import 'package:mila/ui/components/error_block.dart';
import 'package:mila/ui/tokens/context.dart';

/// Shows loading, failure or data. Data already on screen stays there when a
/// refresh fails, with a thin line saying so.
///
/// It takes plain values, so any state holder can drive it.
class AsyncView<T extends Object> extends StatelessWidget {
  const new({
    required this.data,
    required this.errorMessage,
    required this.builder,
    required this.loading,
    required this.retryLabel,
    required this.onRetry,
    required this.staleMessage,
    super.key,
  });

  /// The last value loaded, or null before the first one.
  final T? data;

  /// The latest failure in words, or null when the last load worked.
  final String? errorMessage;
  final Widget Function(BuildContext context, T data) builder;

  /// Shown until there is something to show, usually a skeleton.
  final Widget loading;
  final String retryLabel;
  final VoidCallback onRetry;

  /// "Couldn't refresh".
  final String staleMessage;

  @override
  Widget build(BuildContext context) {
    final value = data;
    final error = errorMessage;
    if (value != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (error != null) MilaNotice(message: staleMessage),
          Flexible(child: builder(context, value)),
        ],
      );
    }
    if (error == null) return loading;
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.symmetric(horizontal: context.screenPadding),
        child: ErrorBlock(
          message: error,
          retryLabel: retryLabel,
          onRetry: onRetry,
        ),
      ),
    );
  }
}

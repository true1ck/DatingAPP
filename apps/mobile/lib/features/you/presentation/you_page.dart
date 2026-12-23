/// The frame the pages under You share.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/connectivity.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Back, a serif title, then the content.
class YouPage extends ConsumerWidget {
  const new({
    required this.title,
    required this.children,
    this.subtitle,
    this.footer,
    this.onRefresh,
    this.backTo = Paths.you,
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;
  final Widget? footer;
  final Future<void> Function()? onRefresh;

  /// Where back goes when the page was opened by its address.
  final String backTo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final online = ref.watch(connectivityProvider);
    return MilaScaffold(
      onBack: () => context.canPop() ? context.pop() : context.go(backTo),
      backLabel: l10n.youBack,
      notice: online ? null : l10n.youOffline,
      onRefresh: onRefresh,
      footer: footer,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          MilaHeading(title: title, subtitle: subtitle),
          const SizedBox(height: 20),
          ...children,
        ],
      ),
    );
  }
}

/// A provider's data; a skeleton until there is some, or why there is none.
class Loaded<T> extends StatelessWidget {
  const new({
    required this.value,
    required this.builder,
    required this.onRetry,
    this.rows = 3,
    super.key,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback onRetry;

  /// Rows of the skeleton.
  final int rows;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (value.hasValue) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (value.hasError) MilaNotice(message: l10n.youStale),
          builder(value.requireValue),
        ],
      );
    }
    if (value.hasError) {
      return ErrorBlock(
        message: errorText(value.error!, l10n),
        retryLabel: l10n.coreRetry,
        onRetry: onRetry,
      );
    }
    return SkeletonRows(semanticLabel: l10n.youLoading, count: rows);
  }
}

/// A line under a control that says why something did not happen.
class Problem extends StatelessWidget {
  const new(this.error, {super.key});

  final Object error;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Semantics(
      liveRegion: true,
      child: Text(
        errorText(error, AppLocalizations.of(context)),
        style: context.type.body.copyWith(color: context.colors.danger),
      ),
    ),
  );
}

/// A quiet paragraph.
class Note extends StatelessWidget {
  const new(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(
      text,
      style: context.type.body.copyWith(color: context.colors.ink2),
    ),
  );
}

/// A small heading over a group of rows.
class Section extends StatelessWidget {
  const new(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28, bottom: 4),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: context.type.title.copyWith(color: context.colors.ink),
      ),
    ),
  );
}

/// A number that can be called, with the call button on the row.
class CallRow extends ConsumerWidget {
  const new({required this.title, required this.number, super.key});

  final String title;
  final String number;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return MilaRow(
      title: title,
      trailing: MilaButton(
        label: l10n.youCall,
        semanticLabel: l10n.youCallNumber(number),
        variant: MilaButtonVariant.outline,
        expand: false,
        height: 48,
        onPressed: () => unawaited(ref.read(diallerProvider).call(number)),
      ),
    );
  }
}

/// "In danger now? Call 112", which needs no connection.
class EmergencyRow extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final number = ref.watch(configProvider).value?.emergencyNumber ?? '112';
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.colors.soft,
        borderRadius: MilaBorders.sheet,
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.youDanger,
              style: context.type.bodyStrong.copyWith(
                color: context.colors.ink,
              ),
            ),
            const SizedBox(height: 10),
            MilaButton(
              label: l10n.youCallNumber(number),
              icon: MilaIcons.phone,
              variant: MilaButtonVariant.accent,
              onPressed: () =>
                  unawaited(ref.read(diallerProvider).call(number)),
            ),
          ],
        ),
      ),
    );
  }
}

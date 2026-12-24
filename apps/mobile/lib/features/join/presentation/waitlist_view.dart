import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/core/labels.dart';
import 'package:mila/core/platform/platform.dart';
import 'package:mila/core/session.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/join/application/join_providers.dart';
import 'package:mila/features/join/presentation/code_errors.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// Signed in but not let in yet: join the list, see where you stand, or use an
/// invite to skip it.
class WaitlistView extends ConsumerStatefulWidget {
  const new({this.initialCode, super.key});

  final String? initialCode;

  @override
  ConsumerState<WaitlistView> createState() => _WaitlistViewState();
}

class _WaitlistViewState extends ConsumerState<WaitlistView> {
  late final _code = TextEditingController(text: widget.initialCode);
  String? _city;
  Gender? _gender;
  bool _joining = false;
  bool _redeeming = false;
  bool _letIn = false;
  bool _moving = false;
  Object? _joinError;
  Object? _codeError;
  Object? _newsError;
  bool? _newsChoice;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final city = _city;
    final gender = _gender;
    if (city == null || gender == null || _joining) return;
    setState(() {
      _joining = true;
      _joinError = null;
    });
    try {
      final joined = await ref
          .read(joinRepositoryProvider)
          .joinWaitlist(cityCode: city, gender: gender);
      if (!mounted) return;
      if (joined.admitted) {
        setState(() => _letIn = true);
        ref.read(hapticsProvider).success();
      } else {
        ref.invalidate(waitlistProvider);
      }
    } on RuleError catch (error) {
      // Not a failure to show: they are on it, so read their place.
      if (error.code == 'already_listed') {
        ref.invalidate(waitlistProvider);
      } else if (mounted) {
        setState(() => _joinError = error);
      }
    } on AppError catch (error) {
      if (mounted) setState(() => _joinError = error);
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _redeem() async {
    final code = normaliseCode(_code.text);
    if (code.isEmpty || _redeeming) return;
    setState(() {
      _redeeming = true;
      _codeError = null;
    });
    try {
      await ref.read(joinRepositoryProvider).redeemCode(code);
      ref.read(signupErrorProvider.notifier).report(null);
      if (mounted) await goToNextStep(context, ref);
    } on AppError catch (error) {
      if (mounted) setState(() => _codeError = error);
    } finally {
      if (mounted) setState(() => _redeeming = false);
    }
  }

  Future<void> _moveOn() async {
    setState(() {
      _moving = true;
      _joinError = null;
    });
    try {
      await goToNextStep(context, ref);
    } on AppError catch (error) {
      if (mounted) setState(() => _joinError = error);
    } finally {
      if (mounted) setState(() => _moving = false);
    }
  }

  Future<void> _reload() async {
    ref.invalidate(waitlistProvider);
    try {
      // Being let in shows up here first.
      await ref.read(sessionProvider.notifier).refresh();
      if (ref.context.mounted) await ref.read(waitlistProvider.future);
    } on AppError {
      // The view shows its own failure.
    }
  }

  Future<void> _setNews({required bool value}) async {
    setState(() {
      _newsChoice = value;
      _newsError = null;
    });
    try {
      await ref
          .read(consentRepositoryProvider)
          .setConsent(ConsentPurpose.marketing, granted: value);
    } on AppError catch (error) {
      if (mounted) {
        setState(() {
          _newsChoice = !value;
          _newsError = error;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final entry = ref.watch(waitlistProvider);
    final signupError = ref.watch(signupErrorProvider);
    final admitted = _letIn || (entry.value?.admitted ?? false);

    final Widget body;
    Widget? footer;
    if (admitted) {
      body = MilaHeading(
        title: l10n.joinAdmittedTitle,
        subtitle: l10n.joinAdmittedBody,
        large: true,
      );
      footer = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_joinError case final error?) _ErrorLine(errorText(error, l10n)),
          MilaButton(
            label: l10n.joinContinue,
            loading: _moving,
            onPressed: () => unawaited(_moveOn()),
          ),
        ],
      );
    } else if (!entry.hasValue) {
      body = entry.hasError
          ? ErrorBlock(
              message: errorText(entry.error!, l10n),
              retryLabel: l10n.coreRetry,
              onRetry: () => ref.invalidate(waitlistProvider),
            )
          : SkeletonRows(semanticLabel: l10n.joinLoading);
    } else if (entry.value case final listed?) {
      body = _listed(context, listed);
    } else {
      body = _form(context);
      footer = MilaButton(
        label: l10n.joinWaitlistAction,
        loading: _joining,
        onPressed: _city == null || _gender == null
            ? null
            : () => unawaited(_join()),
      );
    }

    return MilaScaffold(
      onRefresh: _reload,
      trailing: MilaButton(
        label: l10n.joinSignOut,
        variant: MilaButtonVariant.text,
        expand: false,
        onPressed: () =>
            unawaited(ref.read(sessionProvider.notifier).signOut()),
      ),
      footer: footer,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (signupError != null && !admitted)
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: _ErrorLine(
                l10n.joinCodeNotUsed(codeErrorText(signupError, l10n)),
              ),
            ),
          body,
          if (!admitted && entry.hasValue) ..._more(context),
        ],
      ),
    );
  }

  Widget _form(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cities = ref.watch(citiesProvider);
    final colors = context.colors;
    final label = context.type.label.copyWith(color: colors.ink2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MilaHeading(title: l10n.joinFormTitle, subtitle: l10n.joinFormBody),
        const SizedBox(height: 24),
        Text(l10n.joinCityLabel, style: label),
        if (!cities.hasValue && cities.hasError)
          ErrorBlock(
            message: errorText(cities.error!, l10n),
            retryLabel: l10n.coreRetry,
            onRetry: () => ref.invalidate(citiesProvider),
          )
        else if (!cities.hasValue)
          SkeletonRows(semanticLabel: l10n.joinLoading, count: 2)
        else if (cities.value!.isEmpty)
          EmptyBlock(
            title: l10n.joinNoCitiesTitle,
            message: l10n.joinNoCitiesBody,
            actionLabel: l10n.coreRetry,
            onAction: () => ref.invalidate(citiesProvider),
          )
        else
          for (final city in cities.value!)
            RadioRow(
              title: city.name,
              selected: _city == city.code,
              onTap: () => setState(() => _city = city.code),
            ),
        const SizedBox(height: 24),
        Text(l10n.joinGenderLabel, style: label),
        for (final gender in Gender.values)
          RadioRow(
            title: genderLabel(gender, l10n),
            selected: _gender == gender,
            onTap: () => setState(() => _gender = gender),
          ),
        if (_joinError case final error?) ...[
          const SizedBox(height: 12),
          _ErrorLine(errorText(error, l10n)),
        ],
      ],
    );
  }

  Widget _listed(BuildContext context, WaitlistEntry entry) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final cities = ref.watch(citiesProvider).value ?? const <City>[];
    final city = [
      for (final city in cities)
        if (city.code == entry.cityCode) city.name,
    ].firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          city == null
              ? l10n.joinListedKicker
              : l10n.joinListedKickerCity(city),
          style: type.label.copyWith(color: colors.ink2),
        ),
        const SizedBox(height: 8),
        Semantics(
          header: true,
          child: Text(switch (entry.positionBand) {
            WaitBand.soon => l10n.joinBandSoon,
            WaitBand.weeks => l10n.joinBandWeeks,
            WaitBand.later => l10n.joinBandLater,
          }, style: type.displayXL.copyWith(color: colors.ink)),
        ),
        const SizedBox(height: 12),
        Text(l10n.joinListedWhy, style: type.body.copyWith(color: colors.ink2)),
        const SizedBox(height: 12),
        Text(
          l10n.joinListedSkip,
          style: type.body.copyWith(color: colors.ink2),
        ),
        const SizedBox(height: 12),
        MilaRow(
          title: l10n.youUpdatesTitle,
          onTap: () => unawaited(context.push(Paths.earlyUpdates)),
        ),
      ],
    );
  }

  /// The invite field and the news switch, under both the form and the place
  /// in the line.
  List<Widget> _more(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final news = ref.watch(eventNewsProvider);
    final newsValue = _newsChoice ?? news.value;
    return [
      const SizedBox(height: 32),
      MilaField(
        controller: _code,
        label: l10n.joinHaveCode,
        hintText: l10n.joinCodeLabel,
        textCapitalization: TextCapitalization.characters,
        textInputAction: TextInputAction.done,
        errorText: _codeError == null ? null : codeErrorText(_codeError!, l10n),
        onChanged: (_) => setState(() => _codeError = null),
        onSubmitted: (_) => unawaited(_redeem()),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: MilaButton(
          label: l10n.joinUseCode,
          variant: MilaButtonVariant.outline,
          expand: false,
          loading: _redeeming,
          onPressed: normaliseCode(_code.text).isEmpty
              ? null
              : () => unawaited(_redeem()),
        ),
      ),
      const SizedBox(height: 24),
      SwitchRow(
        title: l10n.joinNewsTitle,
        subtitle: l10n.joinNewsBody,
        value: newsValue ?? false,
        onChanged: newsValue == null
            ? null
            : (value) => unawaited(_setNews(value: value)),
      ),
      if (_newsError case final error?) _ErrorLine(errorText(error, l10n)),
    ];
  }
}

class _ErrorLine extends StatelessWidget {
  const new(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      liveRegion: true,
      child: Text(
        message,
        style: context.type.small.copyWith(color: context.colors.danger),
      ),
    ),
  );
}

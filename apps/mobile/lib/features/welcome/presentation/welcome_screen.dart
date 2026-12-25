import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/app/links.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/session.dart';
import 'package:mila/features/welcome/presentation/welcome_art.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// The first screen when signed out: the promise and the three ways in.
class WelcomeScreen extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    // Asked here: inside the picture only the picture's own half is known.
    final window = MilaWindow.of(context);
    return PhotoScaffold(
      photo: WelcomeArt(underWords: !window.sideBySide && !window.tabletop),
      header: const _Wordmark(),
      child: const _Ways(),
    );
  }
}

class _Wordmark extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Align(
      alignment: AlignmentDirectional.centerStart,
      // Beside the words the picture hands down its whole height.
      heightFactor: 1,
      child: Text(
        AppLocalizations.of(context).appTitle,
        style: context.type.wordmark.copyWith(color: context.colors.ink),
      ),
    ),
  );
}

class _Ways extends ConsumerWidget {
  const new();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    // The line is left out until the server has said.
    final cities = ref.watch(citiesProvider).value ?? const <City>[];
    final open = [
      for (final city in cities)
        if (city.isOpen) city.name,
    ];
    final names = _list(
      l10n,
      open.isEmpty ? [for (final city in cities) city.name] : open,
    );

    // A fresh start: nothing agreed or typed on an earlier try carries over,
    // except that someone who turns out to be new keeps the invite they gave.
    void enter(String path) {
      ref
          .read(pendingSignupProvider.notifier)
          .clear(keepCode: path == Paths.phone);
      context.go(path);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ref.watch(sessionProvider) case SignedOut(
          ended: true,
          :final underAge,
        )) ...[
          Semantics(
            liveRegion: true,
            child: Text(
              underAge == null
                  ? l10n.welcomeSignedOut
                  : l10n.welcomeUnderAge(underAge),
              style: type.bodyStrong.copyWith(color: colors.ink),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Semantics(
          header: true,
          child: Text(
            l10n.welcomePromise,
            style: type.displayXL.copyWith(color: colors.ink),
          ),
        ),
        if (names.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            open.isEmpty
                ? l10n.welcomeCitiesSoon(names)
                : l10n.welcomeCitiesOpen(names),
            style: type.body.copyWith(color: colors.ink2),
          ),
        ],
        const SizedBox(height: 28),
        MilaButton(
          label: l10n.welcomeHaveInvite,
          variant: MilaButtonVariant.white,
          onPressed: () => enter(Paths.join),
        ),
        const SizedBox(height: 10),
        MilaButton(
          label: l10n.welcomeJoinWaitlist,
          variant: MilaButtonVariant.outlineOnDark,
          onPressed: () => enter(Paths.consent),
        ),
        const SizedBox(height: 4),
        MilaButton(
          label: l10n.welcomeHaveAccount,
          variant: MilaButtonVariant.text,
          onPressed: () => enter(Paths.phone),
        ),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 16,
          children: [
            TextButton(
              onPressed: () => context.push(Paths.legal('privacy')),
              child: Text(l10n.welcomePrivacy),
            ),
            TextButton(
              onPressed: () => context.push(Paths.legal('terms')),
              child: Text(l10n.welcomeTerms),
            ),
          ],
        ),
      ],
    );
  }

  static String _list(AppLocalizations l10n, List<String> names) =>
      switch (names) {
        [] => '',
        [final only] => only,
        [...final first, final last] => l10n.welcomeListAnd(
          first.join(', '),
          last,
        ),
      };
}

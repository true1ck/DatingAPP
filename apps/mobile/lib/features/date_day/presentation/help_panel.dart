/// What shows once help was asked for: the number to call, first, and whether
/// the alert has reached Mila. It promises no call back and no time.
library;

import 'package:flutter/widgets.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/features/date_day/application/check_in.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

class HelpPanel extends StatelessWidget {
  const new({
    required this.number,
    required this.checkin,
    required this.told,
    required this.cannotCall,
    required this.onCall,
    this.safetyPhone,
    super.key,
  });

  /// The emergency number, 112.
  final String number;

  /// Mila's own line, if there is one.
  final String? safetyPhone;
  final CheckinState checkin;

  /// False when Mila can't be told about this date any more: only call.
  final bool told;

  /// The device could not start a call.
  final bool cannotCall;
  final ValueChanged<String> onCall;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final refusal = checkin.refusal;
    final status = !told
        ? l10n.dateDayNotSent
        : checkin.helpWaiting
        ? checkin.retrying
              ? l10n.dateDayNotTold(number)
              : l10n.dateDayTelling
        : refusal != null
        ? errorText(refusal, l10n)
        : l10n.dateDayTold(number);
    final line = safetyPhone;

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.soft,
          border: Border.all(color: colors.accent, width: 1.5),
          borderRadius: MilaBorders.sheet,
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The number comes first, so it is in view at any size.
              MilaButton(
                label: l10n.dateDayCall(number),
                icon: MilaIcons.phone,
                variant: MilaButtonVariant.accent,
                onPressed: () => onCall(number),
              ),
              const SizedBox(height: 10),
              Text(
                cannotCall
                    ? l10n.dateDayCannotCall(number)
                    : l10n.dateDayCallFallback(number),
                style: type.body.copyWith(color: colors.ink2),
              ),
              if (line != null) ...[
                const SizedBox(height: 10),
                MilaButton(
                  label: l10n.dateDaySafetyLine,
                  variant: MilaButtonVariant.outlineOnDark,
                  onPressed: () => onCall(line),
                ),
              ],
              const SizedBox(height: 14),
              Semantics(
                liveRegion: true,
                child: Text(
                  status,
                  style: type.body.copyWith(color: colors.ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

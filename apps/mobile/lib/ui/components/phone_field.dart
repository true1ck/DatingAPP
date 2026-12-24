import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/context.dart';

/// A ten-digit Indian mobile number, written large and grouped 5 + 5.
class PhoneField extends StatelessWidget {
  const new({
    required this.controller,
    required this.label,
    this.onChanged,
    this.onSubmitted,
    this.errorText,
    this.prefix = '+91',
    this.enabled = true,
    this.autofocus = false,
    super.key,
  });

  /// Holds the grouped text; read it with [digitsOf].
  final TextEditingController controller;

  /// For example "Mobile number".
  final String label;

  /// Receives the digits alone.
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final String? errorText;
  final String prefix;
  final bool enabled;
  final bool autofocus;

  static String digitsOf(String text) => text.replaceAll(RegExp(r'\D'), '');

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    final error = errorText;
    return MediaQuery.withClampedTextScaling(
      // Already large; past this the number would not fit a small phone.
      maxScaleFactor: 1.3,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: colors.fieldLine)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    prefix,
                    style: type.inputLarge.copyWith(color: colors.ink),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Semantics(
                  label: label,
                  child: TextField(
                    controller: controller,
                    enabled: enabled,
                    autofocus: autofocus,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.done,
                    autofillHints: enabled
                        ? const [AutofillHints.telephoneNumberNational]
                        : null,
                    inputFormatters: const [_PhoneFormatter()],
                    onChanged: (text) => onChanged?.call(digitsOf(text)),
                    onSubmitted: (text) => onSubmitted?.call(digitsOf(text)),
                    style: type.inputLarge.copyWith(
                      color: colors.ink,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      error: error == null ? null : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: type.small.copyWith(color: colors.danger),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Keeps ten digits and a space after the fifth, however the number is written:
/// a country code (`+91`, or `91` in front of ten digits) and a leading zero
/// are dropped, typed or pasted.
class _PhoneFormatter extends TextInputFormatter {
  const new();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var digits = PhoneField.digitsOf(newValue.text);
    var before = PhoneField.digitsOf(
      newValue.text.substring(
        0,
        newValue.selection.end.clamp(0, newValue.text.length),
      ),
    ).length;
    void drop(int count) {
      digits = digits.substring(count);
      before = (before - count).clamp(0, digits.length);
    }

    if (newValue.text.trimLeft().startsWith('+')) {
      if (digits.startsWith('91') && digits.length > 2) {
        drop(2);
      } else {
        // Part of the way through typing a country code.
        return digits.length > 12 ? oldValue : _at('+$digits', before + 1);
      }
    }
    // Test numbers start 00; no real one starts with a zero.
    if (RegExp('^0[6-9]').hasMatch(digits)) drop(1);
    // Ten digits may start 91; only a twelfth shows it was the country code.
    if (digits.length == 12 && digits.startsWith('91')) drop(2);
    final tooMany =
        digits.length > 10 &&
        !(digits.length == 11 && digits.startsWith('91'));
    if (tooMany) return oldValue;
    return _at(
      digits.length > 5
          ? '${digits.substring(0, 5)} ${digits.substring(5)}'
          : digits,
      before > 5 ? before + 1 : before,
    );
  }

  static TextEditingValue _at(String text, int offset) => TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: offset.clamp(0, text.length)),
  );
}

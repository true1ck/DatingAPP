import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/type.dart';

/// A one-time code drawn as cells but typed into one real field, so that SMS
/// autofill, paste and screen readers work.
class CodeField extends StatefulWidget {
  const new({
    required this.controller,
    required this.label,
    this.length = 6,
    this.onChanged,
    this.onCompleted,
    this.errorText,
    this.enabled = true,
    this.autofocus = false,
    super.key,
  });

  final TextEditingController controller;

  /// For example "Code sent by SMS".
  final String label;
  final int length;
  final ValueChanged<String>? onChanged;

  /// Called once all cells are filled.
  final ValueChanged<String>? onCompleted;
  final String? errorText;
  final bool enabled;
  final bool autofocus;

  @override
  State<CodeField> createState() => _CodeFieldState();
}

class _CodeFieldState extends State<CodeField> {
  final FocusNode _focus = FocusNode();
  String _last = '';

  @override
  void initState() {
    super.initState();
    _last = widget.controller.text;
    _focus.addListener(_refresh);
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(CodeField old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
      _last = widget.controller.text;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _focus.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  void _changed() {
    final text = widget.controller.text;
    if (text == _last) return;
    _last = text;
    setState(() {});
    widget.onChanged?.call(text);
    if (text.length == widget.length) widget.onCompleted?.call(text);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    final error = widget.errorText;
    final text = widget.controller.text;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final digit = MilaType.inputLarge.copyWith(
      fontSize: 30,
      height: 1.2,
      color: colors.ink,
    );

    final cells = ExcludeSemantics(
      child: Row(
        children: [
          for (var i = 0; i < widget.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 56),
                alignment: Alignment.bottomCenter,
                padding: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: _line(
                      context,
                      active:
                          _focus.hasFocus &&
                          i == text.length.clamp(0, widget.length - 1),
                    ),
                  ),
                ),
                child: Text(
                  i < text.length ? text[i] : '',
                  textScaler: scaler,
                  style: digit,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(
            widget.label,
            style: type.label.copyWith(color: colors.ink2),
          ),
        ),
        const SizedBox(height: 12),
        Stack(
          children: [
            cells,
            // The real field lies over the cells with invisible text.
            Positioned.fill(
              child: Semantics(
                label: widget.label,
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focus,
                  enabled: widget.enabled,
                  autofocus: widget.autofocus,
                  // In a browser only a telephone field asks for the number
                  // pad: one that grows to fill its box is a `textarea`, and a
                  // number one is plain text there.
                  keyboardType: kIsWeb
                      ? TextInputType.phone
                      : TextInputType.number,
                  textInputAction: TextInputAction.done,
                  autofillHints: widget.enabled
                      ? const [AutofillHints.oneTimeCode]
                      : null,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(widget.length),
                  ],
                  showCursor: false,
                  style: digit.copyWith(color: colors.ink.withAlpha(0)),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(
                error,
                style: type.small.copyWith(color: colors.danger),
              ),
            ),
          ),
      ],
    );
  }

  BorderSide _line(BuildContext context, {required bool active}) {
    final colors = context.colors;
    if (widget.errorText != null) {
      return BorderSide(color: colors.danger, width: active ? 2 : 1);
    }
    return active
        ? BorderSide(color: colors.ink, width: 2)
        : BorderSide(color: colors.fieldLine);
  }
}

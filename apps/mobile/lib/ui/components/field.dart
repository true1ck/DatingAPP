import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/components/counter_text.dart';
import 'package:mila/ui/tokens/context.dart';

/// Text written on the page: an underline, not a box, with the error beneath.
class MilaField extends StatefulWidget {
  const new({
    this.controller,
    this.focusNode,
    this.label,
    this.hintText,
    this.errorText,
    this.helperText,
    this.maxLength,
    this.counterLabel,
    this.minLines = 1,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.sentences,
    this.onChanged,
    this.onSubmitted,
    this.autofillHints,
    this.inputFormatters,
    this.prefixIcon,
    this.enabled = true,
    this.autofocus = false,
    super.key,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;

  /// Small grey words above the field.
  final String? label;
  final String? hintText;
  final String? errorText;

  /// A quiet note under the field, beside the counter.
  final String? helperText;

  /// Shows a counter. Typing is not cut off, so pasted text is not lost.
  final int? maxLength;

  /// Spoken form of the counter, given the count.
  final String Function(int count, int max)? counterLabel;
  final int minLines;

  /// Null grows without limit.
  final int? maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Iterable<String>? autofillHints;
  final List<TextInputFormatter>? inputFormatters;
  final Widget? prefixIcon;
  final bool enabled;
  final bool autofocus;

  @override
  State<MilaField> createState() => _MilaFieldState();
}

class _MilaFieldState extends State<MilaField> {
  TextEditingController? _own;

  TextEditingController get _controller =>
      widget.controller ?? (_own ??= TextEditingController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final type = context.type;
    final error = widget.errorText;
    final helper = widget.helperText;
    final max = widget.maxLength;
    final multiline = widget.maxLines != 1;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.label case final text?)
          ExcludeSemantics(
            child: Text(text, style: type.label.copyWith(color: colors.ink2)),
          ),
        ListenableBuilder(
          listenable: _controller,
          // The hint names a field with no label only while it is empty; once
          // there is text it has to be said here or the field has no name.
          builder: (context, field) => Semantics(
            label:
                widget.label ??
                (_controller.text.isEmpty ? null : widget.hintText),
            child: field,
          ),
          child: TextField(
            controller: _controller,
            focusNode: widget.focusNode,
            enabled: widget.enabled,
            autofocus: widget.autofocus,
            minLines: widget.minLines,
            maxLines: widget.maxLines,
            keyboardType:
                widget.keyboardType ??
                (multiline ? TextInputType.multiline : null),
            textInputAction: widget.textInputAction,
            textCapitalization: widget.textCapitalization,
            autofillHints: widget.enabled ? widget.autofillHints : null,
            inputFormatters: widget.inputFormatters,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            style: type.input.copyWith(color: colors.ink),
            decoration: InputDecoration(
              hintText: widget.hintText,
              hintMaxLines: 4,
              prefixIcon: widget.prefixIcon == null
                  ? null
                  : Padding(
                      padding: const EdgeInsetsDirectional.only(end: 10),
                      child: widget.prefixIcon,
                    ),
              prefixIconConstraints: const BoxConstraints(),
              // Draws the line red without repeating the words.
              error: error == null ? null : const SizedBox.shrink(),
            ),
          ),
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
        if (helper != null || max != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: helper == null
                      ? const SizedBox.shrink()
                      : Text(
                          helper,
                          style: type.label.copyWith(
                            color: colors.ink2,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                ),
                if (max != null) ...[
                  const SizedBox(width: 12),
                  ValueListenableBuilder(
                    valueListenable: _controller,
                    builder: (context, value, _) {
                      final count = value.text.characters.length;
                      return CounterText(
                        count: count,
                        max: max,
                        semanticLabel: widget.counterLabel?.call(count, max),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// Writing a message. On a keyboard, Enter sends and Shift+Enter breaks the
/// line; on a touch keyboard the send button sends.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show IconButton;
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

const chatMaxLength = 1000;

class Composer extends StatefulWidget {
  const new({required this.onSend, super.key});

  final ValueChanged<String> onSend;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _canSend {
    final length = _text.text.trim().length;
    return length > 0 && length <= chatMaxLength;
  }

  void _send() {
    if (!_canSend) return;
    widget.onSend(_text.text);
    _text.clear();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final enter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    // Enter also finishes a word being composed; that one is not ours.
    final composing = _text.value.composing;
    if (!enter ||
        HardwareKeyboard.instance.isShiftPressed ||
        (composing.isValid && !composing.isCollapsed)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) _send();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final length = _text.text.trim().length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Send belongs to the field: without this, a browser counts it as a
        // tap elsewhere and puts the keyboard away after every message.
        TextFieldTapRegion(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Focus(
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: _onKey,
                  child: MilaField(
                    controller: _text,
                    hintText: l10n.chatHint,
                    maxLines: 4,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: l10n.chatSend,
                onPressed: _canSend ? _send : null,
                style: IconButton.styleFrom(
                  backgroundColor: colors.ink,
                  disabledBackgroundColor: colors.soft,
                  minimumSize: const Size.square(MilaSizes.touch),
                ),
                icon: MilaIcon(
                  MilaIcons.arrowUp,
                  size: 22,
                  color: _canSend ? colors.paper : colors.ink2,
                ),
              ),
            ],
          ),
        ),
        // Only near the limit; pasted text is never cut off.
        if (length > chatMaxLength - 100)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Semantics(
              liveRegion: length > chatMaxLength,
              child: Text(
                l10n.chatCount(length, chatMaxLength),
                textAlign: TextAlign.end,
                style: context.type.small.copyWith(
                  color: length > chatMaxLength ? colors.danger : colors.ink2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

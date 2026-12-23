import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:mila/ui/components/button.dart';
import 'package:mila/ui/components/check_row.dart';
import 'package:mila/ui/components/field.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/radio_row.dart';
import 'package:mila/ui/components/sheet.dart';
import 'package:mila/ui/tokens/context.dart';

@immutable
class PickerOption {
  const new({required this.value, required this.label, this.subtitle});

  final String value;
  final String label;
  final String? subtitle;
}

/// A searchable list, for areas and languages. Choosing one closes a single
/// choice at once; several are confirmed with the button.
class PickerSheet extends StatefulWidget {
  const new({
    required this.title,
    required this.options,
    required this.selected,
    required this.onDone,
    required this.searchLabel,
    required this.emptyLabel,
    this.multiple = false,
    this.doneLabel,
    super.key,
  }) : assert(!multiple || doneLabel != null, 'Name the done button');

  final String title;
  final List<PickerOption> options;
  final Set<String> selected;
  final ValueChanged<Set<String>> onDone;
  final String searchLabel;

  /// Shown when nothing matches the search.
  final String emptyLabel;
  final bool multiple;
  final String? doneLabel;

  @override
  State<PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<PickerSheet> {
  late final Set<String> _chosen = {...widget.selected};
  String _query = '';

  void _toggle(String value) {
    if (!widget.multiple) {
      widget.onDone({value});
      return;
    }
    setState(() {
      if (!_chosen.remove(value)) _chosen.add(value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final shown = [
      for (final option in widget.options)
        if (option.label.toLowerCase().contains(query)) option,
    ];
    return MilaSheet(
      title: widget.title,
      scrollable: false,
      primaryAction: widget.multiple
          ? MilaButton(
              label: widget.doneLabel!,
              onPressed: () => widget.onDone({..._chosen}),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MilaField(
            hintText: widget.searchLabel,
            textInputAction: TextInputAction.search,
            prefixIcon: MilaIcon(
              MilaIcons.search,
              size: 20,
              color: context.colors.ink2,
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          Flexible(
            child: SizedBox(
              height: 420,
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        widget.emptyLabel,
                        style: context.type.body.copyWith(
                          color: context.colors.ink2,
                        ),
                      ),
                    )
                  : ListView.builder(
                      primary: false,
                      padding: EdgeInsets.zero,
                      itemCount: shown.length,
                      itemBuilder: (context, index) {
                        final option = shown[index];
                        final chosen = _chosen.contains(option.value);
                        return widget.multiple
                            ? CheckRow(
                                key: ValueKey(option.value),
                                title: option.label,
                                subtitle: option.subtitle,
                                checked: chosen,
                                divider: true,
                                onChanged: (_) => _toggle(option.value),
                              )
                            : RadioRow(
                                key: ValueKey(option.value),
                                title: option.label,
                                subtitle: option.subtitle,
                                selected: chosen,
                                onTap: () => _toggle(option.value),
                              );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/core/config.dart';
import 'package:mila/core/error_text.dart';
import 'package:mila/core/errors.dart';
import 'package:mila/data/providers.dart';
import 'package:mila/features/basics/application/basics.dart';
import 'package:mila/features/basics/presentation/basics_frame.dart';
import 'package:mila/l10n/app_localizations.dart';
import 'package:mila/ui/mila_ui.dart';

/// City, once, and the area within it.
class AreaStep extends ConsumerStatefulWidget {
  const new({required this.profile, required this.editing, super.key});

  final OwnProfile profile;
  final bool editing;

  @override
  ConsumerState<AreaStep> createState() => _AreaStepState();
}

class _AreaStepState extends ConsumerState<AreaStep> {
  late String? _city = widget.profile.cityCode;
  late String? _area = widget.profile.areaId;
  bool _busy = false;
  Object? _error;

  bool get _citySet => widget.profile.cityCode != null;

  Future<void> _save(String cityName) async {
    final city = _city;
    final area = _area;
    if (city == null || area == null || _busy) return;
    final l10n = AppLocalizations.of(context);
    if (!_citySet) {
      final sure = await confirmForever(
        context,
        title: l10n.basicsConfirmCity(cityName),
        body: l10n.basicsConfirmCityBody,
      );
      if (!sure || !mounted) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final changes = ProfileChanges()..areaId(area);
    if (!_citySet) changes.cityCode(city);
    try {
      await saveBasics(ref, changes);
      if (mounted) leaveStep(context, step: 3, editing: widget.editing);
    } on AppError catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick(List<Area> areas) async {
    final l10n = AppLocalizations.of(context);
    await showMilaSheet<void>(
      context,
      closeLabel: l10n.coreClose,
      builder: (context) => PickerSheet(
        title: l10n.basicsArea,
        searchLabel: l10n.basicsSearch,
        emptyLabel: l10n.basicsNoMatch,
        options: [
          for (final area in areas)
            PickerOption(value: area.id, label: area.name),
        ],
        selected: {?_area},
        onDone: (chosen) {
          Navigator.of(context).pop();
          if (mounted) {
            setState(() {
              _area = chosen.firstOrNull;
              _error = null;
            });
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.colors;
    final type = context.type;
    final cities = ref.watch(citiesProvider);
    final city = _city;
    final cityName =
        [
          for (final known in cities.value ?? const <City>[])
            if (known.code == city) known.name,
        ].firstOrNull ??
        city ??
        '';
    final areas = city == null ? null : ref.watch(areasProvider(city));
    final areaName = [
      for (final area in areas?.value ?? const <Area>[])
        if (area.id == _area) area.name,
    ].firstOrNull;

    final List<Widget> cityPart;
    if (_citySet) {
      cityPart = [
        MilaRow(
          kicker: l10n.basicsCity,
          title: cityName,
          subtitle: l10n.basicsCityLocked,
        ),
      ];
    } else if (cities.value case final known?) {
      cityPart = [
        Text(l10n.basicsCity, style: type.label.copyWith(color: colors.ink2)),
        for (final option in known)
          RadioRow(
            title: option.name,
            selected: option.code == city,
            onTap: () => setState(() {
              if (_city != option.code) _area = null;
              _city = option.code;
            }),
          ),
        const SizedBox(height: 12),
      ];
    } else {
      cityPart = [
        if (cities.hasError)
          ErrorBlock(
            message: errorText(cities.error!, l10n),
            retryLabel: l10n.coreRetry,
            onRetry: () => ref.invalidate(citiesProvider),
          )
        else
          SkeletonRows(semanticLabel: l10n.basicsLoading, count: 2),
      ];
    }

    return BasicsFrame(
      step: 3,
      editing: widget.editing,
      title: l10n.basicsAreaTitle,
      subtitle: l10n.basicsAreaHelp,
      primaryLabel: widget.editing ? l10n.basicsSave : l10n.basicsNext,
      onPrimary: city == null || _area == null
          ? null
          : () => unawaited(_save(cityName)),
      busy: _busy,
      error: _error,
      children: [
        ...cityPart,
        if (areas != null)
          if (areas.value case final list?)
            if (list.isEmpty)
              EmptyBlock(
                title: l10n.basicsNoAreasTitle,
                message: l10n.basicsNoAreas(cityName),
                actionLabel: l10n.coreRetry,
                onAction: () => ref.invalidate(areasProvider(city!)),
              )
            else
              MilaRow(
                kicker: l10n.basicsArea,
                title: areaName ?? l10n.basicsChoose,
                onTap: () => unawaited(_pick(list)),
              )
          else if (areas.hasError)
            ErrorBlock(
              message: errorText(areas.error!, l10n),
              retryLabel: l10n.coreRetry,
              onRetry: () => ref.invalidate(areasProvider(city!)),
            )
          else
            SkeletonRows(semanticLabel: l10n.basicsLoading, count: 1),
      ],
    );
  }
}

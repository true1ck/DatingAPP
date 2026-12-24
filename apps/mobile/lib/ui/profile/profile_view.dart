import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/components/collapsing_header.dart';
import 'package:mila/ui/components/facts_line.dart';
import 'package:mila/ui/components/full_bleed_photo.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/locked_photo.dart';
import 'package:mila/ui/components/prompt_block.dart';
import 'package:mila/ui/components/verified_tick.dart';
import 'package:mila/ui/components/whole_words.dart';
import 'package:mila/ui/components/why_you_two.dart';
import 'package:mila/ui/components/yes_to_link.dart';
import 'package:mila/ui/profile/profile_view_model.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/palette.g.dart';

/// A whole profile as others see it: the hero photo with the name, the facts,
/// why you two, then prompts and photos in turn.
///
/// Upright it is one column. In landscape or unfolded the hero stands on the
/// left and the rest scrolls on the right; on a table-top fold the hero is
/// above. It must fill the window.
class ProfileView extends StatefulWidget {
  const new({
    required this.data,
    this.onYes,
    this.yesLabel,
    this.whyLabel,
    this.footer,
    this.onBack,
    this.backLabel,
    this.onMore,
    this.moreLabel,
    this.onReport,
    this.reportLabel,
    this.controller,
    super.key,
  }) : assert(onYes == null || yesLabel != null, 'Name the yes links'),
       assert(onBack == null || backLabel != null, 'Name the back button'),
       assert(onMore == null || moreLabel != null, 'Name the more button'),
       assert(onReport == null || reportLabel != null, 'Name the report link');

  final ProfileViewData data;

  /// Null hides every "Yes to this", as in the member's own preview.
  final ValueChanged<ProfileViewItem>? onYes;

  /// "Yes to this".
  final String? yesLabel;

  /// "Why you two".
  final String? whyLabel;

  /// Stays at the bottom, usually a `ProfileActionBar`.
  final Widget? footer;
  final VoidCallback? onBack;
  final String? backLabel;

  /// Report or block, at the top of the photo.
  final VoidCallback? onMore;
  final String? moreLabel;
  final VoidCallback? onReport;

  /// "Report or block Aarav".
  final String? reportLabel;

  /// Of the scrolling column.
  final ScrollController? controller;

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  /// How far down the screen the eye is taken to be, as a share of it.
  static const double _readingLine = 0.3;

  final GlobalKey _scroller = GlobalKey(debugLabel: 'profile column');
  final Map<String, GlobalKey> _blocks = {};
  final List<String> _order = [];
  ScrollController? _own;

  /// What is on the reading line; null at the top.
  ({String block, double fraction})? _anchor;
  Object? _arrangement;
  bool _restoring = false;

  ProfileViewData get data => widget.data;

  ScrollController get _scroll =>
      widget.controller ?? (_own ??= ScrollController());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  RenderBox? _boxOf(String block) {
    final box = _blocks[block]?.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box : null;
  }

  double _topOf(RenderBox box) =>
      RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;

  bool _remember(ScrollNotification notification) {
    if (_restoring || notification.depth != 0 || !_scroll.hasClients) {
      return false;
    }
    final position = _scroll.position;
    if (position.pixels <= 0) {
      _anchor = null;
      return false;
    }
    final line = position.pixels + position.viewportDimension * _readingLine;
    ({String block, double fraction})? found;
    for (final block in _order) {
      final box = _boxOf(block);
      if (box == null || box.size.height == 0) continue;
      final top = _topOf(box);
      if (top > line) break;
      found = (block: block, fraction: (line - top) / box.size.height);
    }
    _anchor = found;
    return false;
  }

  /// When the window changes, the words reflow and the hero moves into or out
  /// of the column; what was being read stays on the reading line.
  void _keepPlace(Object arrangement) {
    final changed = _arrangement != null && _arrangement != arrangement;
    _arrangement = arrangement;
    final anchor = _anchor;
    if (!changed || anchor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final box = _boxOf(anchor.block);
      // The hero has left the column when there is no box for it.
      final target = box == null
          ? 0.0
          : _topOf(box) +
                anchor.fraction * box.size.height -
                position.viewportDimension * _readingLine;
      _restoring = true;
      _scroll.jumpTo(target.clamp(0, position.maxScrollExtent));
      _restoring = false;
    });
  }

  /// A part of the column that the reader's place can be kept by.
  Widget _block(String id, Widget child) {
    _order.add(id);
    return KeyedSubtree(
      key: _blocks.putIfAbsent(id, () => GlobalKey(debugLabel: id)),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final window = MilaWindow.of(context);
    _keepPlace((window.size, window.tabletop, window.sideBySide));
    return AnnotatedRegion(
      value: milaOverlayStyle(colors),
      // A surface of its own: in two panes the photo has no scaffold under it.
      child: Material(
        color: colors.paper,
        child: window.tabletop
            ? _tabletop(context, window)
            : window.sideBySide
            ? _sideBySide(context, window)
            : _column(context, window),
      ),
    );
  }

  Widget _column(BuildContext context, MilaWindow window) {
    final size = window.size;
    final heroHeight = math.min(size.width / 0.7, size.height * 0.7);
    return CollapsingHeader(
      pictureExtent: () => heroHeight,
      title: data.name,
      onBack: widget.onBack,
      backLabel: widget.backLabel,
      trailing: widget.onMore == null ? null : _more(context.colors.ink),
      child: _detail(
        hero: SizedBox(height: heroHeight, child: _hero(context)),
        // The status bar is over the photo at first, then over the bar.
        topInset: false,
      ),
    );
  }

  Widget _sideBySide(BuildContext context, MilaWindow window) {
    final left = window.leftExtent;
    final gap = window.gapExtent;
    final size = window.size;
    return Row(
      children: [
        SizedBox(
          width: left,
          child: MilaSubWindow(
            rect: Rect.fromLTWH(0, 0, left, size.height),
            // Its right edge is the middle of the screen: no control may sit
            // near it, where an unreported fold could be.
            child: Builder(builder: (context) => _hero(context, endInset: 24)),
          ),
        ),
        if (gap > 0) SizedBox(width: gap),
        Expanded(
          child: MilaSubWindow(
            rect: Rect.fromLTRB(left + gap, 0, size.width, size.height),
            child: _detail(topInset: true),
          ),
        ),
      ],
    );
  }

  Widget _tabletop(BuildContext context, MilaWindow window) {
    final hinge = window.hinge!.bounds;
    final size = window.size;
    return Column(
      children: [
        SizedBox(
          height: hinge.top,
          child: MilaSubWindow(
            rect: Rect.fromLTWH(0, 0, size.width, hinge.top),
            child: Builder(builder: _hero),
          ),
        ),
        SizedBox(height: hinge.height),
        Expanded(
          child: MilaSubWindow(
            rect: Rect.fromLTRB(0, hinge.bottom, size.width, size.height),
            child: _detail(topInset: true),
          ),
        ),
      ],
    );
  }

  /// The scrolling column with the pinned footer.
  Widget _detail({required bool topInset, Widget? hero}) => Scaffold(
    extendBody: true,
    resizeToAvoidBottomInset: false,
    bottomNavigationBar: widget.footer,
    body: Builder(
      builder: (context) {
        final padding = MediaQuery.paddingOf(context);
        final colors = context.colors;
        final side = context.screenPadding;
        final yes = widget.onYes;
        Widget narrow(Widget child) => ContentColumn(child: child);
        _order.clear();
        // Built whole, so that any part of it can be found again.
        final list = NotificationListener<ScrollNotification>(
          onNotification: _remember,
          child: SingleChildScrollView(
            key: _scroller,
            controller: _scroll,
            padding: EdgeInsets.only(
              top: topInset ? padding.top : 0,
              bottom: padding.bottom + 8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hero != null) _block('hero', hero),
                if (data.notice case final text?)
                  _block('notice', narrow(_Notice(text: text))),
                if (data.facts.isNotEmpty)
                  _block(
                    'facts',
                    narrow(
                      Padding(
                        padding: EdgeInsets.fromLTRB(side, 20, side, 20),
                        child: FactsLine(facts: data.facts),
                      ),
                    ),
                  ),
                if (data.why case final why?)
                  _block(
                    'why',
                    narrow(WhyYouTwo(label: widget.whyLabel ?? '', text: why)),
                  ),
                for (final item in data.items)
                  _block(
                    'item ${item.id}',
                    narrow(switch (item) {
                      ProfileViewPrompt() => PromptBlock(
                        question: item.question,
                        answer: item.answer,
                        yesLabel: widget.yesLabel,
                        onYes: yes == null ? null : () => yes(item),
                      ),
                      ProfileViewPhoto() => _photo(item),
                    }),
                  ),
                if (widget.onReport case final report?)
                  _block(
                    'report',
                    narrow(
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: side,
                          vertical: 10,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: TextButton(
                            onPressed: report,
                            style: ButtonStyle(
                              padding: const WidgetStatePropertyAll(
                                EdgeInsets.symmetric(vertical: 10),
                              ),
                              foregroundColor: WidgetStatePropertyAll(
                                colors.ink2,
                              ),
                              textStyle: WidgetStatePropertyAll(
                                context.type.button.copyWith(
                                  decoration: TextDecoration.underline,
                                  decorationColor: colors.ink2,
                                ),
                              ),
                            ),
                            child: Text(widget.reportLabel!),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
        if (!topInset || padding.top == 0) return list;
        // The column scrolls under the status bar; keep that legible.
        return Stack(
          fit: StackFit.expand,
          children: [
            list,
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: padding.top,
              child: ColoredBox(color: colors.paper),
            ),
          ],
        );
      },
    ),
  );

  Widget _more(Color color) => IconButton(
    onPressed: widget.onMore,
    tooltip: widget.moreLabel,
    icon: MilaIcon(MilaIcons.more, size: 26, color: color),
  );

  Widget _photo(ProfileViewPhoto photo) {
    final locked = photo.lockedMessage;
    if (locked != null) {
      return LockedPhoto(initial: data.name, message: locked);
    }
    final yes = widget.onYes;
    final yesLabel = widget.yesLabel;
    return AspectRatio(
      aspectRatio: 4 / 5,
      child: FullBleedPhoto(
        image: photo.image,
        semanticLabel: photo.semanticLabel,
        initial: data.name,
        retryLabel: photo.retryLabel,
        child: yes == null
            ? null
            : Align(
                alignment: AlignmentDirectional.bottomEnd,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: YesToThisLink(
                    label: yesLabel!,
                    onPhoto: true,
                    onPressed: () => yes(photo),
                    semanticLabel: '$yesLabel, ${photo.semanticLabel}',
                  ),
                ),
              ),
      ),
    );
  }

  Widget _hero(BuildContext context, {double? endInset}) {
    const white = MilaPalette.photo;
    final side = context.screenPadding;
    final type = context.type;
    final hero = data.hero;
    final overlay = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          children: [
            Positioned(
              left: side,
              right: side,
              bottom: 22,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(0, constraints.maxHeight - 90),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.bottomStart,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.max(0, constraints.maxWidth - 2 * side),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          header: true,
                          child: WholeWords(
                            data.name,
                            style: type.displayXL.copyWith(color: white.ink),
                            builder: (style) => Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(text: data.name),
                                  if (data.age case final age?)
                                    TextSpan(
                                      text: '\u2009 $age',
                                      style: type.age.copyWith(
                                        color: white.ink,
                                      ),
                                    ),
                                  if (data.verifiedLabel case final label?) ...[
                                    const TextSpan(text: '\u00A0\u00A0'),
                                    WidgetSpan(
                                      alignment: PlaceholderAlignment.middle,
                                      child: Theme(
                                        data: photoTheme(),
                                        child: VerifiedTick(
                                          semanticLabel: label,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              style: style,
                            ),
                          ),
                        ),
                        if (data.subtitle case final text?)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              text,
                              style: type.body.copyWith(
                                fontSize: 14,
                                color: white.ink.withValues(alpha: 0.86),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: side - 14,
              right: endInset ?? side - 14,
              top: 0,
              child: SafeArea(
                bottom: false,
                child: Row(
                  children: [
                    if (widget.onBack != null)
                      IconButton(
                        onPressed: widget.onBack,
                        tooltip: widget.backLabel,
                        icon: MilaIcon(
                          MilaIcons.back,
                          size: 24,
                          color: white.ink,
                        ),
                      ),
                    const Spacer(),
                    if (widget.onMore != null) _more(white.ink),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (hero.lockedMessage case final locked?) {
      // A private hero: the tile, with the name still on a dark foot.
      return AnnotatedRegion(
        value: milaOverlayStyle(white),
        child: ColoredBox(
          color: white.soft,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Theme(
                data: photoTheme(),
                child: Center(
                  child: LockedPhoto(initial: data.name, message: locked),
                ),
              ),
              overlay,
            ],
          ),
        ),
      );
    }
    return FullBleedPhoto(
      image: hero.image,
      scrim: true,
      topScrim: true,
      scrimFraction: 0.5,
      semanticLabel: hero.semanticLabel,
      initial: data.name,
      retryLabel: hero.retryLabel,
      child: overlay,
    );
  }
}

class _Notice extends StatelessWidget {
  const new({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final side = context.screenPadding;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.hairline)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: side, vertical: 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 8,
              height: 8,
              margin: const EdgeInsets.only(top: 6),
              decoration: BoxDecoration(
                color: colors.accent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: context.type.bodyStrong.copyWith(color: colors.ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/adaptive/photo_layout.dart';
import 'package:mila/ui/components/button.dart';
import 'package:mila/ui/components/full_bleed_photo.dart';
import 'package:mila/ui/components/icons.dart';
import 'package:mila/ui/components/verified_tick.dart';
import 'package:mila/ui/components/whole_words.dart';
import 'package:mila/ui/theme.dart';
import 'package:mila/ui/tokens/context.dart';
import 'package:mila/ui/tokens/motion.dart';
import 'package:mila/ui/tokens/palette.g.dart';
import 'package:mila/ui/tokens/shape.dart';

/// One introduction as the story screen shows it.
@immutable
class IntroCard {
  const new({
    required this.name,
    required this.image,
    required this.imageLabel,
    required this.profileLabel,
    this.age,
    this.verifiedLabel,
    this.details,
    this.why,
    this.counter,
    this.deadline,
    this.status,
    this.canPass = true,
    this.retryLabel,
  });

  final String name;
  final int? age;
  final ImageProvider? image;

  /// For example "Photo 1 of 5 of Aarav".
  final String imageLabel;

  /// "Verified"; null shows no tick.
  final String? verifiedLabel;

  /// Job, area and travel time in one line.
  final String? details;

  /// Why the two were introduced.
  final String? why;

  /// "Introduction 1 of 2".
  final String? counter;

  /// "Answer by Sat 8 PM".
  final String? deadline;

  /// Where things stand after an answer; shown in place of Pass.
  final String? status;
  final bool canPass;

  /// "See Aarav's profile".
  final String profileLabel;
  final String? retryLabel;
}

/// This week's introductions, one to a screen: the photo, ticks for how many
/// there are, the name in serif and why you two. Swipe between them.
class IntroStory extends StatefulWidget {
  const new({
    required this.intros,
    required this.passLabel,
    required this.onSeeProfile,
    this.index = 0,
    this.onIndexChanged,
    this.onPass,
    this.moreLabel,
    this.onMore,
    super.key,
  }) : assert(onMore == null || moreLabel != null, 'The button needs a label');

  final List<IntroCard> intros;

  /// The introduction shown.
  final int index;
  final ValueChanged<int>? onIndexChanged;
  final String passLabel;
  final ValueChanged<int>? onPass;
  final ValueChanged<int> onSeeProfile;

  /// Report or block this person; null shows no button.
  final ValueChanged<int>? onMore;
  final String? moreLabel;

  @override
  State<IntroStory> createState() => _IntroStoryState();
}

class _IntroStoryState extends State<IntroStory> {
  late final PageController _pages = PageController(initialPage: widget.index);
  late int _index = widget.index;

  @override
  void didUpdateWidget(IntroStory old) {
    super.didUpdateWidget(old);
    if (widget.index != _index && _pages.hasClients) {
      _show(widget.index);
    }
  }

  void _show(int index) {
    _index = index;
    if (MilaMotion.reduced(context)) {
      _pages.jumpToPage(index);
    } else {
      _pages.animateToPage(
        index,
        duration: MilaMotion.sheet,
        curve: MilaMotion.curve,
      );
    }
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Theme(
    data: photoTheme(),
    child: AnnotatedRegion(
      value: milaOverlayStyle(MilaPalette.photo),
      child: ColoredBox(
        color: MilaPalette.photo.paper,
        child: PageView.builder(
          controller: _pages,
          itemCount: widget.intros.length,
          onPageChanged: (index) {
            _index = index;
            widget.onIndexChanged?.call(index);
          },
          itemBuilder: _page,
        ),
      ),
    ),
  );

  Widget _page(BuildContext context, int index) {
    final intro = widget.intros[index];
    return AdaptivePhotoLayout(
      media: FullBleedPhoto(
        image: intro.image,
        topScrim: true,
        semanticLabel: intro.imageLabel,
        initial: intro.name,
        retryLabel: intro.retryLabel,
      ),
      header: _header(intro, index),
      headerPadding: 16,
      content: _words(context, intro, index),
    );
  }

  Widget _header(IntroCard intro, int index) {
    final count = widget.intros.length;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Builder(
        builder: (context) {
          final white = MilaPalette.photo.ink;
          final style = context.type.label.copyWith(
            color: white,
            fontWeight: FontWeight.w400,
          );
          return Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (count > 1)
                  Row(
                    children: [
                      for (var i = 0; i < count; i++) ...[
                        if (i > 0) const SizedBox(width: 4),
                        Expanded(
                          child: Container(
                            height: MilaSizes.tick,
                            decoration: BoxDecoration(
                              color: white.withValues(
                                alpha: i == index ? 1 : 0.35,
                              ),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 16,
                    runSpacing: 2,
                    children: [
                      if (intro.counter case final text?)
                        Text(text, style: style),
                      if (intro.deadline case final text?)
                        Text(text, style: style),
                    ],
                  ),
                ),
                if (widget.onMore case final more?)
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: IconButton(
                      onPressed: () => more(index),
                      tooltip: widget.moreLabel,
                      icon: MilaIcon(MilaIcons.more, size: 26, color: white),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _words(BuildContext context, IntroCard intro, int index) {
    // This widget sits above the photo theme's builder.
    const photo = MilaPalette.photo;
    final type = context.type;
    final pass = widget.onPass;
    final stacked = MediaQuery.textScalerOf(context).scale(10) > 13;

    final profile = MilaButton(
      label: intro.profileLabel,
      variant: MilaButtonVariant.white,
      onPressed: () => widget.onSeeProfile(index),
    );
    final passButton = pass != null && intro.canPass && intro.status == null
        ? MilaButton(
            label: widget.passLabel,
            variant: MilaButtonVariant.outlineOnDark,
            onPressed: () => pass(index),
          )
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Words on the photo grow less, so the face stays visible.
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: WholeWords(
                  intro.name,
                  style: type.displayXL.copyWith(color: photo.ink),
                  builder: (style) => Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: intro.name),
                        if (intro.age case final age?)
                          TextSpan(
                            text: '\u2009 $age',
                            style: type.age.copyWith(color: photo.ink),
                          ),
                        if (intro.verifiedLabel case final label?) ...[
                          const TextSpan(text: '\u00A0\u00A0'),
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: VerifiedTick(semanticLabel: label),
                          ),
                        ],
                      ],
                    ),
                    style: style,
                  ),
                ),
              ),
              if (intro.details case final text?)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    text,
                    style: type.body.copyWith(
                      color: photo.ink.withValues(alpha: 0.86),
                      fontSize: 14,
                    ),
                  ),
                ),
              if (intro.why case final text?)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Text(
                    '\u201C$text\u201D',
                    style: type.whyYouTwo.copyWith(
                      color: photo.ink,
                      fontSize: 23,
                      height: 1.26,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (intro.status case final text?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(text, style: type.body.copyWith(color: photo.ink)),
          ),
        if (passButton == null)
          profile
        else if (stacked) ...[
          profile,
          const SizedBox(height: 10),
          passButton,
        ] else
          // By the room here, which may be one pane of two.
          LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                SizedBox(
                  width: constraints.maxWidth < 300 ? 96 : 120,
                  child: passButton,
                ),
                const SizedBox(width: 10),
                Expanded(child: profile),
              ],
            ),
          ),
      ],
    );
  }
}

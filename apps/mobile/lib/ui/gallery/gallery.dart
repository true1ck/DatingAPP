import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/gallery/painted_picture.dart';
import 'package:mila/ui/mila_ui.dart';

/// Every component on one scrolling page, with switches for theme and text
/// size, and the full-screen pieces behind buttons. For the `/gallery` route of
/// development builds; its words are placeholders, not product copy.
class MilaGallery extends StatefulWidget {
  const new({super.key});

  @override
  State<MilaGallery> createState() => _MilaGalleryState();
}

class _MilaGalleryState extends State<MilaGallery> {
  static const _scales = [1.0, 1.3, 2.0];

  int _theme = 0;
  int _scale = 0;

  ThemeData get _data => switch (_theme) {
    1 => milaTheme(Brightness.dark),
    2 => photoTheme(),
    _ => milaTheme(Brightness.light),
  };

  /// Puts [child] under the chosen theme and text size.
  Widget _framed(Widget child) => Theme(
    data: _data,
    child: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(_scales[_scale])),
        child: child,
      ),
    ),
  );

  void _open(WidgetBuilder screen) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => _framed(Builder(builder: screen)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _framed(
    Builder(
      builder: (context) => MilaScaffold(
        onBack: Navigator.of(context).canPop()
            ? () => Navigator.of(context).pop()
            : null,
        backLabel: 'Back',
        stepLabel: 'Gallery',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MilaHeading(title: 'Components', large: true),
            const SizedBox(height: 12),
            TextOptions(
              options: const ['Light', 'Dark', 'Photo'],
              selected: _theme,
              onSelected: (i) => setState(() => _theme = i),
            ),
            TextOptions(
              options: const ['Text 1.0', 'Text 1.3', 'Text 2.0'],
              selected: _scale,
              onSelected: (i) => setState(() => _scale = i),
            ),
            GallerySections(onOpen: _open),
          ],
        ),
      ),
    ),
  );
}

/// The catalogue itself, also used for screenshots.
class GallerySections extends StatefulWidget {
  const new({required this.onOpen, super.key});

  /// Opens a full-screen example.
  final void Function(WidgetBuilder screen) onOpen;

  @override
  State<GallerySections> createState() => _GallerySectionsState();
}

class _GallerySectionsState extends State<GallerySections> {
  final _phone = TextEditingController(text: '98450 12345');
  final _code = TextEditingController(text: '482');
  final _text = TextEditingController(
    text: 'Text is written on the page, under a single line.',
  );
  final Set<int> _chips = {1, 3};
  PreferenceWeight _weight = PreferenceWeight.must;
  int _radio = 1;
  int _slot = 0;
  int _again = 0;
  bool _switch = true;
  bool _check = true;
  double _low = 26;
  double _high = 33;
  double _travel = 45;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const picture = PaintedPicture();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Section('Buttons'),
        MilaButton(label: 'Primary', onPressed: () {}),
        const SizedBox(height: 10),
        MilaButton(
          label: 'Outline',
          variant: MilaButtonVariant.outline,
          onPressed: () {},
        ),
        const SizedBox(height: 10),
        ColoredBox(
          color: MilaPalette.photo.paper,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                MilaButton(
                  label: 'White',
                  variant: MilaButtonVariant.white,
                  onPressed: () {},
                ),
                const SizedBox(height: 10),
                MilaButton(
                  label: 'Outline on dark',
                  variant: MilaButtonVariant.outlineOnDark,
                  onPressed: () {},
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        MilaButton(
          label: 'Accent',
          variant: MilaButtonVariant.accent,
          onPressed: () {},
        ),
        const SizedBox(height: 10),
        MilaButton(
          label: 'Destructive',
          variant: MilaButtonVariant.destructive,
          onPressed: () {},
        ),
        const SizedBox(height: 10),
        const MilaButton(label: 'Disabled', onPressed: null),
        const SizedBox(height: 10),
        MilaButton(label: 'Loading', loading: true, onPressed: () {}),
        MilaButton(
          label: 'Text button',
          variant: MilaButtonVariant.text,
          onPressed: () {},
        ),
        MilaButton(
          label: 'Destructive text',
          variant: MilaButtonVariant.destructiveText,
          onPressed: () {},
        ),
        Align(
          child: YesButton(label: 'Yes button', onPressed: () {}),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: YesToThisLink(label: 'Yes to this', onPressed: () {}),
        ),

        const _Section('Type'),
        const MilaHeading(
          kicker: 'Label above',
          title: 'A headline in the serif.',
          subtitle: 'A line of explanation in Geist under it.',
        ),
        const SizedBox(height: 16),
        const BigNumber(
          value: '210',
          caption: 'A caption',
          captionBeside: true,
        ),
        const BigNumber(value: '₹399', caption: 'A price', size: 36),
        const DeadlineText('Answer by Sat 8 PM'),
        const Row(
          children: [
            Text('Verified '),
            VerifiedTick(semanticLabel: 'Verified'),
          ],
        ),

        const _Section('Fields'),
        PhoneField(controller: _phone, label: 'Mobile number'),
        const SizedBox(height: 24),
        CodeField(controller: _code, label: 'Code sent by SMS'),
        const SizedBox(height: 24),
        MilaField(
          controller: _text,
          label: 'Your answer',
          helperText: 'A quiet note',
          maxLength: 300,
          maxLines: null,
          minLines: 2,
        ),
        const SizedBox(height: 16),
        const MilaField(
          hintText: 'With an error',
          errorText: 'What is wrong, in a sentence.',
        ),

        const _Section('Choices'),
        MilaChips(
          children: [
            for (final (i, label) in const [
              'Choice one',
              'Choice two',
              'Three',
              'The fourth one',
            ].indexed)
              MilaChip(
                label: label,
                selected: _chips.contains(i),
                onSelected: (on) =>
                    setState(() => on ? _chips.add(i) : _chips.remove(i)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        MilaRow(
          kicker: 'Preference',
          title: '26 to 33',
          trailing: MustNiceToggle(
            value: _weight,
            mustLabel: 'Must',
            niceLabel: 'Nice',
            anyLabel: 'Any',
            onChanged: (v) => setState(() => _weight = v),
          ),
        ),
        for (var i = 0; i < 3; i++)
          RadioRow(
            title: i == 2 ? 'A choice in red' : 'Radio choice ${i + 1}',
            danger: i == 2,
            selected: _radio == i,
            onTap: () => setState(() => _radio = i),
          ),
        SwitchRow(
          title: 'A setting',
          subtitle: 'What it does',
          value: _switch,
          onChanged: (v) => setState(() => _switch = v),
        ),
        CheckRow(
          title: 'Something to tick',
          checked: _check,
          onChanged: (v) => setState(() => _check = v),
        ),
        const SizedBox(height: 12),
        BigChoice(
          options: const ['First answer', 'Second answer', 'No'],
          selected: _again,
          onSelected: (i) => setState(() => _again = i),
        ),
        const SizedBox(height: 12),
        RangeRow(
          label: 'A span',
          valueText: '${_low.round()} to ${_high.round()}',
          min: 21,
          max: 60,
          start: _low,
          end: _high,
          divisions: 39,
          format: (v) => '${v.round()}',
          onRangeChanged: (a, b) => setState(() {
            _low = a;
            _high = b;
          }),
        ),
        RangeRow.single(
          label: 'A limit',
          valueText: 'Up to ${_travel.round()} minutes',
          min: 15,
          max: 90,
          value: _travel,
          divisions: 15,
          format: (v) => '${v.round()} minutes',
          onChanged: (v) => setState(() => _travel = v),
        ),

        const _Section('Rows'),
        MilaRowGroup(
          children: [
            MilaRow(title: 'Row title', subtitle: 'Under it', onTap: () {}),
            MilaRow(
              leading: const MilaThumb(
                image: picture,
                semanticLabel: 'Picture',
              ),
              title: 'With a thumbnail',
              subtitle: 'And a chevron',
              onTap: () {},
            ),
            const MilaRow(
              leading: MilaThumb(
                image: PaintedPicture(seed: 2),
                muted: true,
                semanticLabel: 'Faded picture',
              ),
              title: 'Muted',
              subtitle: 'Past or passed',
            ),
            const StatusRow(
              number: 1,
              label: 'Finished step',
              subtitle: 'Confirmed',
              status: 'Done',
              tone: StatusTone.done,
            ),
            const StatusRow(
              number: 2,
              label: 'Next step',
              subtitle: 'About 2 minutes',
              status: 'Next',
              tone: StatusTone.active,
            ),
            const StatusRow(
              label: 'Waiting step',
              status: 'In review',
              tone: StatusTone.pending,
            ),
            for (var i = 0; i < 2; i++)
              SlotRow(
                start: i == 0 ? 'Sat 27 Dec, 11:00 AM' : 'Sun 28 Dec, 5:30 PM',
                venue: 'Venue name',
                travelForMe: '12 min for you',
                travelForThem: '18 for them',
                selected: _slot == i,
                onTap: () => setState(() => _slot = i),
              ),
          ],
        ),

        const _Section('Progress'),
        const ProgressLine(step: 6, total: 12, semanticLabel: 'Step 6 of 12'),
        const SizedBox(height: 20),
        const BalanceLine(
          women: 11,
          men: 11,
          capacity: 30,
          womenLabel: '11 women',
          menLabel: '11 men',
        ),

        const _Section('Photos'),
        const FullBleedPhoto(
          image: picture,
          height: 320,
          scrim: true,
          semanticLabel: 'Picture',
        ),
        const SizedBox(height: 8),
        const Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MilaThumb(image: picture, semanticLabel: 'Picture'),
            SizedBox(width: 8),
            MilaThumb(
              image: picture,
              circle: true,
              semanticLabel: 'Round picture',
            ),
            SizedBox(width: 8),
            MilaThumb(image: null, initial: 'A', semanticLabel: 'No picture'),
            SizedBox(width: 8),
            Expanded(
              child: LockedPhoto(
                initial: 'A',
                message: 'Shows when they say yes',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const PlacePhoto(name: 'A place without a photo', height: 140),
        const SizedBox(height: 8),
        const PlacePhoto(
          name: 'A place with a photo',
          image: PaintedPicture(seed: 1, figure: false),
          height: 140,
        ),
        const SizedBox(height: 16),
        ColoredBox(
          color: MilaPalette.photo.paper,
          child: const Padding(
            padding: EdgeInsets.all(12),
            child: RevealSpread(
              intros: [
                RevealPerson(
                  name: 'Name',
                  image: picture,
                  semanticLabel: 'First picture',
                ),
                RevealPerson(
                  name: 'Name',
                  image: PaintedPicture(seed: 1),
                  semanticLabel: 'Second picture',
                ),
              ],
            ),
          ),
        ),

        const _Section('Profile pieces'),
        const FactsLine(
          facts: ['Height', 'Diet', 'Smoking', 'Languages', 'Travel time'],
        ),
        const SizedBox(height: 12),
        const WhyYouTwo(
          label: 'Why you two',
          text: 'The reason two people were introduced is set here.',
        ),
        PromptBlock(
          question: 'Prompt question',
          answer: 'A prompt answer is set large in the serif.',
          yesLabel: 'Yes to this',
          onYes: () {},
        ),

        const _Section('States'),
        const MilaBanner(message: 'One line of news at the top.'),
        const SizedBox(height: 8),
        const MilaNotice(
          message: 'Offline. Showing what was last loaded.',
          icon: MilaIcons.offline,
        ),
        EmptyBlock(
          title: 'Nothing here yet.',
          message: 'One line of explanation.',
          actionLabel: 'One action',
          onAction: () {},
        ),
        ErrorBlock(
          message: 'This could not be loaded.',
          retryLabel: 'Try again',
          onRetry: () {},
        ),
        const SkeletonRows(semanticLabel: 'Loading', count: 2),

        const _Section('Icons'),
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: [
            for (final MapEntry(:key, :value) in MilaIcons.all.entries)
              MilaIcon(value, semanticLabel: key, color: colors.ink),
          ],
        ),

        const _Section('Full screens'),
        for (final (label, screen) in _screens)
          MilaRow(title: label, onTap: () => widget.onOpen(screen)),
        MilaRow(
          title: 'Sheet',
          onTap: () => showMilaSheet<void>(
            context,
            closeLabel: 'Close',
            builder: (context) => const GallerySheet(),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  List<(String, WidgetBuilder)> get _screens => [
    ('Introduction story', (context) => const GalleryStory()),
    ('Profile', (context) => const GalleryProfile()),
    ('Tabs and list-detail', (context) => const GalleryTabs()),
  ];
}

class _Section extends StatelessWidget {
  const new(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 32, bottom: 12),
    child: Semantics(
      header: true,
      child: Text(
        title,
        style: context.type.label.copyWith(color: context.colors.ink2),
      ),
    ),
  );
}

/// A sheet with a title, a note field and the two actions of "yes with a
/// note".
class GallerySheet extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => MilaSheet(
    title: 'Sheet title',
    actionsInRow: true,
    primaryAction: YesButton(
      label: 'Send',
      onPressed: () => Navigator.of(context).pop(),
    ),
    secondaryAction: Align(
      alignment: AlignmentDirectional.centerStart,
      child: MilaButton(
        label: 'Not yet',
        variant: MilaButtonVariant.text,
        expand: false,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ),
    child: const MilaField(
      hintText: 'Add a note (optional)',
      maxLength: 140,
      maxLines: null,
      minLines: 3,
    ),
  );
}

class GalleryStory extends StatefulWidget {
  const new({super.key});

  @override
  State<GalleryStory> createState() => _GalleryStoryState();
}

class _GalleryStoryState extends State<GalleryStory> {
  int _index = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: IntroStory(
      index: _index,
      onIndexChanged: (i) => setState(() => _index = i),
      passLabel: 'Pass',
      onPass: (_) => Navigator.of(context).pop(),
      onSeeProfile: (_) => Navigator.of(context).pop(),
      intros: [
        for (var i = 0; i < 2; i++)
          IntroCard(
            name: 'Name',
            age: 29,
            image: PaintedPicture(seed: i),
            imageLabel: 'Picture ${i + 1}',
            verifiedLabel: 'Verified',
            details: 'Work · Area · Travel time',
            why: 'The reason two people were introduced is set here.',
            counter: 'Introduction ${i + 1} of 2',
            deadline: 'Answer by Sat 8 PM',
            profileLabel: 'See profile',
          ),
      ],
    ),
  );
}

class GalleryProfile extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: ProfileView(
      data: const ProfileViewData(
        name: 'Name',
        age: 29,
        subtitle: 'Work · Area',
        verifiedLabel: 'Verified',
        hero: ProfileViewPhoto(
          id: 'hero',
          image: PaintedPicture(),
          semanticLabel: 'Picture 1',
        ),
        facts: ['Height', 'Diet', 'Smoking', 'Languages', 'Travel time'],
        why: 'The reason two people were introduced is set here.',
        items: [
          ProfileViewPrompt(
            id: 'a',
            question: 'Prompt question',
            answer: 'A prompt answer is set large in the serif.',
          ),
          ProfileViewPhoto(
            id: 'b',
            image: PaintedPicture(seed: 1),
            semanticLabel: 'Picture 2',
          ),
          ProfileViewPrompt(
            id: 'c',
            question: 'Another question',
            answer: 'And another answer, a little shorter.',
          ),
        ],
      ),
      yesLabel: 'Yes to this',
      whyLabel: 'Why you two',
      onYes: (_) {},
      onBack: () => Navigator.of(context).pop(),
      backLabel: 'Back',
      onMore: () {},
      moreLabel: 'Report or block',
      onReport: () {},
      reportLabel: 'Report or block',
      footer: ProfileActionBar(
        passLabel: 'Pass',
        yesLabel: 'Yes button',
        onPass: () {},
        onYes: () {},
      ),
    ),
  );
}

class GalleryTabs extends StatefulWidget {
  const new({super.key});

  @override
  State<GalleryTabs> createState() => _GalleryTabsState();
}

class _GalleryTabsState extends State<GalleryTabs> {
  int _tab = 0;
  int? _open;

  @override
  Widget build(BuildContext context) => MilaNavScaffold(
    currentIndex: _tab,
    onTap: (i) => setState(() => _tab = i),
    tabs: const [
      MilaTab(icon: MilaIcons.intros, label: 'Intros'),
      MilaTab(icon: MilaIcons.dates, label: 'Dates', badgeLabel: '1 unread'),
      MilaTab(icon: MilaIcons.events, label: 'Events'),
      MilaTab(icon: MilaIcons.you, label: 'You'),
    ],
    child: ListDetail(
      list: MilaScaffold(
        onBack: () => Navigator.of(context).pop(),
        backLabel: 'Back',
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MilaHeading(title: 'List', large: true),
            const SizedBox(height: 16),
            for (var i = 0; i < 12; i++)
              MilaRow(
                title: 'Item ${i + 1}',
                subtitle: 'Opens beside the list when there is room',
                onTap: () => setState(() => _open = i),
              ),
          ],
        ),
      ),
      detail: _open == null
          ? null
          : MilaScaffold(
              onBack: () => setState(() => _open = null),
              backLabel: 'Back',
              body: MilaHeading(title: 'Item ${_open! + 1}'),
            ),
      placeholder: const Center(child: EmptyBlock(title: 'Choose an item.')),
    ),
  );
}

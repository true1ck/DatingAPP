import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/harness.dart';
import 'support/pictures.dart';

/// One golden per component. Each image shows, left to right: light, dark,
/// light at 2.0 text, dark at 2.0 text.
const double _width = 360;

/// Black surface for the pieces that only live on photo screens.
Widget _onBlack(Widget child) => Theme(
  data: photoTheme(),
  child: ColoredBox(
    color: MilaPalette.photo.paper,
    child: Padding(padding: const EdgeInsets.all(12), child: child),
  ),
);

Widget _column(List<Widget> children) => Column(
  crossAxisAlignment: CrossAxisAlignment.stretch,
  mainAxisSize: MainAxisSize.min,
  spacing: 12,
  children: children,
);

final _phone = TextEditingController(text: '98450 12345');
final _code = TextEditingController(text: '482');
final _short = TextEditingController(text: '482913');
final _text = TextEditingController(
  text: 'Filter coffee, then the long way round the park.',
);

void _noop() {}

final Map<String, WidgetBuilder> _specimens = {
  'button': (context) => _column([
    const MilaButton(label: 'Primary', onPressed: _noop),
    const MilaButton(
      label: 'Outline',
      variant: MilaButtonVariant.outline,
      onPressed: _noop,
    ),
    _onBlack(
      _column([
        const MilaButton(
          label: 'White',
          variant: MilaButtonVariant.white,
          onPressed: _noop,
        ),
        const MilaButton(
          label: 'Outline on dark',
          variant: MilaButtonVariant.outlineOnDark,
          onPressed: _noop,
        ),
      ]),
    ),
    const MilaButton(
      label: 'Get help now',
      variant: MilaButtonVariant.accent,
      onPressed: _noop,
    ),
    const MilaButton(
      label: 'Delete',
      variant: MilaButtonVariant.destructive,
      onPressed: _noop,
    ),
    const MilaButton(label: 'Disabled', onPressed: null),
    const MilaButton(label: 'Loading', loading: true, onPressed: _noop),
    const MilaButton(
      label: 'Text button',
      variant: MilaButtonVariant.text,
      onPressed: _noop,
    ),
    const MilaButton(
      label: 'Delete my account',
      variant: MilaButtonVariant.destructiveText,
      onPressed: _noop,
    ),
  ]),
  'yes_button': (context) => _column([
    const Align(
      child: YesButton(label: 'Yes to Aarav', onPressed: _noop),
    ),
    const YesButton(label: 'Send yes', expand: true, onPressed: _noop),
    const Align(child: YesButton(label: 'Disabled', onPressed: null)),
    const Align(
      child: YesButton(label: 'Sending', loading: true, onPressed: _noop),
    ),
  ]),
  'yes_to_link': (context) => _column([
    const YesToThisLink(label: 'Yes to this', onPressed: _noop),
    _onBlack(
      const YesToThisLink(
        label: 'Yes to this',
        onPhoto: true,
        onPressed: _noop,
      ),
    ),
  ]),
  'full_bleed_photo': (context) => _column([
    const FullBleedPhoto(
      image: TestPicture.aarav,
      height: 240,
      scrim: true,
      semanticLabel: 'Photo',
    ),
    const FullBleedPhoto(
      image: null,
      height: 120,
      initial: 'Aarav',
      semanticLabel: 'No photo',
    ),
  ]),
  'thumb': (context) => const Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      MilaThumb(image: TestPicture.priya, semanticLabel: 'Priya'),
      MilaThumb(image: TestPicture.meera, muted: true, semanticLabel: 'Meera'),
      MilaThumb(
        image: TestPicture.kabir,
        circle: true,
        size: 76,
        semanticLabel: 'Kabir',
      ),
      MilaThumb(image: null, initial: 'Riya', semanticLabel: 'Riya'),
    ],
  ),
  'locked_photo': (context) =>
      const LockedPhoto(initial: 'Aarav', message: 'Shows when Aarav says yes'),
  'place_photo': (context) => _column([
    const PlacePhoto(name: 'Bloom Café', image: TestPicture.place('cafe')),
    const PlacePhoto(name: 'A long supper for twelve'),
  ]),
  'prompt_block': (context) => const PromptBlock(
    question: 'A good Sunday',
    answer: 'Filter coffee, the long way round Cubbon Park, then dosa.',
    yesLabel: 'Yes to this',
    onYes: _noop,
  ),
  'why_you_two': (context) => const WhyYouTwo(
    label: 'Why you two',
    text: 'You both wake early, cook on Sundays and want a dog one day.',
  ),
  'facts_line': (context) => const FactsLine(
    facts: ["5'11\"", 'Vegetarian', 'Hindi, English', '18 min from you'],
  ),
  'verified_tick': (context) => Row(
    children: [
      Text(
        'Aarav ',
        style: context.type.title.copyWith(color: context.colors.ink),
      ),
      const VerifiedTick(semanticLabel: 'Verified'),
      const SizedBox(width: 12),
      const VerifiedTick(semanticLabel: 'Verified', size: 28),
    ],
  ),
  'heading': (context) => const MilaHeading(
    kicker: 'Weekends · 6 of 12',
    title: 'What does a good weekend have in it?',
    subtitle: 'Choose up to three.',
  ),
  'row': (context) => const MilaRowGroup(
    children: [
      MilaRow(title: 'Invites', subtitle: '2 left', onTap: _noop),
      MilaRow(
        leading: MilaThumb(image: TestPicture.riya, semanticLabel: 'Riya'),
        title: 'Riya',
        subtitle: '12 December',
        onTap: _noop,
      ),
      MilaRow(kicker: 'Travel', title: 'Up to 45 minutes'),
      MilaRow(title: 'Delete my account', danger: true, onTap: _noop),
    ],
  ),
  'chip': (context) => MilaChips(
    children: [
      for (final (i, label) in const [
        'A long walk',
        'Cooking',
        'Live music',
        'A book',
      ].indexed)
        MilaChip(label: label, selected: i.isOdd, onSelected: (_) {}),
    ],
  ),
  'must_nice_toggle': (context) => _column([
    for (final value in PreferenceWeight.values)
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: MustNiceToggle(
          value: value,
          mustLabel: 'Must',
          niceLabel: 'Nice',
          anyLabel: "Doesn't matter",
          onChanged: (_) {},
        ),
      ),
  ]),
  'progress_line': (context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 8),
    child: ProgressLine(step: 6, total: 12, semanticLabel: 'Step 6 of 12'),
  ),
  'big_number': (context) => _column([
    const BigNumber(value: '210', caption: 'fit your musts'),
    const BigNumber(
      value: '210',
      caption: 'people in Bengaluru fit your musts',
      captionBeside: true,
    ),
    const BigNumber(value: '₹450', size: 32, caption: 'Pay at the venue'),
  ]),
  'slot_row': (context) => const MilaRowGroup(
    children: [
      SlotRow(
        start: 'Sat 26 Dec, 11:00 AM',
        venue: 'Bloom Café, Indiranagar',
        travelForMe: '12 min for you',
        travelForThem: '18 for Aarav',
        selected: true,
        onTap: _noop,
      ),
      SlotRow(
        start: 'Sun 27 Dec, 5:30 PM',
        venue: 'Third Wave, HSR',
        selected: false,
        onTap: _noop,
      ),
    ],
  ),
  'tab_bar': (context) => _column([
    MilaTabBar(
      currentIndex: 1,
      onTap: (_) {},
      tabs: const [
        MilaTab(icon: MilaIcons.intros, label: 'Intros'),
        MilaTab(icon: MilaIcons.dates, label: 'Dates'),
        MilaTab(icon: MilaIcons.events, label: 'Events', badgeLabel: 'New'),
        MilaTab(icon: MilaIcons.you, label: 'You'),
      ],
    ),
    _onBlack(
      MilaTabBar(
        currentIndex: 0,
        dark: true,
        onTap: (_) {},
        tabs: const [
          MilaTab(icon: MilaIcons.intros, label: 'Intros'),
          MilaTab(icon: MilaIcons.dates, label: 'Dates'),
          MilaTab(icon: MilaIcons.events, label: 'Events'),
          MilaTab(icon: MilaIcons.you, label: 'You'),
        ],
      ),
    ),
  ]),
  'sheet': (context) => SizedBox(
    height: 640,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: MilaSheet(
        title: 'Pass on Aarav?',
        primaryAction: const MilaButton(label: 'Pass', onPressed: _noop),
        footnote: 'Aarav is not told why.',
        child: _column([
          const RadioRow(title: 'Too far', selected: true, onTap: _noop),
          const RadioRow(
            title: 'Not the right time',
            selected: false,
            onTap: _noop,
          ),
        ]),
      ),
    ),
  ),
  'balance_line': (context) => const BalanceLine(
    women: 11,
    men: 9,
    capacity: 30,
    womenLabel: '11 women',
    menLabel: '9 men',
  ),
  'deadline_text': (context) => const DeadlineText('Answer by Sat 8 PM'),
  'reveal_spread': (context) => _onBlack(
    const RevealSpread(
      intros: [
        RevealPerson(
          name: 'Aarav',
          image: TestPicture.aarav,
          semanticLabel: 'Aarav',
        ),
        RevealPerson(
          name: 'Kabir',
          image: TestPicture.kabir,
          semanticLabel: 'Kabir',
        ),
      ],
    ),
  ),
  'field': (context) => _column([
    MilaField(
      controller: _text,
      label: 'A good Sunday',
      helperText: 'Plain words are best.',
      maxLength: 200,
      maxLines: null,
    ),
    const MilaField(hintText: 'Add a note (optional)'),
    const MilaField(label: 'First name', errorText: 'Use your first name.'),
  ]),
  'phone_field': (context) => _column([
    PhoneField(controller: _phone, label: 'Mobile number'),
    PhoneField(
      controller: _phone,
      label: 'Mobile number',
      errorText: 'That is not a mobile number.',
    ),
  ]),
  'code_field': (context) => _column([
    CodeField(controller: _code, label: 'Code sent by SMS'),
    CodeField(
      controller: _short,
      label: 'Code sent by SMS',
      errorText: 'That code is wrong.',
    ),
  ]),
  'counter_text': (context) => const Wrap(
    spacing: 16,
    children: [
      CounterText(count: 176, max: 400),
      CounterText(count: 404, max: 400),
    ],
  ),
  'radio_row': (context) => _column([
    const RadioRow(title: 'Too far', selected: true, onTap: _noop),
    const RadioRow(
      title: 'Not the right time',
      subtitle: 'Ask me later',
      selected: false,
      onTap: _noop,
    ),
    const RadioRow(
      title: 'Leading radio',
      leading: true,
      selected: false,
      onTap: _noop,
    ),
  ]),
  'switch_row': (context) => _column([
    SwitchRow(
      title: 'Private photos',
      subtitle: 'Shown only after you say yes',
      value: true,
      onChanged: (_) {},
    ),
    SwitchRow(title: 'Event news', value: false, onChanged: (_) {}),
  ]),
  'check_row': (context) => _column([
    CheckRow(title: 'Block them too', checked: true, onChanged: (_) {}),
    CheckRow(
      title: 'Kannada',
      subtitle: 'Spoken',
      checked: false,
      onChanged: (_) {},
    ),
  ]),
  'big_choice': (context) => BigChoice(
    options: const ['Yes, I would', 'Not sure yet', 'No'],
    selected: 0,
    onSelected: (_) {},
  ),
  'text_options': (context) => TextOptions(
    options: const ['All', 'This week', 'Going'],
    selected: 1,
    onSelected: (_) {},
  ),
  'range_row': (context) => _column([
    RangeRow(
      label: 'Age',
      valueText: '27 to 33',
      min: 21,
      max: 60,
      start: 27,
      end: 33,
      format: (v) => '${v.round()}',
      onRangeChanged: (_, _) {},
    ),
    RangeRow.single(
      label: 'Travel',
      valueText: 'Up to 45 minutes',
      min: 15,
      max: 90,
      value: 45,
      format: (v) => '${v.round()} minutes',
      onChanged: (_) {},
    ),
  ]),
  'picker_sheet': (context) => SizedBox(
    height: 620,
    child: PickerSheet(
      title: 'Languages',
      searchLabel: 'Search',
      emptyLabel: 'Nothing by that name',
      doneLabel: 'Done',
      multiple: true,
      selected: const {'en', 'kn'},
      onDone: (_) {},
      options: const [
        PickerOption(value: 'en', label: 'English'),
        PickerOption(value: 'hi', label: 'Hindi'),
        PickerOption(value: 'kn', label: 'Kannada'),
        PickerOption(value: 'ta', label: 'Tamil'),
      ],
    ),
  ),
  'status_row': (context) => const MilaRowGroup(
    children: [
      StatusRow(
        number: 1,
        label: 'Phone number',
        status: 'Done',
        tone: StatusTone.done,
      ),
      StatusRow(
        number: 2,
        label: 'Live selfie',
        subtitle: 'About a minute',
        status: 'Next',
        tone: StatusTone.active,
      ),
      StatusRow(
        label: 'Profile photos',
        status: 'In review',
        tone: StatusTone.pending,
      ),
    ],
  ),
  'async_view': (context) => SizedBox(
    height: 420,
    child: AsyncView<String>(
      data: 'Last loaded words',
      errorMessage: 'This could not be loaded.',
      staleMessage: 'Offline. Showing what was last loaded.',
      retryLabel: 'Try again',
      onRetry: _noop,
      loading: const SkeletonRows(semanticLabel: 'Loading', count: 2),
      builder: (context, value) => Center(child: Text(value)),
    ),
  ),
  'error_block': (context) => const ErrorBlock(
    message: 'This could not be loaded.',
    retryLabel: 'Try again',
    onRetry: _noop,
  ),
  'empty_block': (context) => const EmptyBlock(
    title: 'Nothing yet.',
    message: 'Your next introduction arrives on Thursday.',
    actionLabel: 'Look at events',
    onAction: _noop,
  ),
  'skeleton_block': (context) => _column([
    const SkeletonBlock(height: 120),
    const SkeletonRows(semanticLabel: 'Loading', count: 2),
  ]),
  'banner': (context) => _column([
    const MilaBanner(
      message: "It's mutual. Choose a time with Aarav.",
      onTap: _noop,
      onClose: _noop,
      closeLabel: 'Close',
    ),
    const MilaNotice(
      message: 'Offline. Showing what was last loaded.',
      icon: MilaIcons.offline,
    ),
  ]),
  'icons': (context) => Wrap(
    spacing: 14,
    runSpacing: 14,
    children: [
      for (final icon in MilaIcons.all.values) MilaIcon(icon, size: 24),
    ],
  ),
};

/// Specimens that use the window height need one.
Widget _panel(Brightness brightness, double scale, WidgetBuilder builder) =>
    Theme(
      data: milaTheme(brightness),
      child: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            size: const Size(_width, 780),
            textScaler: TextScaler.linear(scale),
          ),
          child: Material(
            color: context.colors.paper,
            child: SizedBox(
              width: _width,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: DefaultTextStyle(
                  style: context.type.body.copyWith(color: context.colors.ink),
                  child: Builder(builder: builder),
                ),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  for (final MapEntry(key: name, value: builder) in _specimens.entries) {
    testWidgets('golden: $name', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(_width * 4 + 48, 2400);
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        uiApp(
          Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: MilaPalette.light.ink3,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      for (final scale in const [1.0, 2.0])
                        for (final brightness in Brightness.values.reversed)
                          _panel(brightness, scale, builder),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await expectLater(
        find.byKey(key),
        matchesGoldenFile('goldens/components/$name.png'),
      );
      expect(tester.takeException(), isNull);
    });
  }
}

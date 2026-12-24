import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'pictures.dart';

/// Screens put together from the library alone, after the prototype, so that
/// goldens can be compared with it and layouts swept for overflow.
///
/// The words are test fixtures; in the app they come from the server and the
/// localisation files.

const tabs = [
  MilaTab(icon: MilaIcons.intros, label: 'Intros'),
  MilaTab(icon: MilaIcons.dates, label: 'Dates', badgeLabel: 'Unread'),
  MilaTab(icon: MilaIcons.events, label: 'Events'),
  MilaTab(icon: MilaIcons.you, label: 'You'),
];

Widget _tabbed(int index, Widget child, {bool dark = false}) => MilaNavScaffold(
  tabs: tabs,
  currentIndex: index,
  onTap: (_) {},
  dark: dark,
  child: child,
);

const _gap = SizedBox(height: 10);

Widget welcomeScreen() => Builder(
  builder: (context) {
    const white = MilaPalette.photo;
    final type = MilaBuildContext(context).type;
    return PhotoScaffold(
      photo: const FullBleedPhoto(
        image: TestPicture.aarav,
        topScrim: true,
        semanticLabel: 'Brand artwork',
      ),
      header: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          children: [
            Text('mila', style: type.wordmark.copyWith(color: white.ink)),
            const Spacer(),
            Flexible(
              child: Text(
                'Bengaluru · Pune',
                textAlign: TextAlign.end,
                style: type.small.copyWith(color: white.ink),
              ),
            ),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'One or two people a week, worth meeting.',
            style: type.displayXL.copyWith(color: white.ink),
          ),
          const SizedBox(height: 14),
          Text(
            'Verified people, chosen for you, and a real first date.',
            style: type.body.copyWith(color: white.ink2, fontSize: 15.5),
          ),
          const SizedBox(height: 24),
          MilaButton(
            label: 'I have an invite',
            variant: MilaButtonVariant.white,
            onPressed: () {},
          ),
          _gap,
          MilaButton(
            label: 'Join the waitlist',
            variant: MilaButtonVariant.outlineOnDark,
            onPressed: () {},
          ),
          _gap,
          MilaButton(
            label: 'I already have an account',
            variant: MilaButtonVariant.text,
            onPressed: () {},
          ),
        ],
      ),
    );
  },
);

Widget revealScreen() => Builder(
  builder: (context) {
    const white = MilaPalette.photo;
    final type = MilaBuildContext(context).type;
    return PhotoScaffold(
      footer: MilaButton(
        label: 'Meet them',
        variant: MilaButtonVariant.white,
        onPressed: () {},
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 24),
          Text(
            'Thursday, 24 December',
            style: type.label.copyWith(color: white.ink2),
          ),
          const SizedBox(height: 8),
          Text(
            'This week, two people.',
            style: type.display.copyWith(color: white.ink),
          ),
          const SizedBox(height: 28),
          const RevealSpread(
            intros: [
              RevealPerson(
                name: 'Aarav',
                image: TestPicture.aarav,
                semanticLabel: 'Photo of Aarav',
              ),
              RevealPerson(
                name: 'Kabir',
                image: TestPicture.kabir,
                semanticLabel: 'Photo of Kabir',
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text(
            'Both free on Saturdays, both after something that lasts.',
            style: type.body.copyWith(color: white.ink2),
          ),
        ],
      ),
    );
  },
);

const introCards = [
  IntroCard(
    name: 'Aarav',
    age: 29,
    image: TestPicture.aarav,
    imageLabel: 'Photo 1 of 4 of Aarav',
    verifiedLabel: 'Verified',
    details: 'Product designer · Indiranagar · 18 min away',
    why: 'You both wake early, cook on Sundays and want a dog one day.',
    counter: 'Introduction 1 of 2',
    deadline: 'Answer by Sat 8 PM',
    profileLabel: "See Aarav's profile",
  ),
  IntroCard(
    name: 'Kabir',
    age: 31,
    image: TestPicture.kabir,
    imageLabel: 'Photo 1 of 5 of Kabir',
    verifiedLabel: 'Verified',
    details: 'Doctor · Koramangala · 25 min away',
    why: 'Two people who read on trains and keep their weekends slow.',
    counter: 'Introduction 2 of 2',
    deadline: 'Answer by Sat 8 PM',
    profileLabel: "See Kabir's profile",
  ),
];

Widget introsScreen() => _tabbed(
  0,
  dark: true,
  IntroStory(
    intros: introCards,
    passLabel: 'Pass',
    onPass: (_) {},
    onSeeProfile: (_) {},
  ),
);

const profileData = ProfileViewData(
  name: 'Aarav',
  age: 29,
  subtitle: 'Product designer · Indiranagar',
  verifiedLabel: 'Verified',
  hero: ProfileViewPhoto(
    id: 'hero',
    image: TestPicture.aarav,
    semanticLabel: 'Photo 1 of 4 of Aarav',
  ),
  facts: [
    "5'11\"",
    'Vegetarian',
    "Doesn't smoke",
    'Drinks socially',
    'Hindi, English, Kannada',
    '18 min from you',
  ],
  why: 'You both wake early, cook on Sundays and want a dog one day.',
  items: [
    ProfileViewPrompt(
      id: 'sunday',
      question: 'A good Sunday',
      answer: 'Filter coffee, the long way round Cubbon Park, then dosa.',
    ),
    ProfileViewPhoto(
      id: 'garden',
      image: TestPicture.aaravGarden,
      semanticLabel: 'Photo 2 of 4 of Aarav',
    ),
    ProfileViewPrompt(
      id: 'learning',
      question: 'I am learning',
      answer: 'To make a rasam my grandmother would not send back.',
    ),
    ProfileViewPhoto(
      id: 'locked',
      semanticLabel: 'Photo 3 of 4 of Aarav',
      lockedMessage: 'Shows when Aarav says yes',
    ),
    ProfileViewPhoto(
      id: 'cafe',
      image: TestPicture.aaravCafe,
      semanticLabel: 'Photo 4 of 4 of Aarav',
    ),
  ],
);

Widget profileScreen({ScrollController? controller}) => Scaffold(
  body: ProfileView(
    controller: controller,
    data: profileData,
    yesLabel: 'Yes to this',
    whyLabel: 'Why you two',
    onYes: (_) {},
    onBack: () {},
    backLabel: 'Back',
    onMore: () {},
    moreLabel: 'Report or block Aarav',
    onReport: () {},
    reportLabel: 'Report or block Aarav',
    footer: ProfileActionBar(
      passLabel: 'Pass',
      yesLabel: 'Yes to Aarav',
      onPass: () {},
      onYes: () {},
    ),
  ),
);

Widget yesSheet() => MilaSheet(
  title: 'Say yes to Aarav',
  actionsInRow: true,
  primaryAction: YesButton(label: 'Send yes', onPressed: () {}),
  secondaryAction: Align(
    alignment: AlignmentDirectional.centerStart,
    child: MilaButton(
      label: 'Not yet',
      variant: MilaButtonVariant.text,
      expand: false,
      onPressed: () {},
    ),
  ),
  child: Builder(
    builder: (context) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'You are saying yes to',
          style: context.type.label.copyWith(color: context.colors.ink2),
        ),
        const SizedBox(height: 6),
        Text(
          '\u201CFilter coffee, the long way round Cubbon Park, '
          'then dosa.\u201D',
          style: context.type.promptAnswer.copyWith(
            fontSize: 26,
            color: context.colors.ink,
          ),
        ),
        const SizedBox(height: 16),
        const MilaField(
          hintText: 'Add a note (optional)',
          maxLength: 140,
          minLines: 2,
          maxLines: null,
        ),
      ],
    ),
  ),
);

Widget passSheet() => MilaSheet(
  title: 'Pass on Aarav?',
  primaryAction: MilaButton(label: 'Pass', onPressed: () {}),
  footnote: 'Aarav is not told why.',
  child: Column(
    children: [
      for (final (i, reason) in const [
        'Not drawn to them',
        'Too far',
        'Different plans',
        'Not the right time',
        'Something else',
        "I'd rather not say",
      ].indexed)
        RadioRow(title: reason, selected: i == 1, onTap: () {}),
    ],
  ),
);

Widget reportSheet() => MilaSheet(
  title: 'Report or block Aarav',
  primaryAction: MilaButton(
    label: 'Report',
    variant: MilaButtonVariant.destructive,
    onPressed: () {},
  ),
  footnote: 'In danger now? Call 112.',
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, reason) in const [
        'Fake profile',
        'Asking for money',
        'Harassment',
        'I felt unsafe',
        'May be under 18',
        'Something else',
      ].indexed)
        RadioRow(title: reason, selected: i == 0, onTap: () {}),
      CheckRow(title: 'Block them too', checked: true, onChanged: (_) {}),
    ],
  ),
);

Widget datesScreen() => _tabbed(
  1,
  MilaScaffold(
    padded: false,
    title: 'Coffee with Aarav',
    picture: Builder(
      builder: (context) {
        const white = MilaPalette.photo;
        final side = context.screenPadding;
        return FullBleedPhoto(
          image: const TestPicture.place('cafe'),
          height: 320,
          scrim: true,
          topScrim: true,
          semanticLabel: 'Bloom Café',
          child: Align(
            alignment: AlignmentDirectional.bottomStart,
            child: Padding(
              padding: EdgeInsets.fromLTRB(side, 0, side, 18),
              child: Text(
                'Coffee with Aarav',
                style: context.type.display.copyWith(color: white.ink),
              ),
            ),
          ),
        );
      },
    ),
    body: Builder(
      builder: (context) {
        final side = context.screenPadding;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: side),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const MilaRow(
                    title: 'Saturday, 26 December',
                    subtitle: '11:00 in the morning',
                  ),
                  MilaRow(
                    title: 'Bloom Café',
                    subtitle: '12th Main Road, Indiranagar',
                    onTap: () {},
                  ),
                  MilaRow(
                    title: 'Message Aarav',
                    subtitle: 'Open until the day after',
                    onTap: () {},
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Earlier',
                    style: context.type.label.copyWith(
                      color: context.colors.ink2,
                    ),
                  ),
                  const MilaRow(
                    leading: MilaThumb(
                      image: TestPicture.riya,
                      muted: true,
                      semanticLabel: 'Riya',
                    ),
                    title: 'Riya',
                    subtitle: '12 December · Third Wave',
                  ),
                  const MilaRow(
                    leading: MilaThumb(
                      image: TestPicture.meera,
                      muted: true,
                      semanticLabel: 'Meera',
                    ),
                    title: 'Meera',
                    subtitle: '28 November · Matteo',
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  ),
);

Widget eventsScreen() => _tabbed(
  2,
  MilaScaffold(
    body: Builder(
      builder: (context) {
        final colors = context.colors;
        final type = context.type;
        Widget event(String day, String month, String title, String where) =>
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 36),
                    child: BigNumber(value: day, caption: month, size: 38),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: type.bodyStrong.copyWith(color: colors.ink),
                        ),
                        Text(
                          where,
                          style: type.small.copyWith(color: colors.ink2),
                        ),
                        Text(
                          '8 spots left',
                          style: type.small.copyWith(color: colors.accentText),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 20),
            const MilaHeading(title: 'Events', large: true),
            const SizedBox(height: 8),
            TextOptions(
              options: const ['All', 'This week', 'Going'],
              selected: 0,
              onSelected: (_) {},
            ),
            const SizedBox(height: 8),
            const PlacePhoto(
              name: 'Supper table',
              image: TestPicture.place('table'),
            ),
            event(
              '27',
              'Dec',
              'A long supper for twelve',
              'Sunday 7:30 PM · HSR Layout',
            ),
            const PlacePhoto(name: 'Run and breakfast'),
            event('3', 'Jan', 'Slow run, then idli', 'Saturday 7 AM · Cubbon'),
          ],
        );
      },
    ),
  ),
);

Widget waitlistScreen() => Builder(
  builder: (context) => MilaScaffold(
    onBack: () {},
    backLabel: 'Back',
    footer: MilaButton(label: 'Enter an invite code', onPressed: () {}),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        const MilaHeading(kicker: 'Bengaluru', title: 'You are on the list.'),
        const SizedBox(height: 40),
        const BigNumber(value: 'Soon', size: 96, caption: 'Your place'),
        const SizedBox(height: 32),
        Text(
          'We let people in so that each side of the room stays balanced. An '
          'invite from a member skips the line.',
          style: context.type.body.copyWith(color: context.colors.ink2),
        ),
        const SizedBox(height: 24),
        SwitchRow(
          title: 'News about events',
          subtitle: 'Now and then, by message',
          value: false,
          onChanged: (_) {},
        ),
      ],
    ),
  ),
);

Widget verifyScreen() => Builder(
  builder: (context) => MilaScaffold(
    onBack: () {},
    backLabel: 'Back',
    stepLabel: 'Verification',
    footer: MilaButton(label: 'Take a selfie', onPressed: () {}),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const MilaHeading(
          title: 'First, we check you are you.',
          subtitle: 'Everyone here has done this, so you never have to wonder.',
        ),
        const SizedBox(height: 28),
        const MilaRowGroup(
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
              number: 3,
              label: 'Government ID',
              subtitle: 'Through DigiLocker',
              status: 'After that',
              tone: StatusTone.pending,
            ),
          ],
        ),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MilaIcon(MilaIcons.lock, size: 18, color: context.colors.ink2),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Your ID is never shown on your profile.',
                style: context.type.small.copyWith(color: context.colors.ink2),
              ),
            ),
          ],
        ),
      ],
    ),
  ),
);

Widget preferencesScreen() => Builder(
  builder: (context) => MilaScaffold(
    onBack: () {},
    backLabel: 'Back',
    stepLabel: 'Musts',
    footer: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const BigNumber(
          value: '210',
          caption: 'people in Bengaluru fit your musts',
          captionBeside: true,
        ),
        const SizedBox(height: 12),
        MilaButton(label: 'Continue', onPressed: () {}),
      ],
    ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const MilaHeading(
          title: 'What must be true?',
          subtitle: 'A must rules people out. Nice only nudges.',
        ),
        const SizedBox(height: 20),
        MilaRowGroup(
          children: [
            for (final (i, row) in const [
              ('Age', '27 to 33'),
              ('Travel', 'Up to 45 minutes'),
              ('Smoking', 'Never'),
              ('Children', 'Wants them'),
              ('Diet', 'Any'),
            ].indexed)
              MilaRow(
                kicker: row.$1,
                title: row.$2,
                trailing: MustNiceToggle(
                  value: PreferenceWeight.values[i < 2 ? 0 : (i < 4 ? 1 : 2)],
                  mustLabel: 'Must',
                  niceLabel: 'Nice',
                  anyLabel: i == 4 ? 'Any' : null,
                  onChanged: (_) {},
                ),
              ),
          ],
        ),
      ],
    ),
  ),
);

Widget interviewScreen() => Builder(
  builder: (context) => MilaScaffold(
    onBack: () {},
    backLabel: 'Back',
    stepLabel: '6 of 12',
    footer: MilaButton(label: 'Next', onPressed: () {}),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ProgressLine(step: 6, total: 12, semanticLabel: 'Step 6 of 12'),
        const SizedBox(height: 28),
        const MilaHeading(title: 'What does a good weekend have in it?'),
        const SizedBox(height: 24),
        MilaChips(
          children: [
            for (final (i, label) in const [
              'A long walk',
              'Cooking',
              'Live music',
              'Sleeping in',
              'A trip out of town',
              'Friends over',
              'A book',
              'Sport',
              'Family lunch',
            ].indexed)
              MilaChip(
                label: label,
                selected: const {0, 1, 6}.contains(i),
                onSelected: (_) {},
              ),
          ],
        ),
      ],
    ),
  ),
);

Widget signInScreen({
  required TextEditingController phone,
  required TextEditingController code,
}) => Builder(
  builder: (context) => MilaScaffold(
    onBack: () {},
    backLabel: 'Back',
    footer: MilaButton(label: 'Continue', onPressed: () {}),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const MilaHeading(title: 'Your number'),
        const SizedBox(height: 24),
        PhoneField(controller: phone, label: 'Mobile number'),
        const SizedBox(height: 32),
        CodeField(controller: code, label: 'Code sent by SMS'),
        const SizedBox(height: 12),
        Text(
          'Resend in 24 s',
          style: context.type.small.copyWith(color: context.colors.ink2),
        ),
      ],
    ),
  ),
);

Widget youScreen() => _tabbed(
  3,
  MilaScaffold(
    body: Builder(
      builder: (context) {
        final colors = context.colors;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 20),
            Row(
              children: [
                const MilaThumb(
                  image: TestPicture.priya,
                  size: 76,
                  height: 92,
                  semanticLabel: 'Your first photo',
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Priya, 28',
                        style: context.type.display.copyWith(color: colors.ink),
                      ),
                      Text(
                        'Verified · Bengaluru',
                        style: context.type.small.copyWith(color: colors.ink2),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            const ProgressLine(
              step: 5,
              total: 6,
              semanticLabel: 'Profile 5 of 6 complete',
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: MilaButton(
                    label: 'Edit',
                    variant: MilaButtonVariant.outline,
                    onPressed: () {},
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: MilaButton(
                    label: 'Preview',
                    variant: MilaButtonVariant.outline,
                    onPressed: () {},
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            MilaRowGroup(
              children: [
                for (final (title, detail) in const [
                  ('Preferences', 'Changes count from next week'),
                  ('Invites', '2 left'),
                  ('Notifications', null),
                  ('Privacy and data', null),
                  ('Help and safety', null),
                ])
                  MilaRow(title: title, subtitle: detail, onTap: () {}),
              ],
            ),
          ],
        );
      },
    ),
  ),
);

Widget todayScreen() => Builder(
  builder: (context) {
    const white = MilaPalette.photo;
    return PhotoScaffold(
      onBack: () {},
      backLabel: 'Back',
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MilaButton(
            label: "I'm okay",
            variant: MilaButtonVariant.white,
            height: 64,
            onPressed: () {},
          ),
          _gap,
          Row(
            children: [
              Expanded(
                child: MilaButton(
                  label: "I'm leaving",
                  variant: MilaButtonVariant.outlineOnDark,
                  onPressed: () {},
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: MilaButton(
                  label: 'Get help now',
                  variant: MilaButtonVariant.accent,
                  onPressed: () {},
                ),
              ),
            ],
          ),
        ],
      ),
      child: Builder(
        builder: (context) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 16),
            Text(
              '11:00 at Bloom Café.',
              style: context.type.displayXL.copyWith(color: white.ink),
            ),
            const SizedBox(height: 32),
            MilaRowGroup(
              children: [
                SwitchRow(
                  title: 'Share with a friend',
                  subtitle: 'Where you are meeting and when',
                  value: false,
                  onChanged: (_) {},
                ),
                const StatusRow(
                  label: 'Check-in',
                  subtitle: 'We will ask at 11:45',
                  status: 'On',
                  tone: StatusTone.pending,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  },
);

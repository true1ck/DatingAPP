import 'dart:ui';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/mila_ui.dart';

import 'support/devices.dart';
import 'support/harness.dart';
import 'support/screens.dart';

/// A page with [child] in a readable column.
Widget _page(Widget child) => MilaScaffold(
  body: Material(type: MaterialType.transparency, child: child),
);

/// Records the haptics asked of the platform.
List<String> _haptics(WidgetTester tester) {
  final asked = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        asked.add('${call.arguments}');
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return asked;
}

/// Fails to load the first [failures] times.
class _Flaky extends ImageProvider<_Flaky> {
  new(this.failures);

  int failures;
  int loads = 0;

  @override
  Future<_Flaky> obtainKey(ImageConfiguration configuration) async => this;

  @override
  ImageStreamCompleter loadImage(_Flaky key, ImageDecoderCallback decode) {
    loads++;
    if (failures > 0) {
      failures--;
      return OneFrameImageStreamCompleter(
        Future<ImageInfo>.error(StateError('no network')),
      );
    }
    final recorder = PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 4, 4),
      Paint()..color = MilaPalette.light.ink,
    );
    return OneFrameImageStreamCompleter(
      Future.syncValue(
        ImageInfo(image: recorder.endRecording().toImageSync(4, 4)),
      ),
    );
  }
}

void main() {
  group('buttons', () {
    testWidgets('a yes is felt', (tester) async {
      final asked = _haptics(tester);
      var yes = 0;
      await pumpUi(
        tester,
        _page(YesButton(label: 'Yes', onPressed: () => yes++)),
      );
      await tester.tap(find.text('Yes'));
      await tester.pump();
      expect(yes, 1);
      expect(asked, ['HapticFeedbackType.mediumImpact']);
    });

    testWidgets('a loading button ignores taps and still names itself', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      var taps = 0;
      await pumpUi(
        tester,
        _page(
          Column(
            children: [
              MilaButton(label: 'Send', loading: true, onPressed: () => taps++),
              YesButton(label: 'Yes', loading: true, onPressed: () => taps++),
            ],
          ),
        ),
      );
      await tester.tap(find.byType(MilaButton));
      await tester.tap(find.byType(YesButton));
      expect(taps, 0);
      expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
      expect(find.bySemanticsLabel('Send'), findsOneWidget);
      // Each is a button that can't be pressed, and not its spinner.
      for (final (type, label) in [(MilaButton, 'Send'), (YesButton, 'Yes')]) {
        final node = tester.getSemantics(
          find.descendant(
            of: find.byType(type),
            matching: find.byType(FilledButton),
          ),
        );
        expect(
          node,
          isSemantics(
            label: label,
            isButton: true,
            hasEnabledState: true,
            isEnabled: false,
          ),
        );
        expect(node.role, SemanticsRole.none);
      }
      semantics.dispose();
    });
  });

  group('a second quick press', () {
    // As a browser is heard: the app never gets the pointer itself, and the
    // press is taken away when the guard says so.
    testWidgets('is taken when the first changed the screen', (tester) async {
      final changed = ValueNotifier(0);
      addTearDown(changed.dispose);
      late bool Function(Offset) press;
      await pumpUi(
        tester,
        TapGuard(
          changed: changed,
          presses: (hear) {
            press = hear;
            return () {};
          },
          child: _page(const Text('Screen')),
        ),
      );
      const at = Offset(100, 600);
      const elsewhere = Offset(100, 200);
      Future<void> later([int ms = 300]) =>
          tester.pump(Duration(milliseconds: ms));

      expect(press(at), isFalse);
      await later();
      expect(press(at), isFalse, reason: 'nothing had changed');

      changed.value++;
      await later();
      expect(press(at), isTrue, reason: 'a sheet closed under the finger');
      expect(press(elsewhere), isFalse, reason: 'only the same spot');
      await later(800);

      expect(press(at), isFalse);
      TapGuard.screenChanged();
      await later();
      expect(press(at), isTrue, reason: 'a form became its answer');
      await later(800);
      expect(press(at), isFalse, reason: 'only for a moment');
      await later(800);
    });
  });

  group('while working', () {
    testWidgets('a button stays a button and keeps the keyboard', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final busy = ValueNotifier(false);
      addTearDown(busy.dispose);
      var taps = 0;
      var cancelled = 0;
      await pumpUi(
        tester,
        _page(
          ValueListenableBuilder(
            valueListenable: busy,
            builder: (context, loading, _) => Column(
              children: [
                MilaButton(
                  label: 'Cancel this date',
                  variant: MilaButtonVariant.destructiveText,
                  onPressed: () => cancelled++,
                ),
                MilaButton(
                  label: 'Choose this time',
                  loading: loading,
                  onPressed: () => taps++,
                ),
              ],
            ),
          ),
        ),
      );
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      final on = FocusManager.instance.primaryFocus;

      busy.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(FocusManager.instance.primaryFocus, on);
      final working = tester.getSemantics(find.byType(FilledButton));
      expect(
        working,
        isSemantics(
          label: 'Choose this time',
          isButton: true,
          isFocused: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );
      // A role of the spinner's would take the button's place in a browser.
      expect(working.role, SemanticsRole.none);
      expect(find.semantics.byLabel('Choose this time'), findsOne);
      // Nothing happens to a second press, here or next door.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 300));
      expect((taps, cancelled), (0, 0));
      semantics.dispose();
    });
  });

  group('entry', () {
    testWidgets('a pasted code fills the six places once', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final done = <String>[];
      await pumpUi(
        tester,
        _page(
          CodeField(
            controller: controller,
            label: 'Code',
            onCompleted: done.add,
          ),
        ),
      );
      expect(find.byType(EditableText), findsOneWidget);
      await tester.enterText(find.byType(EditableText), '48-29 1347');
      await tester.pump();
      expect(controller.text, '482913');
      expect(done, ['482913']);
      for (final digit in ['4', '8', '2', '9', '1', '3']) {
        expect(find.text(digit), findsOneWidget);
      }
    });

    testWidgets('a mobile number is grouped five and five', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await pumpUi(
        tester,
        _page(PhoneField(controller: controller, label: 'Mobile')),
      );
      // Pasted with the country code.
      await tester.enterText(find.byType(EditableText), '+91 98450 12345');
      expect(controller.text, '98450 12345');
      expect(PhoneField.digitsOf(controller.text), '9845012345');
      // An eleventh digit is not taken.
      await tester.enterText(find.byType(EditableText), '98450 123456');
      expect(controller.text, '98450 12345');
    });

    // People write their number the way they say it.
    for (final written in [
      '+919820000101',
      '+91 98200 00101',
      '09820000101',
      '919820000101',
      '9820000101',
    ]) {
      testWidgets('a mobile number typed as $written', (tester) async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await pumpUi(
          tester,
          _page(PhoneField(controller: controller, label: 'Mobile')),
        );
        await tester.showKeyboard(find.byType(EditableText));
        // One key at a time, each added to what the field shows by then.
        for (final key in written.split('')) {
          final text = '${controller.text}$key';
          tester.testTextInput.updateEditingValue(
            TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            ),
          );
          await tester.pump();
        }
        expect(controller.text, '98200 00101');
      });
    }

    testWidgets('a number that starts 91 is still a number', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await pumpUi(
        tester,
        _page(PhoneField(controller: controller, label: 'Mobile')),
      );
      await tester.enterText(find.byType(EditableText), '9198200001');
      expect(controller.text, '91982 00001');
    });

    testWidgets('a counter warns past the limit', (tester) async {
      await pumpUi(
        tester,
        _page(
          const CounterText(
            count: 41,
            max: 40,
            semanticLabel: '41 of 40 characters',
          ),
        ),
      );
      final text = tester.widget<Text>(find.text('41 / 40'));
      expect(text.style!.color, MilaPalette.light.danger);
      expect(find.bySemanticsLabel('41 of 40 characters'), findsOneWidget);
    });
  });

  group('choices', () {
    const options = [
      PickerOption(value: 'en', label: 'English'),
      PickerOption(value: 'hi', label: 'Hindi'),
      PickerOption(value: 'kn', label: 'Kannada'),
    ];

    testWidgets('a picker searches and confirms several', (tester) async {
      Set<String>? chosen;
      await pumpUi(
        tester,
        _page(
          SizedBox(
            height: 600,
            child: PickerSheet(
              title: 'Languages',
              options: options,
              selected: const {'en'},
              multiple: true,
              searchLabel: 'Search',
              emptyLabel: 'Nothing found',
              doneLabel: 'Done',
              onDone: (v) => chosen = v,
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(EditableText), 'kan');
      await tester.pump();
      expect(find.text('Kannada'), findsOneWidget);
      expect(find.text('Hindi'), findsNothing);
      await tester.tap(find.text('Kannada'));
      await tester.enterText(find.byType(EditableText), 'zzz');
      await tester.pump();
      expect(find.text('Nothing found'), findsOneWidget);
      await tester.tap(find.text('Done'));
      expect(chosen, {'en', 'kn'});
    });

    testWidgets('a single choice closes at once', (tester) async {
      Set<String>? chosen;
      await pumpUi(
        tester,
        _page(
          SizedBox(
            height: 600,
            child: PickerSheet(
              title: 'Area',
              options: options,
              selected: const {},
              searchLabel: 'Search',
              emptyLabel: 'Nothing found',
              onDone: (v) => chosen = v,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Hindi'));
      expect(chosen, {'hi'});
    });

    testWidgets('large answers look open to choosing', (tester) async {
      await pumpUi(
        tester,
        _page(
          BigChoice(
            options: const ['Yes', 'No'],
            selected: 0,
            onSelected: (_) {},
          ),
        ),
      );
      // Each in full ink with its own ring, chosen or not.
      final colors = tester.element(find.byType(BigChoice)).colors;
      for (final option in ['Yes', 'No']) {
        expect(tester.widget<Text>(find.text(option)).style!.color, colors.ink);
      }
      expect(find.byType(MilaRadio), findsNWidgets(2));
    });

    testWidgets('toggles report changes and their state', (tester) async {
      final semantics = tester.ensureSemantics();
      var weight = PreferenceWeight.must;
      var on = false;
      var checked = false;
      int? radio;
      var chip = false;
      await pumpUi(
        tester,
        _page(
          StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                MustNiceToggle(
                  value: weight,
                  mustLabel: 'Must',
                  niceLabel: 'Nice',
                  onChanged: (v) => setState(() => weight = v),
                ),
                SwitchRow(
                  title: 'News',
                  value: on,
                  onChanged: (v) => setState(() => on = v),
                ),
                CheckRow(
                  title: 'Block',
                  checked: checked,
                  onChanged: (v) => setState(() => checked = v),
                ),
                RadioRow(
                  title: 'Too far',
                  selected: radio == 1,
                  onTap: () => setState(() => radio = 1),
                ),
                MilaChip(
                  label: 'Cooking',
                  selected: chip,
                  onSelected: (v) => setState(() => chip = v),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Nice'));
      await tester.tap(find.text('News'));
      await tester.tap(find.text('Block'));
      await tester.tap(find.text('Too far'));
      await tester.tap(find.text('Cooking'));
      await settle(tester);
      expect(weight, PreferenceWeight.nice);
      expect((on, checked, radio, chip), (true, true, 1, true));
      expect(
        tester.getSemantics(find.bySemanticsLabel('News')),
        isSemantics(hasToggledState: true, isToggled: true),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Too far')),
        isSemantics(
          hasCheckedState: true,
          isChecked: true,
          isInMutuallyExclusiveGroup: true,
        ),
      );
      // Choose all that fit: a checkbox, not a button that may be "current".
      expect(
        tester.getSemantics(find.bySemanticsLabel('Cooking')),
        isSemantics(hasCheckedState: true, isChecked: true),
      );
      semantics.dispose();
    });
  });

  group('sheets', () {
    Future<Future<String?>> open(WidgetTester tester) async {
      late Future<String?> result;
      await pumpUi(
        tester,
        _page(
          Builder(
            builder: (context) => MilaButton(
              label: 'Open',
              onPressed: () {
                result = showMilaSheet<String>(
                  context,
                  closeLabel: 'Close',
                  builder: (context) => MilaSheet(
                    title: 'A sheet',
                    primaryAction: MilaButton(
                      label: 'Choose',
                      onPressed: () => Navigator.of(context).pop('chosen'),
                    ),
                    child: const MilaField(hintText: 'Note'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await settle(tester);
      // The caller awaits the answer itself, once the sheet has closed.
      // ignore: async_return_with_no_await
      return result;
    }

    testWidgets('returns what it is popped with', (tester) async {
      final result = await open(tester);
      await tester.tap(find.text('Choose'));
      await settle(tester);
      expect(await result, 'chosen');
    });

    testWidgets('closes on the dimmed area', (tester) async {
      await open(tester);
      await tester.tapAt(const Offset(10, 60));
      await settle(tester);
      expect(find.text('A sheet'), findsNothing);
    });

    testWidgets('a short pull springs back, a long one closes', (tester) async {
      await open(tester);
      await tester.drag(find.text('A sheet'), const Offset(0, 40));
      await settle(tester);
      expect(find.text('A sheet'), findsOneWidget);
      await tester.drag(find.text('A sheet'), const Offset(0, 400));
      await settle(tester);
      expect(find.text('A sheet'), findsNothing);
    });

    testWidgets('a sheet page has its own route and back closes only it', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      var showSheet = true;
      await pumpUi(
        tester,
        StatefulBuilder(
          builder: (context, setState) => Navigator(
            key: navigator,
            onDidRemovePage: (page) {
              if (page.name == 'sheet') setState(() => showSheet = false);
            },
            pages: [
              const MaterialPage<void>(
                name: 'page',
                child: Scaffold(body: Text('Behind')),
              ),
              if (showSheet)
                const SheetPage<void>(
                  name: 'sheet',
                  closeLabel: 'Close',
                  child: MilaSheet(title: 'Routed', child: SizedBox()),
                ),
            ],
          ),
        ),
      );
      expect(find.text('Routed'), findsOneWidget);
      await navigator.currentState!.maybePop();
      await settle(tester);
      expect(find.text('Routed'), findsNothing);
      expect(find.text('Behind'), findsOneWidget);
      expect(showSheet, isFalse);
    });
  });

  group('states', () {
    Widget view(String? data, String? error, VoidCallback retry) => _page(
      SizedBox(
        height: 400,
        child: AsyncView<String>(
          data: data,
          errorMessage: error,
          staleMessage: 'Offline copy',
          retryLabel: 'Try again',
          onRetry: retry,
          loading: const SkeletonRows(semanticLabel: 'Loading'),
          builder: (context, value) => Text(value),
        ),
      ),
    );

    testWidgets('loading, failure, data and stale data', (tester) async {
      var retried = 0;
      await pumpUi(tester, view(null, null, () {}));
      // The skeleton waits a moment, so that fast answers do not flash it.
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pumpWidget(uiApp(view(null, 'Broken', () => retried++)));
      await tester.tap(find.text('Try again'));
      expect(retried, 1);
      await tester.pumpWidget(uiApp(view('Words', null, () {})));
      expect(find.text('Words'), findsOneWidget);
      expect(find.text('Offline copy'), findsNothing);
      await tester.pumpWidget(uiApp(view('Words', 'Broken', () {})));
      await settle(tester);
      expect(find.text('Words'), findsOneWidget);
      expect(find.text('Offline copy'), findsOneWidget);
    });

    testWidgets('a picture that fails can be tried again', (tester) async {
      final semantics = tester.ensureSemantics();
      final picture = _Flaky(1);
      await pumpUi(
        tester,
        _page(
          SizedBox(
            height: 200,
            child: MilaImage(
              image: picture,
              initial: 'Aarav',
              retryLabel: 'Retry photo',
            ),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('A'), findsOneWidget);
      expect(find.bySemanticsLabel('Retry photo'), findsOneWidget);
      await tester.tap(find.text('A'));
      await settle(tester);
      expect(find.text('A'), findsNothing);
      expect(picture.loads, 2);
      semantics.dispose();
    });

    testWidgets('entrances are skipped when motion is reduced', (tester) async {
      useDevice(tester, phone);
      await tester.pumpWidget(
        uiApp(
          _page(const Rise(index: 3, child: Text('Now'))),
          reducedMotion: true,
        ),
      );
      final opacity = tester.widget<FadeTransition>(
        find
            .ancestor(
              of: find.text('Now'),
              matching: find.byType(FadeTransition),
            )
            .first,
      );
      expect(opacity.opacity.value, 1);
    });
  });

  group('introductions', () {
    testWidgets('swiping moves on and the actions name who they mean', (
      tester,
    ) async {
      final seen = <int>[];
      final passed = <int>[];
      final opened = <int>[];
      await pumpUi(
        tester,
        Scaffold(
          body: IntroStory(
            intros: introCards,
            passLabel: 'Pass',
            onIndexChanged: seen.add,
            onPass: passed.add,
            onSeeProfile: opened.add,
          ),
        ),
      );
      await tester.tap(find.text('Pass'));
      await tester.drag(find.byType(PageView), const Offset(-300, 0));
      await settle(tester);
      expect(seen, [1]);
      await tester.tap(find.text("See Kabir's profile"));
      expect(passed, [0]);
      expect(opened, [1]);
    });

    testWidgets('after an answer the status replaces pass', (tester) async {
      await pumpUi(
        tester,
        Scaffold(
          body: IntroStory(
            intros: const [
              IntroCard(
                name: 'Aarav',
                image: null,
                imageLabel: 'Photo',
                profileLabel: 'See profile',
                status: 'You said yes.',
              ),
            ],
            passLabel: 'Pass',
            onPass: (_) {},
            onSeeProfile: (_) {},
          ),
        ),
      );
      expect(find.text('You said yes.'), findsOneWidget);
      expect(find.text('Pass'), findsNothing);
    });
  });

  group('profile', () {
    testWidgets('each yes says what it is for', (tester) async {
      final liked = <String>[];
      var back = 0;
      var more = 0;
      await pumpUi(
        tester,
        Scaffold(
          body: ProfileView(
            data: profileData,
            yesLabel: 'Yes to this',
            whyLabel: 'Why you two',
            onYes: (item) => liked.add(item.id),
            onBack: () => back++,
            backLabel: 'Back',
            onMore: () => more++,
            moreLabel: 'More',
          ),
        ),
      );
      await tester.tap(find.byTooltip('Back').first);
      await tester.tap(find.byTooltip('More').first);
      expect((back, more), (1, 1));
      // Mid-screen, clear of the bars above and below.
      await Scrollable.ensureVisible(
        tester.element(find.text('Yes to this').first),
        alignment: 0.5,
      );
      await settle(tester);
      await tester.tap(find.text('Yes to this').first);
      expect(liked, ['sunday']);
      await tester.ensureVisible(find.text('Shows when Aarav says yes'));
      await settle(tester);
      expect(find.text('Shows when Aarav says yes'), findsOneWidget);
    });

    for (final device in [phone, landscape, tablet]) {
      testWidgets('is a whole page by itself, $device', (tester) async {
        // No scaffold around it, as the screens use it.
        await pumpUi(
          tester,
          const ProfileView(data: profileData),
          device: device,
        );
        // Words with no surface under them get the framework's underline.
        expect(
          tester
              .widgetList<RichText>(find.byType(RichText))
              .where(
                (w) => w.text.style?.decoration == TextDecoration.underline,
              ),
          isEmpty,
        );
      });
    }

    testWidgets('a preview offers no yes', (tester) async {
      await pumpUi(
        tester,
        const Scaffold(body: ProfileView(data: profileData)),
      );
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -700),
      );
      await settle(tester);
      expect(find.byType(YesToThisLink), findsNothing);
    });

    testWidgets('once the hero scrolls away a bar keeps the way back', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await pumpUi(tester, profileScreen(controller: controller));
      expect(find.bySemanticsLabel('Aarav'), findsNothing);
      controller.jumpTo(900);
      await settle(tester);
      final bar = find.descendant(
        of: find.byType(CollapsingHeader),
        matching: find.text('Aarav'),
      );
      expect(bar.hitTestable(), findsOneWidget);
      semantics.dispose();
    });
  });

  group('navigation', () {
    testWidgets('tabs report taps and which is open', (tester) async {
      final semantics = tester.ensureSemantics();
      final taps = <int>[];
      await pumpUi(
        tester,
        Scaffold(
          bottomNavigationBar: MilaTabBar(
            tabs: tabs,
            currentIndex: 0,
            onTap: taps.add,
          ),
        ),
      );
      await tester.tap(find.text('Events'));
      expect(taps, [2]);
      expect(
        tester.getSemantics(find.text('Intros')),
        isSemantics(hasSelectedState: true, isSelected: true),
      );
      expect(find.bySemanticsLabel(RegExp('Unread')), findsOneWidget);
      semantics.dispose();
    });
  });

  group('headings', () {
    testWidgets('large text does not break a word', (tester) async {
      await pumpUi(
        tester,
        _page(const MilaHeading(title: 'Notifications')),
        device: oldAndroid,
        textScale: 2,
      );
      final lines = tester
          .renderObject<RenderParagraph>(find.text('Notifications'))
          .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 13),
          )
          .map((box) => box.top)
          .toSet();
      expect(lines, hasLength(1));
    });
  });

  group('icons', () {
    test('every icon parses and stays on its 24 grid', () {
      expect(MilaIcons.all, isNotEmpty);
      for (final MapEntry(key: name, value: icon) in MilaIcons.all.entries) {
        final bounds = parseSvgPath(icon.path).getBounds();
        // Bounds take in the arcs' control points, a little outside.
        expect(bounds.left, greaterThanOrEqualTo(-0.5), reason: name);
        expect(bounds.top, greaterThanOrEqualTo(-0.5), reason: name);
        expect(bounds.right, lessThanOrEqualTo(24.5), reason: name);
        expect(bounds.bottom, lessThanOrEqualTo(24.5), reason: name);
        expect(bounds.longestSide, greaterThan(8), reason: name);
      }
    });

    test('a path command outside the subset is refused', () {
      expect(() => parseSvgPath('M0 0 Q1 1 2 2'), throwsFormatException);
    });
  });
}

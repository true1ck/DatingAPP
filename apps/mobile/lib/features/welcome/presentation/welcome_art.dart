import 'package:material_ui/material_ui.dart';

/// The brand artwork: two cups on a cafe table at dusk. A drawing, because the
/// app shows no pictures of people who are not on it.
class WelcomeArt extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/brand/welcome.webp',
    fit: BoxFit.cover,
    width: double.infinity,
    height: double.infinity,
    // The table, when a wide picture has to lose some of the height.
    alignment: const Alignment(0, 0.1),
    excludeFromSemantics: true,
  );
}

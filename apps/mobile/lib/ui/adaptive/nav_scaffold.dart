import 'package:material_ui/material_ui.dart';
import 'package:mila/ui/adaptive/rail.dart';
import 'package:mila/ui/adaptive/window.dart';
import 'package:mila/ui/components/tab_bar.dart';
import 'package:mila/ui/tokens/shape.dart';

/// The four-tab frame: a bottom bar on phones, a rail on wide or short
/// windows. The page keeps its state when the window changes between them.
class MilaNavScaffold extends StatefulWidget {
  const new({
    required this.tabs,
    required this.currentIndex,
    required this.onTap,
    required this.child,
    this.dark = false,
    super.key,
  });

  final List<MilaTab> tabs;
  final int currentIndex;
  final ValueChanged<int> onTap;
  final Widget child;

  /// True while the page under the bar is a photo screen.
  final bool dark;

  @override
  State<MilaNavScaffold> createState() => _MilaNavScaffoldState();
}

class _MilaNavScaffoldState extends State<MilaNavScaffold> {
  final GlobalKey _page = GlobalKey(debugLabel: 'tab page');

  @override
  Widget build(BuildContext context) {
    final window = MilaWindow.of(context);
    final child = KeyedSubtree(key: _page, child: widget.child);
    if (!window.rail) {
      return Scaffold(
        // The bar is translucent, so pages run underneath it. Their bottom
        // safe area includes its height.
        extendBody: true,
        resizeToAvoidBottomInset: false,
        body: child,
        bottomNavigationBar: MilaTabBar(
          tabs: widget.tabs,
          currentIndex: widget.currentIndex,
          onTap: widget.onTap,
          dark: widget.dark,
        ),
      );
    }
    final data = MediaQuery.of(context);
    final rail = MilaSizes.rail + data.padding.left;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Row(
        textDirection: TextDirection.ltr,
        children: [
          SizedBox(
            width: rail,
            child: MilaRail(
              tabs: widget.tabs,
              currentIndex: widget.currentIndex,
              onTap: widget.onTap,
              dark: widget.dark,
            ),
          ),
          Expanded(
            child: MediaQuery(
              data: MilaSubWindow.dataFor(
                data,
                Rect.fromLTRB(rail, 0, data.size.width, data.size.height),
              ),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

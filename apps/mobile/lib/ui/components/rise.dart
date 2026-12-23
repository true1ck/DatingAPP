import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mila/ui/tokens/motion.dart';

/// The entrance of headlines and photos: rises 18 px and fades in. Items with
/// a higher [index] start later. Shows at once when motion is reduced.
class Rise extends StatefulWidget {
  const new({required this.child, this.index = 0, super.key});

  final Widget child;
  final int index;

  @override
  State<Rise> createState() => _RiseState();
}

class _RiseState extends State<Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: MilaMotion.rise,
  );
  late final Animation<double> _progress = CurvedAnimation(
    parent: _controller,
    curve: MilaMotion.curve,
  );
  Timer? _delay;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MilaMotion.reduced(context)) {
      _controller.value = 1;
    } else if (widget.index == 0) {
      _controller.forward();
    } else {
      _delay = Timer(MilaMotion.stagger * widget.index, _controller.forward);
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _progress,
    builder: (context, child) => Opacity(
      opacity: _progress.value,
      alwaysIncludeSemantics: true,
      child: Transform.translate(
        offset: Offset(0, MilaMotion.riseOffset * (1 - _progress.value)),
        child: child,
      ),
    ),
    child: widget.child,
  );
}

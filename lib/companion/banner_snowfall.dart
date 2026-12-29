import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Keeps the decoration off the opening animation and off beneath it.
class BannerSnowfallScope extends InheritedWidget {
  const BannerSnowfallScope({
    super.key,
    required this.enabled,
    required super.child,
  });

  final bool enabled;

  static bool isEnabled(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<BannerSnowfallScope>()
          ?.enabled ??
      false;

  @override
  bool updateShouldNotify(BannerSnowfallScope oldWidget) =>
      enabled != oldWidget.enabled;
}

/// Each flake moves at paint time. The decorative ticker runs only while the
/// banner is on screen and the route is active.
class BannerSnowfall extends StatefulWidget {
  const BannerSnowfall({super.key});

  @override
  State<BannerSnowfall> createState() => _BannerSnowfallState();
}

class _BannerSnowfallState extends State<BannerSnowfall>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _time = ValueNotifier(Duration.zero);
  late final Ticker _ticker;
  Duration _previous = Duration.zero;
  ScrollPosition? _scroll;
  bool _foreground = true;
  bool _enabled = true;
  bool _checkScheduled = false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _foreground =
        binding.lifecycleState == null ||
        binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
    _ticker = createTicker((elapsed) => _time.value = _previous + elapsed);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (_scroll != position) {
      _scroll?.removeListener(_checkAfterLayout);
      _scroll = position;
      _scroll?.addListener(_checkAfterLayout);
    }
    if (!_enabled) _stop();
    _checkAfterLayout();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _stop();
    _checkAfterLayout();
  }

  @override
  void didChangeMetrics() => _checkAfterLayout();

  void _checkAfterLayout() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (!mounted) return;
      if (!_enabled || !_foreground || !_intersectsViewport()) {
        _stop();
      } else if (!_ticker.isActive) {
        _ticker.start();
      }
    });
  }

  bool _intersectsViewport() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final viewport = RenderAbstractViewport.maybeOf(box);
    final viewportBox = viewport as RenderObject?;
    if (viewportBox is! RenderBox || !viewportBox.hasSize) return true;
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(viewportBox),
      Offset.zero & box.size,
    );
    return bounds.overlaps(Offset.zero & viewportBox.size);
  }

  void _stop() {
    if (!_ticker.isActive) return;
    _previous = _time.value;
    _ticker.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_checkAfterLayout);
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: Flow(
          delegate: _FlakeFlow(_time),
          children: [
            for (var i = 0; i < 22; i++)
              SizedBox.square(
                dimension: 1.7 + (i % 4) * .57,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i.isEven
                        ? const Color(0xff829eab)
                        : const Color(0xffa9b9be),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _FlakeFlow extends FlowDelegate {
  _FlakeFlow(this.time) : super(repaint: time);
  final ValueListenable<Duration> time;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      constraints.loosen();

  @override
  void paintChildren(FlowPaintingContext context) {
    final seconds = time.value.inMicroseconds / Duration.microsecondsPerSecond;
    final fadeIn = Curves.easeOut.transform((seconds / .62).clamp(0.0, 1.0));
    for (var i = 0; i < context.childCount; i++) {
      final depth = i % 4;
      final travel = (i * .618 + seconds * (.13 + depth * .027)) % 1;
      final lateral = .026 + (i * 37 % 100) / 106;
      final x =
          context.size.width * lateral +
          math.sin(i + seconds * (1.15 + depth * .16)) * (3 + depth);
      final y = context.size.height * (.02 + .9 * travel);
      final edge = math.min(1.0, math.min(travel / .14, (1 - travel) / .22));
      final opacity = fadeIn * edge * (.46 + depth * .06);
      if (opacity <= 0) continue;
      context.paintChild(
        i,
        transform: Matrix4.translationValues(x, y, 0),
        opacity: opacity,
      );
    }
  }

  @override
  bool shouldRepaint(_FlakeFlow oldDelegate) => oldDelegate.time != time;
}

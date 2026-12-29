import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'banner_snowfall.dart';
import 'christmas_cels.dart';
import 'christmas_scene.dart';
import 'character_motion.dart';

double sceneCue(double time, double start, double end) => Curves.easeInOutCubic
    .transform(((time - start) / (end - start)).clamp(0.0, 1.0));

CharacterPose actingPose(double seconds, Offset gaze, double blink) =>
    (phase: seconds * 2.6, blink: blink, gaze: gaze, alert: .72, warmth: .32);

/// Only paints the opening during playback. Its destination belongs to the
/// visible screen, either access or the authenticated Home tab.
class CalicoOpening extends StatefulWidget {
  const CalicoOpening({
    super.key,
    required this.banner,
    required this.child,
    this.autoplay = false,
    this.replay = 0,
    this.onPlayingChanged,
  });

  final GlobalKey banner;
  final Widget child;
  final bool autoplay;
  final int replay;
  final ValueChanged<bool>? onPlayingChanged;

  @override
  State<CalicoOpening> createState() => _CalicoOpeningState();
}

class _CalicoOpeningState extends State<CalicoOpening>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _stage = GlobalKey();
  late final _intro = AnimationController(
    vsync: this,
    duration: christmasDuration,
  );
  bool _playing = false;
  bool _started = false;
  bool _reduced = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _intro.addStatusListener((status) {
      if (status == AnimationStatus.completed) _finish();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      _intro.stop();
      _playing = false;
    } else if (!_started && widget.autoplay) {
      _play();
    }
    _started = true;
  }

  @override
  void didUpdateWidget(CalicoOpening oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_reduced && widget.replay != oldWidget.replay) _play();
  }

  void _play() {
    _playing = true;
    widget.onPlayingChanged?.call(true);
    _intro.forward(from: 0);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _finish();
  }

  void _finish() {
    if (!_playing) return;
    _intro.stop();
    widget.onPlayingChanged?.call(false);
    setState(() => _playing = false);
  }

  Rect? _destination() {
    final stage = _stage.currentContext?.findRenderObject();
    final banner = widget.banner.currentContext?.findRenderObject();
    if (stage is! RenderBox || banner is! RenderBox || !banner.hasSize) {
      return null;
    }
    return banner.localToGlobal(Offset.zero, ancestor: stage) & banner.size;
  }

  @override
  void dispose() {
    if (_playing) widget.onPlayingChanged?.call(false);
    WidgetsBinding.instance.removeObserver(this);
    _intro.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    key: _stage,
    fit: StackFit.expand,
    children: [
      ExcludeFocus(
        excluding: _playing,
        child: ExcludeSemantics(
          excluding: _playing,
          child: IgnorePointer(
            ignoring: _playing,
            child: BannerSnowfallScope(
              enabled: !_playing && !_reduced,
              child: widget.child,
            ),
          ),
        ),
      ),
      if (_playing)
        AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.dark,
          child: FadeTransition(
            opacity: Tween<double>(
              begin: 1,
              end: 0,
            ).animate(_intro.drive(CurveTween(curve: const Interval(.958, 1)))),
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: ChristmasScene(
                      clock: _intro,
                      destination: _destination,
                      surface: Theme.of(context).scaffoldBackgroundColor,
                    ),
                  ),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _finish,
                ),
                FadeTransition(
                  opacity: _intro
                      .drive(CurveTween(curve: const Interval(.68, .75)))
                      .drive(Tween<double>(begin: 1, end: 0)),
                  child: SafeArea(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: TextButton(
                          style: TextButton.styleFrom(
                            textStyle: const TextStyle(
                              fontFamily: 'Bricolage',
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                            foregroundColor: const Color(0xff275242),
                          ),
                          onPressed: _finish,
                          child: const Text('Skip intro'),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

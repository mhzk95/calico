import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'christmas_cels.dart';
import 'calico_painter.dart';
import 'calico_scene.dart';

enum CalicoAction {
  wave,
  celebrate,
  nod,
  wink,
  bow,
  inspect,
  answer,
  retry,
  receipt,
}

/// A local, finite animation. There is no app-wide overlay or visit timer.
class CalicoCompanion extends StatefulWidget {
  const CalicoCompanion({
    super.key,
    this.greeting,
    this.festive = false,
    this.interactive = true,
  });

  final CalicoAction? greeting;
  final bool festive;
  final bool interactive;
  static const festiveBounds = Rect.fromLTWH(18, -48, 148, 115);

  @override
  State<CalicoCompanion> createState() => CalicoCompanionState();
}

class CalicoCompanionState extends State<CalicoCompanion>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
    value: 1,
  );
  CalicoAction _action = CalicoAction.wave;
  @visibleForTesting
  CalicoAction? get activeAction => _clock.isAnimating ? _action : null;

  bool _started = false;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      if (!_started && widget.greeting != null) _action = widget.greeting!;
      _clock.value = 1;
    } else if (!_started && widget.greeting != null) {
      _action = widget.greeting!;
      _clock.forward(from: 0);
    }
    _started = true;
  }

  void react(CalicoAction action) {
    if (_reduced) return;
    setState(() => _action = action);
    _clock.forward(from: 0);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final art = RepaintBoundary(
      child: CustomPaint(
        painter: _Pose(_clock, _action, widget.festive),
        size: Size.infinite,
      ),
    );
    if (_reduced || !widget.interactive) return art;
    return Semantics(
      container: true,
      button: true,
      label: 'Wave to Calico',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => react(CalicoAction.wave),
        child: art,
      ),
    );
  }
}

class _Pose extends CustomPainter {
  _Pose(this.clock, this.action, this.festive) : super(repaint: clock);
  final Animation<double> clock;
  final CalicoAction action;
  final bool festive;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final p = clock.value;
    double cue(double start, double end) => sceneCue(p, start, end);
    final ease = cue(.04, .25) - cue(.68, 1);
    final beat = cue(.03, .17) - cue(.17, .34);
    final settle = cue(.42, .54) - cue(.54, .75);
    final pulse = math.sin(p * math.pi * 5) * ease;
    double lift = 0,
        arms = 0,
        wave = 0,
        tilt = 0,
        nod = 0,
        blink = 0,
        wink = 0,
        joy = 0,
        listen = 0,
        ears = 0;
    double receipt = 0;
    var gaze = const Offset(.57, .09);
    switch (action) {
      case CalicoAction.wave:
        wave = 1.48 * ease + .54 * pulse;
        tilt = -.16 * ease;
        wink = cue(.23, .32) - cue(.48, .65);
        joy = .7 * ease;
      case CalicoAction.celebrate:
        final flight = ((p - .17) / .32).clamp(0.0, 1.0);
        lift = 4 * flight * (1 - flight) * 10;
        arms = 1.38 * ease + .23 * pulse;
        nod = beat + .82 * settle;
        blink = cue(.18, .27) - cue(.52, .68);
        joy = ease;
      case CalicoAction.nod:
        nod = .96 * beat + .62 * settle;
        blink = cue(.08, .17) - cue(.2, .32);
        arms = -.35 * ease;
        joy = .58 * ease;
      case CalicoAction.wink:
        tilt = .19 * ease;
        wave = 1.05 * ease;
        wink = cue(.12, .28) - cue(.52, .75);
        joy = ease;
      case CalicoAction.bow:
        nod = 1.04 * ease;
        arms = -.52 * ease;
        blink = cue(.13, .28) - cue(.51, .70);
        ears = .26 * ease;
      case CalicoAction.inspect:
        tilt = .21 * ease;
        listen = .54 * beat;
        gaze = Offset(.57 - 1.35 * ease + 1.48 * settle, .09 + .65 * ease);
        arms = .30 * ease;
      case CalicoAction.answer:
        tilt = -.12 * ease;
        listen = .38 * beat;
        nod = .63 * settle;
        wave = 1.25 * ease;
        joy = .76 * ease;
        gaze = Offset(.57 - 1.45 * ease, .09);
      case CalicoAction.retry:
        tilt = -.22 * ease;
        ears = .44 * ease;
        blink = cue(.12, .19) - cue(.24, .36);
        gaze = Offset(.57, .09 + .64 * ease);
      case CalicoAction.receipt:
        final raise = cue(.06, .33) - cue(.62, .95);
        receipt = .45 + .55 * raise;
        arms = .40 + .92 * receipt;
        nod = .48 * beat + .27 * settle;
        tilt = .17 * beat - .10 * raise;
        gaze = Offset(.12, .22 + .78 * raise);
        blink = cue(.55, .61) - cue(.61, .69);
        joy = .30 + .36 * settle;
    }
    if (festive) {
      const bounds = CalicoCompanion.festiveBounds;
      final unit = size.width / bounds.width;
      canvas.save();
      canvas.scale(unit);
      canvas.translate(-bounds.left, -bounds.top);
      paintChristmasCalico(
        canvas,
        christmasRest,
        greet: wave.clamp(0.0, 1.0),
        concern: action == CalicoAction.retry ? ease : nod.clamp(0.0, 1.0),
        wink: wink + blink,
      );
      canvas.restore();
      return;
    }
    final unit = size.shortestSide / 170;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(unit);
    canvas.translate(70 - 85, 155 - 85);
    canvas.translate(0, -lift);
    canvas.scale(-1, 1);
    paintLotusCalico(
      canvas,
      actingPose(5.98, gaze, blink),
      secondBlink: blink + wink,
      pawLift: arms,
      wave: wave,
      tailLift: .82 * ease + .38 * pulse,
      compression: nod * .54,
      nod: nod,
      tilt: tilt - .06,
      listen: listen,
      ears: ears,
      surprise: 0,
      relief: joy,
      swing: .32 * pulse,
    );
    if (action == CalicoAction.receipt) {
      canvas.save();
      canvas.translate(4, -31 - receipt * 23);
      canvas.rotate(-.13 + .15 * receipt);
      final slip = Path()
        ..moveTo(-13, -15)
        ..lineTo(13, -15)
        ..lineTo(13, 16)
        ..lineTo(7, 12)
        ..lineTo(1, 16)
        ..lineTo(-5, 12)
        ..lineTo(-13, 16)
        ..close();
      canvas.drawPath(slip, Paint()..color = const Color(0xffffe2c5));
      canvas.drawPath(
        slip,
        Paint()
          ..color = const Color(0xff221d23)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeJoin = StrokeJoin.round,
      );
      final line = Paint()
        ..color = const Color(0xff9267ec)
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(const Offset(-7, -7), const Offset(6, -7), line);
      canvas.drawLine(const Offset(-7, 0), const Offset(2, 0), line);
      canvas.restore();
    }
    if (action == CalicoAction.celebrate && ease > 0) {
      for (final side in [-1.0, 1.0]) {
        final star = Offset(side * 54, -72 - 38 * p);
        canvas.save();
        canvas.translate(star.dx, star.dy);
        canvas.scale(1.1 * ease);
        canvas.drawPath(
          Path()
            ..moveTo(0, -13)
            ..quadraticBezierTo(1, -1, 9, 0)
            ..quadraticBezierTo(1, 1, 0, 13)
            ..quadraticBezierTo(-1, 1, -9, 0)
            ..quadraticBezierTo(-1, -1, 0, -13),
          Paint()..color = const Color(0xffffcb45),
        );
        canvas.restore();
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Pose oldDelegate) =>
      oldDelegate.clock != clock ||
      oldDelegate.action != action ||
      oldDelegate.festive != festive;
}

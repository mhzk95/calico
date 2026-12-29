import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'christmas_cels.dart';

const _paper = Color(0xfffff9ef);
const _green = Color(0xff1d5946);
const _gold = Color(0xffb67b29);

({Offset origin, double unit}) christmasProjection(Rect banner) {
  final unit = math.min(banner.width * .39 / 210, banner.height / 176);
  return (
    origin: Offset(
      banner.left + banner.width * .69,
      banner.center.dy - 5 * unit,
    ),
    unit: unit,
  );
}

double _cue(double time, double start, double end) => Curves.easeInOutCubic
    .transform(((time - start) / (end - start)).clamp(0.0, 1.0));

({Rect crop, Offset origin, double unit, double framing}) _camera(
  Size size,
  Rect? destination,
  double time,
) {
  final stage = Offset.zero & size;
  final framing = _cue(time, 2.44, 3.41);
  final banner = destination ?? stage;
  final target = christmasProjection(banner);
  final pullback = _cue(time, .20, .74);
  final introUnit = math.min(size.width / 240, size.height / 270);
  return (
    crop: Rect.lerp(stage, banner, framing)!,
    origin: Offset.lerp(
      Offset(size.width * (.44 - .12 * pullback), size.height * .46),
      target.origin,
      framing,
    )!,
    unit:
        introUnit * (1.32 - .32 * pullback) * (1 - framing) +
        target.unit * framing,
    framing: framing,
  );
}

/// The last camera frame and the static banner share exactly one projection.
class ChristmasScene extends CustomPainter {
  const ChristmasScene({this.clock, this.destination, this.surface = _paper})
    : super(repaint: clock);

  final Animation<double>? clock;
  final Color surface;
  final Rect? Function()? destination;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final time = (clock?.value ?? 1) * christmasRest;
    double cue(double start, double end) => _cue(time, start, end);
    final stage = Offset.zero & size;
    final view = _camera(size, time >= 2.44 ? destination?.call() : null, time);
    final crop = view.crop;
    final framing = view.framing;

    final opacity = 1 - cue(3.39, 3.60);
    final fading = clock != null && opacity < 1;
    canvas.save();
    if (clock != null) {
      canvas.drawRect(
        stage,
        Paint()..color = surface.withValues(alpha: 1 - cue(2.72, 3.42)),
      );
      canvas.clipRRect(
        RRect.fromRectAndRadius(crop, Radius.circular(24 * framing)),
      );
      if (fading) {
        canvas.saveLayer(
          crop,
          Paint()..color = Colors.white.withValues(alpha: opacity),
        );
      }
    }
    canvas.drawRect(crop, Paint()..color = _paper);
    canvas.translate(view.origin.dx, view.origin.dy);
    canvas.scale(view.unit);
    _snow(canvas, cue(.35, 1.20), framing);
    final launch = cue(christmasTap, 1.80);
    final preTap = cue(.36, .51) - cue(.51, .75);
    final starY = -57 * launch - 8 * math.sin(math.pi * launch);
    _star(canvas, starY, launch, preTap);

    _tree(canvas, cue(1.43, 2.13), cue(1.90, 2.22));

    canvas.drawOval(
      const Rect.fromLTRB(59, 55, 149, 63),
      Paint()..color = const Color(0x1632272b),
    );
    if (clock != null) paintChristmasCalico(canvas, time);

    if (fading) canvas.restore();
    canvas.restore();
  }

  void _snow(Canvas canvas, double fadeIn, double framing) {
    if (fadeIn == 0) return;
    final ground = Paint()
      ..color = const Color(0xffdfeddf).withValues(alpha: .72 * fadeIn);
    canvas.drawOval(const Rect.fromLTRB(-65, 54, 180, 71), ground);
    final dot = Paint()
      ..color = const Color(0xffb6935e).withValues(alpha: .44 * fadeIn);
    for (final (x, y, r) in [
      (-54.0, -17.0, 1.9),
      (-23.0, -45.0, 1.5),
      (45.0, -45.0, 1.7),
      (124.0, -47.0, 2.0),
      (152.0, 1.0, 1.7),
    ]) {
      canvas.drawCircle(Offset(x, y - 8 * (1 - framing)), r, dot);
    }
    final edge = Paint()
      ..color = const Color(0xff719681).withValues(alpha: .28 * fadeIn)
      ..strokeWidth = .9
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(-47, 63)
        ..quadraticBezierTo(-34, 61, -22, 62),
      edge,
    );
  }

  void _tree(Canvas canvas, double grow, double ribbon) {
    if (grow == 0) return;
    canvas.save();
    canvas.translate(-2, 34);
    canvas.scale(.83 + .17 * grow, grow);
    canvas.translate(0, -34);
    final silhouette = Path()
      ..moveTo(1, -43)
      ..cubicTo(6, -30, 13, -20, 21, -13)
      ..quadraticBezierTo(23, -10, 13, -11)
      ..cubicTo(19, -1, 25, 3, 30, 7)
      ..quadraticBezierTo(32, 10, 20, 9)
      ..cubicTo(24, 16, 30, 22, 37, 25)
      ..quadraticBezierTo(40, 30, 20, 30)
      ..cubicTo(7, 33, -17, 33, -34, 29)
      ..quadraticBezierTo(-38, 28, -34, 24)
      ..cubicTo(-27, 20, -22, 14, -16, 7)
      ..quadraticBezierTo(-29, 9, -27, 5)
      ..cubicTo(-20, -1, -14, -5, -11, -13)
      ..quadraticBezierTo(-21, -12, -18, -16)
      ..cubicTo(-9, -25, -4, -33, 1, -43)
      ..close();

    canvas.drawRRect(
      RRect.fromLTRBR(-4, 27, 6, 42, const Radius.circular(2)),
      Paint()..color = const Color(0xff85623f),
    );
    canvas.drawPath(silhouette, Paint()..color = _green);
    canvas.save();
    canvas.clipPath(silhouette);
    canvas.drawPath(
      Path()
        ..moveTo(1, -47)
        ..quadraticBezierTo(13, -4, 8, 34)
        ..lineTo(45, 38)
        ..lineTo(45, -48)
        ..close(),
      Paint()..color = const Color(0xff2b7058),
    );
    if (ribbon > 0) {
      final gold = const Color(0xffffd27f).withValues(alpha: ribbon);
      final garland = Path()
        ..moveTo(13, -21)
        ..quadraticBezierTo(3, -13, -15, -9)
        ..moveTo(23, -4)
        ..cubicTo(10, 5, -9, 4, -23, 12)
        ..moveTo(33, 15)
        ..quadraticBezierTo(11, 23, -32, 25);
      canvas.drawPath(garland, _stroke(gold, 1.65));
      canvas.drawCircle(const Offset(12, 16), 2.3, Paint()..color = gold);
      canvas.drawCircle(const Offset(-4, -3), 2, Paint()..color = gold);
    }
    canvas.restore();
    canvas.restore();
  }

  Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..style = PaintingStyle.stroke;

  void _star(Canvas canvas, double y, double launch, double wobble) {
    canvas.save();
    canvas.translate(0, y);
    canvas.rotate(launch * math.pi * 2 + .18 * wobble);
    final ray = 1 - launch;
    if (ray > 0) {
      canvas.drawLine(
        const Offset(-10, 0),
        const Offset(10, 0),
        _stroke(_gold.withValues(alpha: ray), 3.6),
      );
      canvas.drawLine(
        const Offset(0, -10),
        const Offset(0, 10),
        _stroke(_gold.withValues(alpha: ray), 3.6),
      );
    }
    if (launch > 0) {
      final star = Path();
      for (var i = 0; i < 10; i++) {
        final p = Offset.fromDirection(
          -math.pi / 2 + i * math.pi / 5,
          i.isEven ? 12 : 5,
        );
        if (i == 0) {
          star.moveTo(p.dx, p.dy);
        } else {
          star.lineTo(p.dx, p.dy);
        }
      }
      canvas.drawPath(
        star..close(),
        Paint()..color = _gold.withValues(alpha: launch),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ChristmasScene oldDelegate) =>
      oldDelegate.clock != clock ||
      oldDelegate.destination != destination ||
      oldDelegate.surface != surface;
}

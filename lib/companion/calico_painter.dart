import 'dart:math' as math;
import 'dart:ui';

import 'character_motion.dart';

const _ink = Color(0xff221d23);
const _dark = Color(0xff44363a);
const _ginger = Color(0xffdd8c61);
const _cream = Color(0xffffe2c5);
const _rose = Color(0xffb96e6b);

void _leg(
  Canvas canvas,
  Offset shoulder,
  Offset elbow,
  Offset ankle,
  Color fur, {
  double width = 13,
  double pawAngle = 0,
  double padOpacity = 0,
}) {
  final limb = Path()
    ..moveTo(shoulder.dx, shoulder.dy)
    ..quadraticBezierTo(elbow.dx, elbow.dy, ankle.dx, ankle.dy);
  canvas.drawPath(limb, _line(_ink, width + 4));
  canvas.drawPath(limb, _line(fur, width));
  canvas.save();
  canvas.translate(ankle.dx, ankle.dy);
  canvas.rotate(pawAngle);
  final paw = Path()
    ..addOval(
      Rect.fromCenter(center: Offset.zero, width: width + 6, height: 13),
    );
  _shape(canvas, paw, _cream);
  if (padOpacity > 0) {
    final color = _rose.withValues(alpha: padOpacity);
    _oval(canvas, const Offset(0, 1), 6, 4, color);
    for (final x in [-4.0, 0.0, 4.0]) {
      _oval(canvas, Offset(x, -2.6), 2.5, 2.1, color);
    }
  }
  if (padOpacity < 1) {
    for (final x in [-2.0, 3.0]) {
      canvas.drawLine(
        Offset(x, 3),
        Offset(x - .45, 5.3),
        _line(_rose.withValues(alpha: .65 * (1 - padOpacity)), 1),
      );
    }
  }
  canvas.restore();
}

void _head(
  Canvas canvas,
  CharacterPose pose,
  Offset gaze,
  double stretch,
  double pet,
  double startled, {
  double? secondBlink,
  double listen = 0,
  double ears = 0,
  double relief = 0,
  double brow = 0,
}) {
  final earTwitch = math.sin(pose.phase * 1.9) * .045 + gaze.dx * .09;
  _ear(
    canvas,
    const Offset(-23, -9),
    -.24 + earTwitch - .14 * stretch - .18 * pet - .55 * startled - ears,
  );
  _ear(
    canvas,
    const Offset(24, -12),
    .25 -
        earTwitch +
        .17 * stretch +
        .13 * pet +
        .55 * startled +
        ears +
        listen,
  );
  final face = Path()
    ..moveTo(-34, -13)
    ..cubicTo(-28, -28, 19, -29, 31, -15)
    ..cubicTo(47, 1, 41, 19, 28, 26)
    ..cubicTo(17, 34, -14, 33, -30, 22)
    ..quadraticBezierTo(-47, 10, -34, -13)
    ..close();
  _shape(canvas, face, _dark);
  canvas.save();
  canvas.clipPath(face);
  canvas.drawPath(
    Path()
      ..moveTo(-46, -3)
      ..cubicTo(-29, -17, -15, -7, -5, -26)
      ..cubicTo(8, -21, 2, -10, 13, -2)
      ..cubicTo(19, 3, 14, 17, 22, 30)
      ..lineTo(-39, 34)
      ..close(),
    Paint()..color = _ginger,
  );
  canvas.drawPath(
    Path()
      ..moveTo(-34, 25)
      ..cubicTo(-25, 12, -13, 17, -2, 13)
      ..quadraticBezierTo(12, 7, 19, 14)
      ..quadraticBezierTo(30, 11, 34, 26)
      ..lineTo(34, 35)
      ..lineTo(-34, 35)
      ..close(),
    Paint()..color = _cream,
  );
  canvas.restore();
  canvas.drawPath(face, _line(_ink, 2.3));

  _eyes(canvas, pose, gaze, pet, startled, secondBlink: secondBlink);
  if (brow > 0) {
    canvas.drawPath(
      Path()
        ..moveTo(-21, -8 - 1.5 * brow)
        ..quadraticBezierTo(-13, -10 - 6 * brow, -4, -8 - 2 * brow)
        ..moveTo(17, -10 - 2 * brow)
        ..quadraticBezierTo(24, -14 - 3 * brow, 30, -9 - 2 * brow),
      _line(_ink.withValues(alpha: .72 * brow.clamp(0.0, 1.0)), 1.65),
    );
  }
  final nose = Path()
    ..moveTo(5, 12)
    ..quadraticBezierTo(11, 9, 17, 11)
    ..quadraticBezierTo(16, 15, 12, 17)
    ..quadraticBezierTo(8, 16, 5, 12)
    ..close();
  _shape(canvas, nose, _rose, width: 1.3);
  if (relief > 0) {
    for (final x in [-14.0, 26.0]) {
      _oval(
        canvas,
        Offset(x, 11),
        12,
        5,
        const Color(0xffff8d8d).withValues(alpha: .77 * relief),
      );
    }
  }
  final smile = 3 + pose.warmth * 3 + 2 * pet + 3 * relief;
  if (startled > 0) {
    _oval(canvas, const Offset(12, 22), 8 * startled, 10 * startled, _ink);
  }
  canvas.drawPath(
    Path()
      ..moveTo(12, 16)
      ..lineTo(12, 20)
      ..quadraticBezierTo(9, 20 + smile, 4, 21)
      ..moveTo(12, 20)
      ..quadraticBezierTo(15, 20 + smile, 20 + 1.7 * relief, 20 - 2.2 * relief),
    _line(_ink, 1.4),
  );
  for (final side in [-1, 1]) {
    final x = side < 0 ? -22.0 : 32.0;
    final whisker = _line(_cream.withValues(alpha: .78), 1.3);
    canvas.drawLine(Offset(x, 14), Offset(x + side * 17, 10), whisker);
    canvas.drawLine(Offset(x, 18), Offset(x + side * 16, 19), whisker);
  }
}

void _eyes(
  Canvas canvas,
  CharacterPose pose,
  Offset gaze,
  double pet,
  double startled, {
  double? secondBlink,
}) {
  final lid = math.max(pose.blink, .91 * pet);
  final height = 5.7 + 2.2 * pose.alert + 5 * startled;
  _eye(canvas, const Offset(-12, 1), -.13, gaze, height * (1 - lid));
  _eye(
    canvas,
    const Offset(24, -1),
    -.22,
    gaze,
    height * (1 - (secondBlink ?? lid)),
  );
}

void _ear(Canvas canvas, Offset base, double angle) {
  canvas.save();
  canvas.translate(base.dx, base.dy);
  canvas.rotate(angle);
  final outer = Path()
    ..moveTo(-15, 3)
    ..quadraticBezierTo(-17, -21, -8, -38)
    ..quadraticBezierTo(-3, -44, 2, -36)
    ..quadraticBezierTo(15, -24, 18, -4)
    ..close();
  _shape(canvas, outer, _dark);
  canvas.drawPath(
    Path()
      ..moveTo(-10, -5)
      ..quadraticBezierTo(-11, -22, -5, -32)
      ..quadraticBezierTo(2, -26, 11, -10)
      ..close(),
    Paint()..color = _rose,
  );
  canvas.restore();
}

void _eye(
  Canvas canvas,
  Offset center,
  double angle,
  Offset gaze,
  double openness,
) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.rotate(angle);
  final visible = (openness / 3.2).clamp(0.0, 1.0);
  final curve = 5 * (1 - visible);
  final width = 10 + visible;
  final upper = curve - openness * 1.7;
  final lower = curve + openness * 1.6;
  final eye = Path()
    ..moveTo(-width, 0)
    ..quadraticBezierTo(0, upper, width, 0)
    ..quadraticBezierTo(0, lower, -width, 0)
    ..close();
  if (visible > 0) {
    canvas.drawPath(
      eye,
      Paint()
        ..shader = Gradient.linear(
          const Offset(0, -6),
          const Offset(0, 6),
          [
            const Color(0xffb76932).withValues(alpha: visible),
            const Color(0xffffbf57).withValues(alpha: visible),
            const Color(0xffffe992).withValues(alpha: visible),
          ],
          const [0, .55, 1],
        ),
    );
    canvas.save();
    canvas.clipPath(eye);
    final pupil = Offset(gaze.dx * 4, gaze.dy * 2.7);
    _oval(
      canvas,
      pupil,
      math.max(6, openness * .79),
      2 * openness + 3,
      _ink.withValues(alpha: visible),
    );
    _oval(
      canvas,
      pupil.translate(-1.6, -2.3),
      2.8,
      2.8,
      _cream.withValues(alpha: visible),
    );
    _oval(
      canvas,
      pupil.translate(2.3, 1.5),
      1.1,
      1.1,
      _cream.withValues(alpha: visible),
    );
    canvas.restore();
  }
  canvas.drawPath(
    Path()
      ..moveTo(-width, 0)
      ..quadraticBezierTo(0, upper, width, 0),
    _line(_ink, 1.8 - .2 * visible),
  );
  if (visible > 0) {
    canvas.drawPath(
      Path()
        ..moveTo(-width, 0)
        ..quadraticBezierTo(0, lower, width, 0),
      _line(_ink.withValues(alpha: visible), 1.6),
    );
  }
  canvas.restore();
}

Paint _line(Color color, double width) => Paint()
  ..color = color
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

void _shape(Canvas canvas, Path path, Color color, {double width = 2.3}) {
  canvas.drawPath(path, Paint()..color = color);
  canvas.drawPath(path, _line(_ink, width));
}

void _oval(
  Canvas canvas,
  Offset center,
  double width,
  double height,
  Color color,
) {
  canvas.drawOval(
    Rect.fromCenter(center: center, width: width, height: height),
    Paint()..color = color,
  );
}

// Local origin is the contact point under the crossed hind paws. The head,
// forelegs and tail can lag behind the hips without scaling the silhouette.
void paintLotusCalico(
  Canvas canvas,
  CharacterPose pose, {
  required double secondBlink,
  required double pawLift,
  required double tailLift,
  required double compression,
  required double nod,
  required double tilt,
  required double listen,
  required double ears,
  required double surprise,
  required double relief,
  required double swing,
  double wave = 0,
  double brow = 0,
}) {
  // Bend the tail in sections. Its tip follows the root with more travel.
  const root = Offset(-16, -10);
  final bend = root + Offset.fromDirection(math.pi + .10 + .24 * tailLift, 38);
  final curlBase = bend + Offset.fromDirection(-2.0 + .34 * tailLift, 27);
  final end = curlBase + Offset.fromDirection(-2.95 + .52 * tailLift, 16);
  final tail = Path()
    ..moveTo(root.dx, root.dy)
    ..quadraticBezierTo(bend.dx, bend.dy, curlBase.dx, curlBase.dy)
    ..cubicTo(
      curlBase.dx - 2,
      curlBase.dy - 15,
      end.dx - 2,
      end.dy - 10,
      end.dx,
      end.dy,
    );
  canvas.drawPath(tail, _line(_ink, 14));
  canvas.drawPath(tail, _line(_ginger, 10));
  final curl = tail.computeMetrics().first;
  canvas.drawPath(
    curl.extractPath(curl.length * .66, curl.length),
    _line(_dark, 10),
  );

  final neck = -61 + compression * 13;
  final body = Path()
    ..moveTo(-30, -16)
    ..quadraticBezierTo(-30, -45, -18, neck)
    ..lineTo(18, neck)
    ..quadraticBezierTo(30, -45, 30, -16)
    ..cubicTo(23, 2, -23, 2, -30, -16);
  _shape(canvas, body, _dark);
  _shape(
    canvas,
    Path()
      ..moveTo(-16, neck)
      ..quadraticBezierTo(-9, -46, -17, -24)
      ..quadraticBezierTo(0, -10, 17, -24)
      ..quadraticBezierTo(10, -43, 17, neck)
      ..close(),
    _cream,
  );
  // A small bell echoes the two strokes in the opening.
  canvas.drawPath(
    Path()
      ..moveTo(-20, neck)
      ..quadraticBezierTo(0, neck + 12, 20, neck),
    _line(const Color(0xff55ceaf), 5),
  );
  canvas.save();
  canvas.translate(0, neck + 5);
  canvas.rotate(swing);
  const bell = Offset(0, 7);
  _shape(
    canvas,
    Path()..addOval(Rect.fromCircle(center: bell, radius: 6.4)),
    const Color(0xffffcd52),
    width: 1.6,
  );
  for (final y in [-1.3, 1.3]) {
    canvas.drawLine(
      bell.translate(-2.3, y),
      bell.translate(2.3, y),
      _line(_ink, 1.1),
    );
  }

  canvas.restore();

  for (final side in [-1.0, 1.0]) {
    final coat = side < 0 ? _ginger : _dark;
    _leg(
      canvas,
      Offset(12 * side, -16),
      Offset(57 * side, -23),
      Offset(-11 * side, side < 0 ? -15 : -10),
      coat,
      width: 17,
      pawAngle: side * .19,
    );
  }
  for (final side in [-1.0, 1.0]) {
    final raise = pawLift + (side > 0 ? .33 * listen + wave : 0);
    // Move the elbow away from the cheek before rotating the wrist.
    final reach = side > 0 ? wave.clamp(0.0, 1.0) : 0.0;
    final elbow = Offset(
      23 * side + 18 * reach,
      -28 + compression * 5 - raise * 3 - 7 * reach,
    );
    final angle = -.22 - .68 * raise;
    final paw =
        elbow + Offset(side * 19 * math.cos(angle), 19 * math.sin(angle));
    _leg(
      canvas,
      Offset(17 * side, neck + 4),
      elbow,
      paw,
      side < 0 ? _dark : _ginger,
      width: 14,
      pawAngle: side * (angle - .07),
      padOpacity: 1,
    );
  }
  canvas.save();
  canvas.translate(
    4 * pose.gaze.dx - 8 * tilt,
    -88 + 7 * compression + 9 * nod + 3 * pose.gaze.dy,
  );
  canvas.rotate(tilt);
  _head(
    canvas,
    pose,
    pose.gaze,
    0,
    0,
    surprise,
    secondBlink: secondBlink,
    listen: listen,
    ears: ears,
    relief: relief,
    brow: brow,
  );
  canvas.restore();
}

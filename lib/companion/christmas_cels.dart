import 'dart:ui';

part 'christmas_cel_art.dart';
part 'christmas_contours.dart';

const _ink = Color(0xff32272b);
const _ginger = Color(0xffdd8c61);
const _dark = Color(0xff503940);
const _cream = Color(0xffffe2c5);
const _pink = Color(0xffb96e6b);
const _amber = Color(0xffffcb69);

const christmasTap = 1.16;
const christmasDuration = Duration(milliseconds: 3600);
const christmasRest = 3.6;

/// Holds the anticipation, with short transitions through the reach, recoil
/// and recovery. The full outlines change shape through each transition.
void paintChristmasCalico(
  Canvas canvas,
  double time, {
  double greet = 0,
  double concern = 0,
  double wink = 0,
}) {
  const transitions = [
    (start: .25, end: .57),
    (start: .63, end: .93),
    (start: 1.07, end: christmasTap),
    (start: 1.20, end: 1.42),
    (start: 1.60, end: 2.15),
  ];
  var index = 0;
  while (index < transitions.length && time >= transitions[index].end) {
    index++;
  }
  final from = _drawings[index];
  var to = index == transitions.length ? from : _drawings[index + 1];
  var p = 0.0;
  var tail = 0.0;
  if (index < transitions.length) {
    final transition = transitions[index];
    final span = transition.end - transition.start;
    final u = ((time - transition.start) / span).clamp(0.0, 1.0);
    p = u * u * (3 - 2 * u);
    // The tail follows late but lands on the next drawing at the same time.
    final v = ((u - .19) / .81).clamp(0.0, 1.0);
    tail = v * v * (3 - 2 * v);
  }
  if (index == transitions.length && (greet > 0 || concern > 0)) {
    to = _drawings[concern > 0 ? 1 : 2];
    p = concern > 0 ? .60 * concern : .88 * greet;
    tail = p;
  }
  double cue(double start, double end) {
    final p = ((time - start) / (end - start)).clamp(0.0, 1.0);
    return p * p * (3 - 2 * p);
  }

  final sideEye = cue(1.92, 2.13) - cue(2.31, 2.53);
  final quickWink = cue(2.19, 2.25) - cue(2.40, 2.52);
  final head = from.layers.length - 4;
  Path shape(int i) =>
      from.layers[i].contour.mix(to.layers[i].contour, i == 0 ? tail : p);
  void paint(int i, {bool outline = false}) {
    final path = shape(i);
    final color = Color.lerp(from.layers[i].color, to.layers[i].color, p)!;
    if (color.a == 0) return;
    canvas.drawPath(path, Paint()..color = color);
    if (outline) canvas.drawPath(path, _stroke(2, color.a));
  }

  for (var i = 0; i < head; i++) {
    paint(i, outline: i != 5);
  }
  final face = shape(head);
  canvas.drawPath(face, Paint()..color = _ginger);
  canvas.save();
  canvas.clipPath(face);
  paint(head + 2); // Coat marking under the ear interior.
  paint(head + 1);
  paint(head + 3);
  canvas.restore();
  canvas.drawPath(face, _stroke(2));
  from
      .blendExpression(to, p)
      .paintExpression(canvas, sideEye: sideEye, wink: quickWink + wink);
}

final _drawings = [
  _Drawing(
    _notice(),
    const Offset(61, 4),
    const Offset(82, 3),
    const Offset(52, 16),
    6,
    const Offset(-2.8, .5),
  ),
  _Drawing(
    _lean(),
    const Offset(49, 11),
    const Offset(70, 11),
    const Offset(42, 22),
    7.5,
    const Offset(-3, 0),
  ),
  _Drawing(
    _hover(),
    const Offset(51, 6),
    const Offset(72, 5),
    const Offset(45, 18),
    3.7,
    const Offset(-2.8, 0),
  ),
  _Drawing(
    _tap(),
    const Offset(42, -7),
    const Offset(61, -8),
    const Offset(34, 5),
    1,
    Offset.zero,
  ),
  _Drawing(
    _recoil(),
    const Offset(66, -8),
    const Offset(86, -9),
    const Offset(58, 8),
    9,
    const Offset(-2.4, -4.2),
    gasp: 1,
  ),
  _Drawing(
    _seated(),
    const Offset(55, 4),
    const Offset(75, 3),
    const Offset(50, 17),
    3.1,
    const Offset(-2.2, -1.3),
    smile: 1,
  ),
];

class _Drawing {
  const _Drawing(
    this.layers,
    this.leftEye,
    this.rightEye,
    this.nose,
    this.aperture,
    this.look, {
    this.gasp = 0,
    this.smile = 0,
  });

  final List<_Layer> layers;
  final Offset leftEye, rightEye, nose, look;
  final double aperture;
  final double gasp, smile;

  _Drawing blendExpression(_Drawing to, double p) {
    if (p == 0) return this;
    if (p == 1) return to;
    double mix(double from, double to) => from + (to - from) * p;
    return _Drawing(
      layers,
      Offset.lerp(leftEye, to.leftEye, p)!,
      Offset.lerp(rightEye, to.rightEye, p)!,
      Offset.lerp(nose, to.nose, p)!,
      mix(aperture, to.aperture),
      Offset.lerp(look, to.look, p)!,
      gasp: mix(gasp, to.gasp),
      smile: mix(smile, to.smile),
    );
  }

  void paintExpression(
    Canvas canvas, {
    required double sideEye,
    required double wink,
  }) {
    for (final eye in [leftEye, rightEye]) {
      final lid = eye == rightEye ? wink.clamp(0.0, 1.0) : 0.0;
      final height = aperture * (1 - lid) + .9 * sideEye * (1 - lid);
      final open = ((height - 2) / 1.8).clamp(0.0, 1.0);
      final pupilLook = look + Offset(3.1 * sideEye, -.9 * sideEye);
      if (open < 1) {
        canvas.drawPath(
          Path()
            ..moveTo(eye.dx - 5, eye.dy + 1)
            ..quadraticBezierTo(eye.dx, eye.dy - 3.5, eye.dx + 5, eye.dy),
          _stroke(1.75, 1 - open),
        );
      }
      if (open > 0) {
        final shape = Path()
          ..addOval(
            Rect.fromCenter(
              center: eye,
              width: 11 + 2 * gasp,
              height: 2 * height,
            ),
          );
        canvas.drawPath(shape, Paint()..color = _amber.withValues(alpha: open));
        canvas.drawPath(shape, _stroke(1.3, open));
        canvas.save();
        canvas.clipPath(shape);
        canvas.drawOval(
          Rect.fromCenter(
            center: eye + pupilLook,
            width: 4,
            height: height + 3,
          ),
          Paint()..color = _ink.withValues(alpha: open),
        );
        canvas.drawCircle(
          eye + pupilLook + const Offset(-.5, -1.8),
          1,
          Paint()..color = _cream.withValues(alpha: open),
        );
        canvas.restore();
      }
      if (gasp > 0) {
        canvas.drawPath(
          Path()
            ..moveTo(eye.dx - 5, eye.dy - 13)
            ..quadraticBezierTo(eye.dx, eye.dy - 18, eye.dx + 5, eye.dy - 14),
          _stroke(1.8, gasp),
        );
      }
    }
    canvas.save();
    canvas.translate(nose.dx, nose.dy);
    canvas.drawPath(
      Path()
        ..moveTo(-3.6, -1.6)
        ..quadraticBezierTo(0, -3.1, 3.6, -1.5)
        ..quadraticBezierTo(2, 2, 0, 2)
        ..quadraticBezierTo(-2, 2, -3.6, -1.6),
      Paint()..color = _ink,
    );
    if (gasp > 0) {
      canvas.drawOval(
        const Rect.fromLTRB(0, 3, 7, 10),
        Paint()..color = _ink.withValues(alpha: gasp),
      );
    }
    if (gasp < 1) {
      canvas.drawPath(
        Path()
          ..moveTo(0, 1)
          ..quadraticBezierTo(.8, 6, 5, 4 - 2.3 * smile),
        _stroke(1.4, 1 - gasp),
      );
    }
    canvas.drawLine(const Offset(-4, 2), const Offset(-12, .2), _stroke(.85));
    canvas.drawLine(const Offset(-4, 5), const Offset(-11, 6.5), _stroke(.85));
    canvas.restore();
  }
}

class _Layer {
  const _Layer(this.contour, this.color);
  final _Contour contour;
  final Color color;
}

Paint _stroke(double width, [double opacity = 1]) => Paint()
  ..color = _ink.withValues(alpha: opacity)
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

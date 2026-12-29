import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../style.dart';

enum TransactionReaction { saved, updated, failed, recurring }

class TransactionFeedback {
  const TransactionFeedback(this.reaction, {this.count = 1});

  final TransactionReaction reaction;
  final int count;

  String get label => switch (reaction) {
    TransactionReaction.saved => 'Entry saved',
    TransactionReaction.updated => 'Entry updated',
    TransactionReaction.failed => 'Entry couldn’t be saved',
    TransactionReaction.recurring =>
      count == 1
          ? 'Recurring expense posted'
          : '$count recurring expenses posted',
  };
}

/// The Navigator stays fully interactive while this temporary notice plays.
class TransactionFeedbackLayer extends StatelessWidget {
  const TransactionFeedbackLayer({
    super.key,
    required this.events,
    required this.child,
  });

  final ValueNotifier<TransactionFeedback?> events;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      ValueListenableBuilder(
        valueListenable: events,
        builder: (context, event, _) {
          if (event == null) return const SizedBox.shrink();
          final insets = MediaQuery.viewInsetsOf(context);
          final bottom = MediaQuery.viewPaddingOf(context).bottom;
          return Positioned(
            left: 12,
            right: 12,
            bottom: insets.bottom > 0
                ? insets.bottom + 8
                : bottom +
                      (event.reaction == TransactionReaction.failed ? 16 : 91),
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: _ReactionCard(
                    key: ObjectKey(event),
                    event: event,
                    onFinished: () {
                      if (identical(events.value, event)) events.value = null;
                    },
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ],
  );
}

class _ReactionCard extends StatefulWidget {
  const _ReactionCard({
    super.key,
    required this.event,
    required this.onFinished,
  });
  final TransactionFeedback event;
  final VoidCallback onFinished;

  @override
  State<_ReactionCard> createState() => _ReactionCardState();
}

class _ReactionCardState extends State<_ReactionCard>
    with SingleTickerProviderStateMixin {
  late final _clock =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 2420),
        animationBehavior: AnimationBehavior.preserve,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) widget.onFinished();
      });

  @override
  void initState() {
    super.initState();
    _clock.forward();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final failed = widget.event.reaction == TransactionReaction.failed;
    final background = failed
        ? const Color(0xffffdfd3)
        : const Color(0xffeee4ff);
    final card = Semantics(
      liveRegion: true,
      label: widget.event.label,
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: CustomPaint(
          painter: _PaperCutout(background),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 16, 8),
            child: Row(
              children: [
                RepaintBoundary(
                  child: SizedBox(
                    width: 108,
                    height: 88,
                    child: CustomPaint(
                      painter: _BowlScene(
                        widget.event.reaction,
                        reduce ? null : _clock,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      widget.event.label,
                      style: body(16, color: ink),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (reduce) return card;
    return FadeTransition(
      opacity: _clock.drive(
        TweenSequence([
          TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 7),
          TweenSequenceItem(tween: ConstantTween(1.0), weight: 82),
          TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 11),
        ]),
      ),
      child: card,
    );
  }
}

class _PaperCutout extends CustomPainter {
  const _PaperCutout(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final shape = Path()
      ..moveTo(0, h - 18)
      ..lineTo(0, 32)
      ..quadraticBezierTo(0, 15, 17, 14)
      ..cubicTo(29, 14, 26, 1, 46, 1)
      ..lineTo(83, 1)
      ..cubicTo(102, 1, 102, 16, 121, 16)
      ..lineTo(w - 19, 16)
      ..quadraticBezierTo(w, 16, w, 35)
      ..lineTo(w, h - 18)
      ..quadraticBezierTo(w, h, w - 18, h)
      ..lineTo(18, h)
      ..quadraticBezierTo(0, h, 0, h - 18)
      ..close();
    canvas.drawShadow(shape, const Color(0x6629223f), 5, true);
    canvas.drawPath(shape, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PaperCutout oldDelegate) => oldDelegate.color != color;
}

class _BowlScene extends CustomPainter {
  _BowlScene(this.reaction, this.clock) : super(repaint: clock);

  final TransactionReaction reaction;
  final Animation<double>? clock;
  static const line = Color(0xff382b32);
  static const ginger = Color(0xffe29869);
  static const fur = Color(0xffffe5ca);
  static const patch = Color(0xff594049);

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock?.value ?? .73;
    double cue(double start, double end) => Curves.easeInOutCubic.transform(
      ((t - start) / (end - start)).clamp(0.0, 1.0),
    );
    final failed = reaction == TransactionReaction.failed;
    final recurring = reaction == TransactionReaction.recurring;
    final dip = (cue(.12, .29) - cue(.57, .72)) * (failed || recurring ? 0 : 1);
    final chew = (.5 + .5 * math.cos((t - .30) * math.pi * 25)) * dip;
    final droop = failed ? cue(.11, .33) : 0.0;
    final happy = failed ? 0.0 : cue(.60, .79);
    final blink = cue(.76, .80) - cue(.82, .87);
    final nod = recurring ? cue(.32, .46) - cue(.47, .64) : 0.0;
    final lag = failed ? cue(.21, .49) : cue(.25, .46) - cue(.65, .88);

    canvas.save();
    canvas.scale(size.width / 108, size.height / 88);
    canvas.drawOval(
      const Rect.fromLTRB(9, 70, 101, 79),
      Paint()..color = const Color(0x18382b32),
    );
    final tail = Path()
      ..moveTo(78, 66)
      ..cubicTo(96, 69, 102, 51 + 8 * lag, 92, 44 + 10 * lag);
    canvas.drawPath(tail, _stroke(line, 9));
    canvas.drawPath(tail, _stroke(ginger, 6));

    // The shoulder bends as the head dips. Both paws stay on the baseline.
    final shoulder = 49 + 9 * dip + 5 * droop;
    _shape(
      canvas,
      Path()
        ..moveTo(46, shoulder)
        ..cubicTo(57, 42 + 7 * dip, 74, 43, 81, 58)
        ..quadraticBezierTo(91, 75, 72, 75)
        ..lineTo(46, 75)
        ..quadraticBezierTo(40, 74, 44, 68)
        ..close(),
      patch,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(72, 52)
        ..cubicTo(84, 57, 87, 72, 78, 74)
        ..lineTo(62, 75)
        ..quadraticBezierTo(58, 71, 65, 68)
        ..quadraticBezierTo(62, 59, 72, 52)
        ..close(),
      ginger,
    );
    _shape(
      canvas,
      Path()
        ..moveTo(46, shoulder)
        ..quadraticBezierTo(55, 49 + 7 * dip, 60, 54 + 4 * dip)
        ..quadraticBezierTo(53, 63, 54, 71)
        ..quadraticBezierTo(56, 76, 45, 75)
        ..quadraticBezierTo(40, 74, 43, 68)
        ..close(),
      fur,
    );

    canvas.save();
    canvas.translate(51 - 19 * dip, 41 + 16 * dip + 5 * droop + 5 * nod);
    canvas.rotate(-.09 - .19 * dip - .16 * droop + .12 * happy);
    _head(
      canvas,
      chew: chew,
      droop: droop,
      happy: happy,
      closed: math.max(dip, blink),
    );
    canvas.restore();

    if (recurring) {
      _calendar(canvas, cue(.08, .25));
    } else {
      _bowl(canvas, filled: !failed && t < .52, failed: failed);
    }
    if (happy > 0 && !recurring) {
      _spark(canvas, Offset(17, 35 - 8 * happy), happy);
      _spark(canvas, Offset(77, 25 - 4 * happy), .72 * happy);
    }
    canvas.restore();
  }

  void _head(
    Canvas canvas, {
    required double chew,
    required double droop,
    required double happy,
    required double closed,
  }) {
    final face = Path()
      ..moveTo(-22, -7)
      ..quadraticBezierTo(
        -25 - 5 * droop,
        -21,
        -20 - 6 * droop,
        -26 + 8 * droop,
      )
      ..quadraticBezierTo(-18, -28 + 7 * droop, -10, -15)
      ..quadraticBezierTo(1, -19, 12, -14)
      ..quadraticBezierTo(
        21 + 5 * droop,
        -25 + 7 * droop,
        23 + 6 * droop,
        -22 + 9 * droop,
      )
      ..quadraticBezierTo(26 + 3 * droop, -18, 24, -5)
      ..cubicTo(31, 9, 21, 20, 3, 20 + 2 * chew)
      ..cubicTo(-14, 22 + 3 * chew, -28, 15, -27, 8)
      ..quadraticBezierTo(-27, 0, -22, -7)
      ..close();
    canvas.drawPath(face, Paint()..color = ginger);
    canvas.save();
    canvas.clipPath(face);
    canvas.drawPath(
      Path()
        ..moveTo(-30, -32)
        ..lineTo(-5, -29)
        ..quadraticBezierTo(4, -11, -5, -4)
        ..quadraticBezierTo(-17, 2, -14, 22)
        ..lineTo(-31, 25)
        ..close(),
      Paint()..color = patch,
    );
    canvas.drawPath(
      Path()
        ..moveTo(-30, 10)
        ..quadraticBezierTo(-20, 4, -13, 8)
        ..quadraticBezierTo(-4, 6, 2, 11)
        ..quadraticBezierTo(13, 17, 25, 16)
        ..lineTo(25, 25)
        ..lineTo(-30, 25)
        ..close(),
      Paint()..color = fur,
    );
    canvas.drawPath(
      Path()
        ..moveTo(-20 - 4 * droop, -21 + 7 * droop)
        ..lineTo(-13, -14)
        ..lineTo(-20, -11)
        ..close()
        ..moveTo(21 + 5 * droop, -19 + 7 * droop)
        ..lineTo(16, -13)
        ..lineTo(22, -10)
        ..close(),
      Paint()..color = const Color(0xffbd7378),
    );
    canvas.restore();
    canvas.drawPath(face, _stroke(line, 1.7));
    for (final x in [-15.0, 5.0]) {
      final h = math.max(.4, (1 - closed) * (4 - happy));
      if (h < 1.3) {
        canvas.drawPath(
          Path()
            ..moveTo(x - 4, 1)
            ..quadraticBezierTo(x, -3, x + 4, 1),
          _stroke(line, 1.4),
        );
      } else {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(x, 1), width: 8, height: h * 2),
          Paint()..color = const Color(0xffffc86b),
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(x - 1.6, 1 + droop),
            width: 2.8,
            height: h * 1.5,
          ),
          Paint()..color = line,
        );
      }
      if (droop > 0) {
        canvas.drawLine(
          Offset(x - 3, -5),
          Offset(x + 3, -5 - 3 * droop),
          _stroke(line, 1.2),
        );
      }
    }
    canvas.drawOval(const Rect.fromLTWH(-17, 9, 6, 4), Paint()..color = line);
    canvas.drawPath(
      Path()
        ..moveTo(-14, 12)
        ..quadraticBezierTo(
          -11,
          15 + 3 * chew - 3 * droop,
          -7,
          13 - 3 * happy + 3 * droop,
        ),
      _stroke(line, 1.3),
    );
    if (happy > 0 || chew > .25) {
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(-9, 14),
          width: 5 + happy * 2,
          height: 1 + happy * 2 + 4 * chew,
        ),
        Paint()..color = line,
      );
    }
    canvas.drawLine(
      const Offset(-18, 13),
      const Offset(-26, 12),
      _stroke(line, .8),
    );
    canvas.drawLine(
      const Offset(-18, 15),
      const Offset(-25, 17),
      _stroke(line, .8),
    );
  }

  void _bowl(Canvas canvas, {required bool filled, required bool failed}) {
    canvas.drawOval(const Rect.fromLTRB(9, 61, 38, 69), Paint()..color = line);
    if (filled) {
      for (final x in [15.0, 22.0, 29.0]) {
        canvas.drawCircle(
          Offset(x, 63),
          2.7,
          Paint()..color = const Color(0xffb67942),
        );
      }
    }
    _shape(
      canvas,
      Path()
        ..moveTo(9, 64)
        ..quadraticBezierTo(22, 70, 38, 64)
        ..lineTo(34, 74)
        ..quadraticBezierTo(21, 78, 12, 74)
        ..close(),
      failed ? const Color(0xffdaa4a5) : const Color(0xff84cfb4),
    );
    canvas.drawLine(
      const Offset(20, 72),
      const Offset(26, 72),
      _stroke(line, 1),
    );
  }

  void _calendar(Canvas canvas, double appear) {
    if (appear == 0) return;
    canvas.save();
    canvas.translate(23, 61);
    canvas.scale(appear);
    canvas.drawRRect(
      RRect.fromLTRBR(-11, -10, 11, 10, const Radius.circular(4)),
      Paint()..color = const Color(0xfffcf5e9),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(-11, -10, 11, 10, const Radius.circular(4)),
      _stroke(line, 1.3),
    );
    canvas.drawLine(
      const Offset(-10, -4),
      const Offset(10, -4),
      _stroke(line, 1),
    );
    canvas.drawPath(
      Path()
        ..moveTo(-4, 2)
        ..lineTo(-1, 5)
        ..lineTo(5, 0),
      _stroke(const Color(0xff33795f), 1.6),
    );
    canvas.restore();
  }

  void _spark(Canvas canvas, Offset p, double alpha) {
    final paint = _stroke(
      const Color(0xffad6c26).withValues(alpha: alpha),
      1.3,
    );
    canvas.drawLine(p.translate(-3, 0), p.translate(3, 0), paint);
    canvas.drawLine(p.translate(0, -4), p.translate(0, 4), paint);
  }

  void _shape(Canvas canvas, Path path, Color fill) {
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(path, _stroke(line, 1.6));
  }

  Paint _stroke(Color color, double width) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  bool shouldRepaint(_BowlScene oldDelegate) =>
      oldDelegate.reaction != reaction || oldDelegate.clock != clock;
}

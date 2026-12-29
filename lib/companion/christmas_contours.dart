part of 'christmas_cels.dart';

/// A path command with the original landmarks from a key drawing.
class _Curve {
  _Curve.move(double x, double y)
    : kind = _CurveKind.move,
      end = Offset(x, y),
      a = Offset.zero,
      b = Offset.zero;
  _Curve.line(double x, double y)
    : kind = _CurveKind.line,
      end = Offset(x, y),
      a = Offset.zero,
      b = Offset.zero;
  _Curve.quad(double x1, double y1, double x, double y)
    : kind = _CurveKind.quad,
      end = Offset(x, y),
      a = Offset(x1, y1),
      b = Offset.zero;
  _Curve.cubic(double x1, double y1, double x2, double y2, double x, double y)
    : kind = _CurveKind.cubic,
      end = Offset(x, y),
      a = Offset(x1, y1),
      b = Offset(x2, y2);
  _Curve.close()
    : kind = _CurveKind.close,
      end = Offset.zero,
      a = Offset.zero,
      b = Offset.zero;

  final _CurveKind kind;
  final Offset end, a, b;

  void append(Path path) {
    switch (kind) {
      case _CurveKind.move:
        path.moveTo(end.dx, end.dy);
      case _CurveKind.line:
        path.lineTo(end.dx, end.dy);
      case _CurveKind.quad:
        path.quadraticBezierTo(a.dx, a.dy, end.dx, end.dy);
      case _CurveKind.cubic:
        path.cubicTo(a.dx, a.dy, b.dx, b.dy, end.dx, end.dy);
      case _CurveKind.close:
        path.close();
    }
  }

  // Convert lines and quadratic curves into equivalent cubic curves so the
  // original outline is preserved at the start and end of a transition.
  (Offset, Offset, Offset) cubicFrom(Offset start) => switch (kind) {
    _CurveKind.line => (
      Offset.lerp(start, end, 1 / 3)!,
      Offset.lerp(start, end, 2 / 3)!,
      end,
    ),
    _CurveKind.quad => (
      Offset.lerp(start, a, 2 / 3)!,
      Offset.lerp(end, a, 2 / 3)!,
      end,
    ),
    _ => (a, b, end),
  };
}

enum _CurveKind { move, line, quad, cubic, close }

class _Contour {
  _Contour(this.curves);

  final List<_Curve> curves;
  late final Path path = _build();
  static const _sampleCount = 112;
  late final _samples = [
    for (final metric in path.computeMetrics())
      List.generate(_sampleCount, (index) {
        return metric
            .getTangentForOffset(metric.length * index / _sampleCount)!
            .position;
      }),
  ];

  Path _build() {
    final result = Path();
    for (final command in curves) {
      command.append(result);
    }
    return result;
  }

  Path mix(_Contour other, double p) {
    if (p <= 0) return path;
    if (p >= 1) return other.path;
    // Keep control points on corresponding landmarks wherever the artists'
    // paths have the same segment structure.
    if (curves.length == other.curves.length &&
        Iterable<int>.generate(curves.length).every((i) {
          bool boundary(_Curve c) =>
              c.kind == _CurveKind.move || c.kind == _CurveKind.close;
          return boundary(curves[i]) || boundary(other.curves[i])
              ? curves[i].kind == other.curves[i].kind
              : true;
        })) {
      final result = Path();
      var from = Offset.zero;
      var to = Offset.zero;
      for (var i = 0; i < curves.length; i++) {
        final a = curves[i], b = other.curves[i];
        switch (a.kind) {
          case _CurveKind.move:
            final point = Offset.lerp(a.end, b.end, p)!;
            result.moveTo(point.dx, point.dy);
          case _CurveKind.close:
            result.close();
          default:
            final (a1, a2, a3) = a.cubicFrom(from);
            final (b1, b2, b3) = b.cubicFrom(to);
            final k1 = Offset.lerp(a1, b1, p)!;
            final k2 = Offset.lerp(a2, b2, p)!;
            final k3 = Offset.lerp(a3, b3, p)!;
            result.cubicTo(k1.dx, k1.dy, k2.dx, k2.dy, k3.dx, k3.dy);
        }
        from = a.end;
        to = b.end;
      }
      return result;
    }
    // Different outlines can have extra bends. Sample both at equal lengths
    // around each closed contour, and use the same samples through the blend.
    assert(_samples.length == other._samples.length);
    final result = Path();
    for (var contour = 0; contour < _samples.length; contour++) {
      final from = _samples[contour], to = other._samples[contour];
      for (var index = 0; index < _sampleCount; index++) {
        final a = from[index];
        final b = to[index];
        final point = Offset.lerp(a, b, p)!;
        if (index == 0) {
          result.moveTo(point.dx, point.dy);
        } else {
          result.lineTo(point.dx, point.dy);
        }
      }
      result.close();
    }
    return result;
  }
}

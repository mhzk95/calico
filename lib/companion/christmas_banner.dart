import 'package:flutter/material.dart';

import 'calico_companion.dart';
import 'banner_snowfall.dart';
import 'christmas_scene.dart';

class ChristmasBanner extends StatelessWidget {
  const ChristmasBanner({super.key, required this.cat});

  final GlobalKey<CalicoCompanionState> cat;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final snow = BannerSnowfallScope.isEnabled(context);
      final scene = christmasProjection(Offset.zero & bounds.biggest);
      const catBounds = CalicoCompanion.festiveBounds;
      final origin = scene.origin + catBounds.topLeft * scene.unit;
      return Stack(
        fit: StackFit.expand,
        children: [
          const RepaintBoundary(child: CustomPaint(painter: ChristmasScene())),
          Positioned(
            left: origin.dx,
            top: origin.dy,
            width: catBounds.width * scene.unit,
            height: catBounds.height * scene.unit,
            child: CalicoCompanion(key: cat, festive: true),
          ),
          if (snow) const BannerSnowfall(key: ValueKey('Christmas snowfall')),
        ],
      );
    },
  );
}

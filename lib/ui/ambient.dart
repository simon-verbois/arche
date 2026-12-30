import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// The page behind the glass: soft lights of color on the page color, so that
/// the panes have something to bend. Laid out as in Vigie.
void _drawLights(Canvas canvas, Size size, {required bool dark}) {
  canvas.drawColor(
    dark ? const Color(0xff070a12) : const Color(0xfff2f5fa),
    BlendMode.srcOver,
  );
  final unit = size.longestSide / 100;
  // Center (fractions of the page), radii (vmax) and color of each light.
  final lights = [
    (.18, .88, 30.0, 26.0, Color(dark ? 0x66155e75 : 0x666fd6cc)),
    (.78, .92, 52.0, 46.0, Color(dark ? 0xd935287a : 0xd9b3a9f0)),
    (.92, .14, 34.0, 30.0, Color(dark ? 0x407c3aed : 0x73ffc982)),
    (.08, .06, 48.0, 40.0, Color(dark ? 0xb3155e75 : 0xb36fd6cc)),
  ];
  for (final (x, y, rx, ry, color) in lights) {
    canvas
      ..save()
      ..translate(x * size.width, y * size.height)
      ..scale(1, ry / rx);
    final circle = Rect.fromCircle(center: Offset.zero, radius: rx * unit);
    canvas
      ..drawRect(
        circle,
        Paint()
          ..shader = RadialGradient(
            colors: [color, color.withValues(alpha: 0)],
            stops: const [0, .7],
          ).createShader(circle),
      )
      ..restore();
  }
}

final _cache = <(Size, bool), ui.Image>{};

/// The page drawn once, then copied: the lights are too smooth to need more
/// than one pixel per logical pixel, and drawing them on every frame costs.
ui.Image _ambient(Size size, bool dark) => _cache[(size, dark)] ??= () {
  // Rotations and theme changes leave a few behind.
  if (_cache.length >= 4) _cache.remove(_cache.keys.first)!.dispose();
  final recorder = ui.PictureRecorder();
  _drawLights(Canvas(recorder), size, dark: dark);
  final picture = recorder.endRecording();
  final image = picture.toImageSync(size.width.ceil(), size.height.ceil());
  picture.dispose();
  return image;
}();

class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _AmbientPainter(Theme.of(context).brightness == Brightness.dark),
    child: child,
  );
}

class _AmbientPainter extends CustomPainter {
  const _AmbientPainter(this.dark);

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.drawImageRect(
      _ambient(size, dark),
      Offset.zero & size,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_AmbientPainter old) => old.dark != dark;
}

/// The page repainted over the content at one edge of the screen, fading in
/// towards it: what a flat color would do, without cutting off the lights.
class AmbientFade extends StatelessWidget {
  const AmbientFade({
    super.key,
    required this.height,
    required this.stops,
    required this.opacities,
    this.bottom = false,
  });

  final double height;

  /// From the top of the fade to its bottom.
  final List<double> stops;
  final List<double> opacities;
  final bool bottom;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      size: Size(double.infinity, height),
      painter: _FadePainter(
        Theme.of(context).brightness == Brightness.dark,
        MediaQuery.sizeOf(context),
        stops,
        opacities,
        bottom,
      ),
    ),
  );
}

class _FadePainter extends CustomPainter {
  const _FadePainter(
    this.dark,
    this.page,
    this.stops,
    this.opacities,
    this.bottom,
  );

  final bool dark;
  final Size page;
  final List<double> stops;
  final List<double> opacities;
  final bool bottom;

  @override
  void paint(Canvas canvas, Size size) {
    if (page.isEmpty) return;
    // A strip of the page, its opacity set corner by corner: no offscreen
    // layer to fill and blend back.
    final shift = bottom ? page.height - size.height : 0.0;
    final positions = <Offset>[];
    final texture = <Offset>[];
    final colors = <Color>[];
    for (var i = 0; i < stops.length; i++) {
      for (final x in [0.0, size.width]) {
        final y = stops[i] * size.height;
        positions.add(Offset(x, y));
        texture.add(Offset(x, y + shift));
        colors.add(Color.fromRGBO(255, 255, 255, opacities[i]));
      }
    }
    final shader = ImageShader(
      _ambient(page, dark),
      TileMode.clamp,
      TileMode.clamp,
      Matrix4.identity().storage,
      filterQuality: FilterQuality.low,
    );
    canvas.drawVertices(
      ui.Vertices(
        VertexMode.triangleStrip,
        positions,
        textureCoordinates: texture,
        colors: colors,
      ),
      BlendMode.modulate,
      Paint()..shader = shader,
    );
    shader.dispose();
  }

  @override
  bool shouldRepaint(_FadePainter old) =>
      old.dark != dark || old.page != page || old.opacities != opacities;
}

/// Gives every page its own background, so that two pages never show through
/// each other while one replaces the other.
class AmbientPageTransitions extends PageTransitionsBuilder {
  const AmbientPageTransitions(this.base);

  final PageTransitionsBuilder base;

  @override
  Duration get transitionDuration => base.transitionDuration;

  @override
  Duration get reverseTransitionDuration => base.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      base.delegatedTransition;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => base.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    AmbientBackground(child: child),
  );
}

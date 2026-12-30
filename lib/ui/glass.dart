import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

/// Whether the surfaces can bend what is behind them (Impeller only). Other
/// renderers get frosted glass instead.
bool get liquidGlassSupported => ui.ImageFilter.isShaderFilterSupported;

ui.FragmentProgram? _program;

/// Loads the glass shader. Until it is there, surfaces are frosted.
Future<void> loadLiquidGlass() async {
  if (!liquidGlassSupported || _program != null) return;
  try {
    _program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
  } catch (error, stack) {
    FlutterError.reportError(
      FlutterErrorDetails(exception: error, stack: stack),
    );
  }
}

/// A pane of glass, the same material as in Shokz Filler. Over scrolling
/// content it bends and blurs what passes underneath, with a lit edge and a
/// soft shadow. A [dense] pane (menus, sheets) is opaque: it holds text over
/// anything. High contrast paints it solid.
///
/// The child may use ink effects (InkWell) as usual.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 999,
    this.borderRadius,
    this.tint,
    this.dense = false,
    this.shadow = true,
    this.interactive = false,
    this.live = true,
  });

  final Widget child;

  /// Corner radius; larger than half the height gives a capsule.
  final double radius;

  /// Replaces [radius] when the corners differ (sheets). Blurred, not bent.
  final BorderRadius? borderRadius;

  /// Fill of the pane, alpha included. The default is the veil of a clear pane,
  /// denser where the backdrop can only be blurred.
  final Color? tint;
  final bool dense;
  final bool shadow;

  /// Swells and lights up under the finger.
  final bool interactive;

  /// False leaves out what is behind and paints a nearly solid pane, for the
  /// frames where the pane changes size: capturing and blurring the backdrop
  /// then costs more than a phone has time for.
  final bool live;

  static const denseDark = Color(0xff182136);
  static const accent = Color(0xf017626a);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final solid = MediaQuery.highContrastOf(context);
    // A nearly opaque pane has nothing to show of the backdrop.
    final opaque = solid || dense || (tint != null && tint!.a > .9);
    final shader = !opaque && live && borderRadius == null && tint == null
        ? _program
        : null;
    var fill =
        tint ??
        (dense
            ? (dark ? denseDark : Colors.white)
            : shader != null
            ? (dark ? const Color(0x33162036) : const Color(0x73ffffff))
            : (dark ? const Color(0xb3162036) : const Color(0xc7ffffff)));
    if (solid) fill = fill.withValues(alpha: 1);
    if (!live) fill = fill.withValues(alpha: math.max(fill.a, .97));
    final corners = borderRadius ?? BorderRadius.circular(radius);
    // Labels and icons stay readable over anything behind clear glass.
    final halo = [
      Shadow(
        blurRadius: 4.6,
        color: dark ? const Color(0xb0000000) : const Color(0xb0ffffff),
      ),
    ];
    final content = Material(type: MaterialType.transparency, child: child);
    final painted = CustomPaint(
      painter: _Pane(corners, fill, dark, glow: !dense),
      child: opaque
          ? content
          : IconTheme.merge(
              data: IconThemeData(shadows: halo),
              child: DefaultTextStyle.merge(
                style: TextStyle(shadows: halo),
                child: content,
              ),
            ),
    );
    final Widget body = opaque
        ? painted
        : shader == null
        ? BackdropFilter(
            enabled: live,
            filter: ui.ImageFilter.blur(
              sigmaX: 10,
              sigmaY: 10,
              tileMode: TileMode.mirror,
            ),
            child: painted,
          )
        : _Lens(
            program: shader,
            radius: radius,
            dark: dark,
            devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            child: painted,
          );
    final pane = ClipRRect(borderRadius: corners, child: body);
    final surface = shadow && !solid
        ? CustomPaint(painter: _Shadow(corners, dark), child: pane)
        : pane;
    return interactive ? GlassPress(corners: corners, child: surface) : surface;
  }
}

/// The bouncy spring everything made of glass moves with.
final glassSpring = SpringDescription.withDampingRatio(
  mass: 1,
  stiffness: 420,
  ratio: .55,
);

extension GlassSpring on AnimationController {
  /// Springs an unbounded controller to [target], keeping its momentum.
  void springTo(double target, {double? velocity}) {
    animateWith(
      SpringSimulation(
        glassSpring,
        value,
        target,
        velocity ?? this.velocity,
        snapToEnd: true,
      ),
    );
  }
}

/// Makes glass feel like a drop: it swells under the finger, lights up where
/// it is touched, and bounces back.
class GlassPress extends StatefulWidget {
  const GlassPress({super.key, required this.child, required this.corners});
  final Widget child;
  final BorderRadius corners;

  @override
  State<GlassPress> createState() => _GlassPressState();
}

class _GlassPressState extends State<GlassPress>
    with SingleTickerProviderStateMixin {
  late final _press = AnimationController.unbounded(vsync: this);
  Offset _touch = Offset.zero;
  double _grow = 0;

  void _set(double target) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _press.springTo(target);
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      _touch = event.localPosition;
      // The same few pixels of growth, whatever the size.
      final side = context.size?.longestSide ?? 0;
      _grow = side == 0 ? 0 : math.min(8 / side, .1);
      _set(1);
    },
    onPointerMove: (event) => _touch = event.localPosition,
    onPointerUp: (_) => _set(0),
    onPointerCancel: (_) => _set(0),
    child: AnimatedBuilder(
      animation: _press,
      child: widget.child,
      builder: (context, child) {
        final t = _press.value;
        return Transform.scale(
          scale: 1 + _grow * t,
          child: CustomPaint(
            foregroundPainter: _Glow(widget.corners, _touch, t.clamp(0, 1)),
            child: child,
          ),
        );
      },
    ),
  );
}

class _Glow extends CustomPainter {
  const _Glow(this.corners, this.touch, this.strength);
  final BorderRadius corners;
  final Offset touch;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength < .01) return;
    canvas.save();
    canvas.clipRRect(corners.toRRect(Offset.zero & size).scaleRadii());
    canvas.drawCircle(
      touch,
      70,
      Paint()
        ..shader = ui.Gradient.radial(touch, 70, [
          Color.fromRGBO(255, 255, 255, .2 * strength),
          const Color(0x00ffffff),
        ]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Glow old) =>
      old.strength != strength || old.touch != touch || old.corners != corners;
}

/// The drop shadow that lifts the pane off the page, painted outside the pane
/// only so that the glass never samples its own shadow.
class _Shadow extends CustomPainter {
  const _Shadow(this.corners, this.dark);
  final BorderRadius corners;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = corners.toRRect(Offset.zero & size).scaleRadii();
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect((Offset.zero & size).inflate(40))
        ..addRRect(shape),
    );
    canvas.drawRRect(
      shape.shift(const Offset(0, 5)),
      Paint()
        ..color = Color(dark ? 0x73000000 : 0x42182a46)
        // Android's blur radius of 9, as a sigma.
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.7),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Shadow old) => old.corners != corners || old.dark != dark;
}

/// What is painted on a pane, under its content: the veil, a sheen, a faint
/// inner glow and the rim lit from the top.
class _Pane extends CustomPainter {
  const _Pane(this.corners, this.fill, this.dark, {required this.glow});
  final BorderRadius corners;
  final Color fill;
  final bool dark, glow;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final shape = corners.toRRect(bounds).scaleRadii();
    canvas
      ..drawRect(bounds, Paint()..color = fill)
      ..drawRect(
        bounds,
        Paint()
          ..shader = ui.Gradient.linear(
            bounds.topCenter,
            bounds.bottomCenter,
            const [Color(0x17ffffff), Color(0x00ffffff), Color(0x08ffffff)],
            const [0, .45, 1],
          ),
      );
    // Strokes straddle the edge and lose their outer half to the clip.
    final line = Paint()..style = PaintingStyle.stroke;
    if (glow) {
      line.color = const Color(0x04ffffff);
      for (final width in const [3.0, 6.0, 10.0]) {
        canvas.drawRRect(shape, line..strokeWidth = width);
      }
    }
    // A white rim is lost on a white page: an ink hairline draws the edge there.
    if (!dark) {
      canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = const Color(0x2e0c1424),
      );
    }
    final reach = math.max(1.0, size.shortestSide) * .35;
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = ui.Gradient.linear(
          Offset(size.width / 2 - reach, 0),
          Offset(size.width / 2 + reach, size.height),
          const [
            Color(0x9effffff),
            Color(0x33ffffff),
            Color(0x24ffffff),
            Color(0x75ffffff),
          ],
          const [0, .3, .7, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_Pane old) =>
      old.corners != corners ||
      old.fill != fill ||
      old.dark != dark ||
      old.glow != glow;
}

class _Lens extends SingleChildRenderObjectWidget {
  const _Lens({
    required this.program,
    required this.radius,
    required this.dark,
    required this.devicePixelRatio,
    required super.child,
  });
  final ui.FragmentProgram program;
  final double radius, devicePixelRatio;
  final bool dark;

  @override
  _RenderLens createRenderObject(BuildContext context) =>
      _RenderLens(program.fragmentShader())..update(this);

  @override
  void updateRenderObject(BuildContext context, _RenderLens renderObject) =>
      renderObject.update(this);
}

class _RenderLens extends RenderProxyBox {
  _RenderLens(this._shader);
  final ui.FragmentShader _shader;
  double _radius = 0, _ratio = 1;
  bool _dark = true;
  Rect _painted = Rect.zero;
  bool _watching = false;

  void update(_Lens widget) {
    _radius = widget.radius;
    _dark = widget.dark;
    _ratio = widget.devicePixelRatio;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  BackdropFilterLayer? get layer => super.layer as BackdropFilterLayer?;

  /// Where the surface is on screen, in physical pixels.
  Rect _screenRect() {
    final rect = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    return Rect.fromLTWH(
      rect.left * _ratio,
      rect.top * _ratio,
      rect.width * _ratio,
      rect.height * _ratio,
    );
  }

  /// A page sliding in moves the surface without repainting it, while the
  /// shader needs its position: follow it on the frames that are drawn.
  void _watch() {
    if (_watching) return;
    _watching = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _watching = false;
      if (!attached || !hasSize) return;
      if (_screenRect() != _painted) markNeedsPaint();
      _watch();
    });
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null) return;
    _painted = _screenRect();
    _watch();
    final side = _painted.shortestSide;
    final values = [
      _painted.left,
      _painted.top,
      _painted.width,
      _painted.height,
      math.min(_radius * _ratio, side / 2),
      // Bevel width, then how far the rim bends light.
      math.min(18 * _ratio, side / 2),
      math.min(18 * _ratio, side / 2),
      _dark ? 1.0 : 0.0,
      // Radius of the softening taps.
      5 * _ratio,
    ];
    // Floats 0 and 1 are the texture size, set by the engine.
    for (final (index, value) in values.indexed) {
      _shader.setFloat(index + 2, value);
    }
    // One filter only: OpenGL ES may drop a blur composed with a shader, so the
    // pane softens inside the shader.
    layer = (layer ?? BackdropFilterLayer())
      ..filter = ui.ImageFilter.shader(_shader);
    context.pushLayer(layer!, super.paint, offset);
  }

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }
}

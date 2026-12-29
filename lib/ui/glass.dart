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

/// A floating pane of glass over scrolling content, the same material as in
/// Inkora. A light [blur] makes a clear pane, bent along the rim on Impeller; a
/// heavy one makes a frosted pane, a plain blur with a painted rim. High
/// contrast paints it solid.
///
/// The child may use ink effects (InkWell) as usual.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 999,
    this.borderRadius,
    this.tint,
    this.blur = 2,
    this.zoom = 1,
    this.shadow = true,
    this.interactive = false,
    this.live = true,
  });

  final Widget child;

  /// Corner radius; larger than half the height gives a capsule.
  final double radius;

  /// Replaces [radius] when the corners differ (sheets). Frosted only.
  final BorderRadius? borderRadius;

  /// Fill of the pane, alpha included. The default is nearly clear on a shader
  /// backend and denser where the pane is only a blur.
  final Color? tint;

  /// Blur of the content behind; above [clearBlur] the pane is frosted.
  final double blur;

  /// Magnification of what is behind, for a lens.
  final double zoom;
  final bool shadow;

  /// Swells and lights up under the finger.
  final bool interactive;

  /// False leaves out what is behind and paints a nearly solid pane, for the
  /// frames where the pane changes size: capturing and blurring the backdrop
  /// then costs more than a phone has time for.
  final bool live;

  static const double clearBlur = 4;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final solid = MediaQuery.highContrastOf(context);
    final shader = !solid && live && borderRadius == null && blur <= clearBlur
        ? _program
        : null;
    var fill =
        tint ??
        (dark ? const Color(0xff162036) : const Color(0xffffffff)).withValues(
          alpha: shader != null ? (dark ? .20 : .34) : (dark ? .62 : .74),
        );
    if (!live) fill = fill.withValues(alpha: math.max(fill.a, .97));
    final corners = borderRadius ?? BorderRadius.circular(radius);
    // Labels and icons stay readable over anything behind clear glass.
    final halo = [
      Shadow(
        blurRadius: 6,
        color: dark ? const Color(0xb0000000) : const Color(0xb0ffffff),
      ),
    ];
    final content = Material(type: MaterialType.transparency, child: child);
    final painted = CustomPaint(
      // The shader lights its own rim.
      foregroundPainter: shader == null ? _Rim(corners) : null,
      child: ColoredBox(
        color: solid ? fill.withValues(alpha: 1) : fill,
        // A frosted pane is dense enough to read without them.
        child: solid || blur > clearBlur
            ? content
            : IconTheme.merge(
                data: IconThemeData(shadows: halo),
                child: DefaultTextStyle.merge(
                  style: TextStyle(shadows: halo),
                  child: content,
                ),
              ),
      ),
    );
    final Widget body = solid
        ? painted
        : shader == null
        ? BackdropFilter(
            enabled: live,
            filter: ui.ImageFilter.blur(
              sigmaX: math.max(blur, 10),
              sigmaY: math.max(blur, 10),
              tileMode: TileMode.mirror,
            ),
            child: painted,
          )
        : _Lens(
            program: shader,
            radius: radius,
            blur: blur,
            zoom: zoom,
            // Darkens bright content (dark theme) or lifts dark content.
            tone: zoom > 1 ? 0 : (dark ? .42 : -.25),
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
const glassSpring = SpringDescription(mass: 1, stiffness: 420, damping: 24);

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
      _grow = side == 0 ? 0 : (10 / side).clamp(0, .12);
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
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(touch, 70, [
          Color.fromRGBO(255, 255, 255, .22 * strength),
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
      shape.shift(const Offset(0, 6)),
      Paint()
        ..color = Color(dark ? 0x80000000 : 0x33000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Shadow old) => old.corners != corners || old.dark != dark;
}

/// The lit rim of a frosted pane: bright along the top, fading down the sides.
class _Rim extends CustomPainter {
  const _Rim(this.corners);
  final BorderRadius corners;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    canvas.drawRRect(
      corners.toRRect(bounds).scaleRadii().deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x66ffffff), Color(0x14ffffff), Color(0x33ffffff)],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_Rim old) => old.corners != corners;
}

class _Lens extends SingleChildRenderObjectWidget {
  const _Lens({
    required this.program,
    required this.radius,
    required this.blur,
    required this.zoom,
    required this.tone,
    required this.devicePixelRatio,
    required super.child,
  });
  final ui.FragmentProgram program;
  final double radius, blur, zoom, tone, devicePixelRatio;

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
  double _radius = 0, _blur = 0, _zoom = 1, _tone = 0, _ratio = 1;
  Rect _painted = Rect.zero;
  bool _watching = false;

  void update(_Lens widget) {
    _radius = widget.radius;
    _blur = widget.blur;
    _zoom = widget.zoom;
    _tone = widget.tone;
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
    final lens = _zoom > 1;
    final values = [
      _painted.left,
      _painted.top,
      _painted.width,
      _painted.height,
      math.min(_radius * _ratio, side / 2),
      // Bevel width and how far the rim bends light; the drop bends less, as
      // it sits on labels.
      math.min((lens ? 14 : 24) * _ratio, side / 2),
      math.min((lens ? 8 : 30) * _ratio, side * .6),
      _tone,
      _ratio,
      // Radius of the softening taps.
      _blur * 1.25 * _ratio,
      _zoom,
    ];
    // Floats 0 and 1 are the texture size, set by the engine.
    for (final (index, value) in values.indexed) {
      _shader.setFloat(index + 2, value);
    }
    // One filter only: OpenGL ES may drop a blur composed with a shader, so the
    // clear pane softens inside the shader.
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

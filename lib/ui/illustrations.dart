import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'style.dart';

/// The pictures of the empty pages: a cloud, and what the page is about.
enum Illustration { offline, sharedWithMe, sharedByMe, trash, folder }

/// An illustration with a bold title and a few lines under it, centred in the
/// space it is given.
class IllustratedEmpty extends StatelessWidget {
  const IllustratedEmpty({
    super.key,
    required this.illustration,
    required this.title,
    this.message,
    this.action,
  });
  final Illustration illustration;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: CustomPaint(
                size: const Size(200, 160),
                painter: _IllustrationPainter(illustration, p),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            if (message != null) ...[
              const SizedBox(height: 10),
              Text(
                message!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16, height: 1.45),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

class _IllustrationPainter extends CustomPainter {
  _IllustrationPainter(this.kind, this.p);
  final Illustration kind;
  final Palette p;

  /// A cloud made of a flat base and two round bumps, in a 150 x 120 box.
  Path _cloud(Offset origin, double scale) {
    final path = Path();
    Rect r(double l, double t, double w, double h) => Rect.fromLTWH(
      origin.dx + l * scale,
      origin.dy + t * scale,
      w * scale,
      h * scale,
    );
    path
      ..addRRect(
        RRect.fromRectAndRadius(r(0, 38, 118, 42), Radius.circular(21 * scale)),
      )
      ..addOval(r(14, 18, 52, 52))
      ..addOval(r(40, 0, 66, 66));
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 150);
    final white = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    switch (kind) {
      case Illustration.offline || Illustration.trash || Illustration.folder:
        final cloud = _cloud(const Offset(14, 20), 1);
        canvas.drawPath(cloud, Paint()..color = const Color(0xff45485c));
        final center = const Offset(75, 62);
        canvas.drawCircle(center, 17, white);
        canvas
          ..drawLine(center.translate(0, -8), center.translate(0, 8), white)
          ..drawLine(center.translate(0, 8), center.translate(-6, 2), white)
          ..drawLine(center.translate(0, 8), center.translate(6, 2), white);
      case Illustration.sharedWithMe:
        final cloud = _cloud(const Offset(16, 12), 1);
        canvas.drawPath(cloud, Paint()..color = const Color(0xff60678c));
        _dashed(canvas, cloud, p.accent);
        final person = Paint()..color = const Color(0xff2a2a3c);
        final side = Paint()..color = const Color(0xff7d82a8);
        for (final dx in [-27.0, 27.0]) {
          canvas
            ..drawCircle(Offset(75 + dx, 54), 9, side)
            ..drawRRect(
              RRect.fromRectAndCorners(
                Rect.fromCenter(
                  center: Offset(75 + dx, 82),
                  width: 28,
                  height: 24,
                ),
                topLeft: const Radius.circular(12),
                topRight: const Radius.circular(12),
              ),
              side,
            );
        }
        canvas
          ..drawCircle(const Offset(75, 48), 12, person)
          ..drawRRect(
            RRect.fromRectAndCorners(
              Rect.fromCenter(
                center: const Offset(75, 82),
                width: 40,
                height: 32,
              ),
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
            ),
            person,
          );
      case Illustration.sharedByMe:
        final cloud = _cloud(const Offset(26, 26), .86);
        canvas.drawPath(cloud, Paint()..color = const Color(0xff60678c));
        final dots = Paint()..color = Colors.white;
        final path = Path()
          ..moveTo(18, 100)
          ..cubicTo(20, 112, 60, 112, 96, 108)
          ..moveTo(96, 40)
          ..cubicTo(60, 40, 30, 40, 40, 62)
          ..cubicTo(50, 84, 60, 90, 56, 96);
        for (final metric in path.computeMetrics()) {
          for (var d = 0.0; d < metric.length; d += 8) {
            canvas.drawCircle(
              metric.getTangentForOffset(d)!.position,
              1.6,
              dots,
            );
          }
        }
        final plane = Path()
          ..moveTo(118, 12)
          ..lineTo(148, 4)
          ..lineTo(132, 36)
          ..lineTo(128, 24)
          ..close();
        canvas.drawPath(plane, Paint()..color = Colors.white);
    }
  }

  void _dashed(Canvas canvas, Path path, Color color) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    for (final metric in path.computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 9) {
        canvas.drawPath(
          metric.extractPath(d, math.min(d + 5, metric.length)),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_IllustrationPainter old) =>
      old.kind != kind || old.p.dark != p.dark;
}

/// Two or three tabs under the app bar: the selected one is violet and carries
/// a rounded bar, a thin rule runs under all of them.
class UnderlineTabs extends StatelessWidget {
  const UnderlineTabs({
    super.key,
    required this.labels,
    required this.index,
    required this.onSelect,
  });
  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              for (var i = 0; i < labels.length; i++)
                Expanded(
                  child: Semantics(
                    selected: i == index,
                    button: true,
                    child: InkWell(
                      onTap: () => onSelect(i),
                      child: Stack(
                        fit: StackFit.expand,
                        alignment: Alignment.center,
                        children: [
                          Center(
                            child: AnimatedDefaultTextStyle(
                              duration: duration,
                              style: TextStyle(
                                fontFamily: appFont,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: i == index ? p.accent : p.muted,
                              ),
                              child: Text(labels[i]),
                            ),
                          ),
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: AnimatedContainer(
                              duration: duration,
                              height: 3,
                              width: i == index
                                  ? _labelWidth(context, i) + 26
                                  : 0,
                              decoration: BoxDecoration(
                                color: p.accent,
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(3),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  double _labelWidth(BuildContext context, int i) {
    final painter = TextPainter(
      text: TextSpan(
        text: labels[i],
        style: TextStyle(
          fontFamily: appFont,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.width;
  }
}

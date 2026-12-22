import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import 'style.dart';

/// Illustrations for empty pages.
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
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(child: _picture(context)),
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

  Widget _picture(BuildContext context) {
    final asset = switch (illustration) {
      Illustration.sharedWithMe => 'shared_with_me.svg',
      Illustration.sharedByMe => 'shared_by_me.svg',
      Illustration.offline || Illustration.trash || Illustration.folder => null,
    };
    if (asset == null) {
      return CustomPaint(
        size: const Size(200, 160),
        painter: _DownloadIllustrationPainter(),
      );
    }
    final palette = Palette.of(context);
    final tint = palette.dark
        ? Color.lerp(palette.accent, palette.ink, .38)!
        : palette.accent;
    return SvgPicture.asset(
      'assets/illustrations/$asset',
      width: 200,
      height: 160,
      colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
    );
  }
}

class _DownloadIllustrationPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 150);
    final cloud = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(14, 58, 118, 42),
          const Radius.circular(21),
        ),
      )
      ..addOval(const Rect.fromLTWH(28, 38, 52, 52))
      ..addOval(const Rect.fromLTWH(54, 20, 66, 66));
    canvas.drawPath(cloud, Paint()..color = const Color(0xff45485c));

    final white = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const center = Offset(75, 62);
    canvas
      ..drawCircle(center, 17, white)
      ..drawLine(center.translate(0, -8), center.translate(0, 8), white)
      ..drawLine(center.translate(0, 8), center.translate(-6, 2), white)
      ..drawLine(center.translate(0, 8), center.translate(6, 2), white);
  }

  @override
  bool shouldRepaint(_DownloadIllustrationPainter oldDelegate) => false;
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

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'style.dart';

/// Height shared by the navigation pill and the round/square action buttons
/// next to it, so everything in the bar lines up.
const double kBarControlSize = 48;

/// The rounded, gradient button for a floating action or menu.
class OverlayButton extends StatelessWidget {
  const OverlayButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.busy = false,
    this.size = kBarControlSize,
  });
  final double size;
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final enabled = onPressed != null && !busy;
    return Tooltip(
      message: tooltip,
      child: GlassSurface(
        // The accent glass of the main action; a plain pane while it cannot act.
        tint: enabled ? GlassSurface.accent : null,
        interactive: enabled,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          child: SizedBox(
            width: size,
            height: size,
            child: busy
                ? const Center(
                    child: SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  )
                : Icon(icon, size: 26, color: enabled ? Colors.white : p.muted),
          ),
        ),
      ),
    );
  }
}

Future<T?> floatingActions<T>(
  BuildContext anchor,
  List<SheetAction<T>> actions,
) => anchoredActions(
  anchor,
  actions,
  closeButton: (context, close) => OverlayButton(
    tooltip: MaterialLocalizations.of(context).closeButtonLabel,
    icon: LucideIcons.x,
    onPressed: close,
  ),
);

class NavTab {
  const NavTab(this.icon, this.label);

  /// Null for a text-only tab.
  final IconData? icon;
  final String label;
}

/// Height of the tab bar and of the button beside it.
const double kTabBarHeight = 54;

/// The floating tab bar, also used for the tabs under a title. A pill marks the current tab and slides to the one
/// picked, stretching on the way; it can also be dragged there.
class GlassTabBar extends StatefulWidget {
  const GlassTabBar({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    this.height = kTabBarHeight,
  });
  final List<NavTab> tabs;
  final double height;

  /// -1 when the page is none of the tabs.
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar>
    with SingleTickerProviderStateMixin {
  static const _inset = 3.0;

  /// The same slide as in the other apps: damping ratio .75.
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 260,
    ratio: .75,
  );

  /// Where the pill is, in tabs.
  late final _at = AnimationController.unbounded(
    vsync: this,
    value: math.max(0, widget.selected).toDouble(),
  );
  double _tabWidth = 1;

  void _move(int target) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _at.value = target.toDouble();
    } else {
      _at.animateWith(
        SpringSimulation(
          _spring,
          _at.value,
          target.toDouble(),
          _at.velocity,
          snapToEnd: true,
        ),
      );
    }
  }

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected && widget.selected >= 0) {
      _move(widget.selected);
    }
  }

  @override
  void dispose() {
    _at.dispose();
    super.dispose();
  }

  void _choose(int index) {
    _move(index);
    widget.onSelected(index);
    // The choice may be refused: come back to the tab that is really shown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.selected >= 0 && widget.selected != index) {
        _move(widget.selected);
      }
    });
  }

  void _drag(double dx) => _at.value = ((dx - _inset) / _tabWidth - .5).clamp(
    0.0,
    widget.tabs.length - 1.0,
  );

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _tabWidth = (constraints.maxWidth - 2 * _inset) / widget.tabs.length;
          return GestureDetector(
            excludeFromSemantics: true,
            onHorizontalDragStart: (details) => _drag(details.localPosition.dx),
            onHorizontalDragUpdate: (details) =>
                _drag(details.localPosition.dx),
            onHorizontalDragEnd: (details) => _choose(_at.value.round()),
            onHorizontalDragCancel: () {
              if (widget.selected >= 0) _move(widget.selected);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                const GlassSurface(child: SizedBox.expand()),
                Padding(
                  padding: const EdgeInsets.all(_inset),
                  child: CustomPaint(
                    painter: widget.selected < 0
                        ? null
                        : _PillPainter(_at, widget.tabs.length, p.dark),
                    child: Material(
                      type: MaterialType.transparency,
                      child: Row(
                        textDirection: TextDirection.ltr,
                        children: [
                          for (var i = 0; i < widget.tabs.length; i++)
                            Expanded(child: _tab(p, i)),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _tab(Palette p, int index) {
    final tab = widget.tabs[index];
    final color = index == widget.selected ? p.accent : p.ink;
    return Semantics(
      selected: index == widget.selected,
      button: true,
      child: InkWell(
        onTap: () => _choose(index),
        customBorder: const StadiumBorder(),
        splashFactory: InkRipple.splashFactory,
        splashColor: p.ink.withValues(alpha: .07),
        highlightColor: Colors.transparent,
        child: SizedBox(
          height: widget.height - 2 * _inset,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (tab.icon != null) ...[
                Icon(tab.icon, size: 20, color: color),
                const SizedBox(height: 2),
              ],
              Text(
                tab.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: appFont,
                  fontSize: tab.icon == null ? 14 : 11.5,
                  height: 16 / (tab.icon == null ? 14 : 11.5),
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PillPainter extends CustomPainter {
  _PillPainter(this.at, this.count, this.dark) : super(repaint: at);

  final Animation<double> at;
  final int count;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width / count;
    final position = at.value;
    final from = position.floor().clamp(0, count - 1);
    final part = (position - from).clamp(0.0, 1.0);
    final start = from * width;
    final end = math.min(from + 1, count - 1) * width;
    // The leading edge runs ahead of the trailing one, which makes the stretch.
    final pill = RRect.fromLTRBR(
      ui.lerpDouble(start, end, part * part)!,
      0,
      ui.lerpDouble(start, end, 1 - (1 - part) * (1 - part))! + width,
      size.height,
      Radius.circular(size.height / 2),
    );
    final ink = dark ? Colors.white : const Color(0xff0c1424);
    canvas
      ..drawRRect(
        pill,
        Paint()..color = ink.withValues(alpha: dark ? .18 : .07),
      )
      ..drawRRect(
        pill.deflate(.5),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = ink.withValues(alpha: dark ? .33 : .12),
      );
  }

  @override
  bool shouldRepaint(_PillPainter old) =>
      old.count != count || old.dark != dark;
}

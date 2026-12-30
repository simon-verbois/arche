import 'dart:math' as math;

import 'package:flutter/material.dart';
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
        // Frosted glass tinted with the accent, denser than a bar.
        tint: Color.alphaBlend(
          p.accent.withValues(alpha: enabled ? .18 : 0),
          p.surface,
        ).withValues(alpha: .86),
        blur: 10,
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
                : Icon(icon, size: 26, color: enabled ? p.ink : p.muted),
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
  final IconData icon;
  final String label;
}

/// Height of the tab bar and of the button beside it.
const double kTabBarHeight = 54;

/// The floating tab bar. A drop of glass marks the current tab: it can be
/// dragged to another one, and stretches as it travels.
class GlassTabBar extends StatefulWidget {
  const GlassTabBar({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
  });
  final List<NavTab> tabs;

  /// -1 when the page is none of the tabs.
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar>
    with TickerProviderStateMixin {
  static const _inset = 4.0;
  static const _tabHeight = kTabBarHeight - 2 * _inset;

  /// Where the drop is, in tabs, and how much it is lifted.
  late final _at = AnimationController.unbounded(
    vsync: this,
    value: math.max(0, widget.selected).toDouble(),
  );
  late final _lift = AnimationController.unbounded(vsync: this);
  double _tabWidth = 1, _dragSpeed = 0;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _move(AnimationController controller, double target) {
    if (_still) {
      controller.value = target;
    } else {
      controller.springTo(target);
    }
  }

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected && widget.selected >= 0) {
      _move(_at, widget.selected.toDouble());
    }
  }

  @override
  void dispose() {
    _at.dispose();
    _lift.dispose();
    super.dispose();
  }

  int _tabAt(double dx) =>
      ((dx - _inset) / _tabWidth).floor().clamp(0, widget.tabs.length - 1);

  void _choose(int index) {
    _move(_at, index.toDouble());
    _move(_lift, 0);
    widget.onSelected(index);
    // The choice may be refused: come back to the tab that is really shown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.selected >= 0 && widget.selected != index) {
        _move(_at, widget.selected.toDouble());
      }
    });
  }

  void _drag(double dx) {
    final to = ((dx - _inset) / _tabWidth - .5).clamp(
      -.12,
      widget.tabs.length - .88,
    );
    _dragSpeed = (to - _at.value) * 60;
    _at.value = to;
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    height: kTabBarHeight,
    child: LayoutBuilder(
      builder: (context, constraints) {
        _tabWidth = (constraints.maxWidth - 2 * _inset) / widget.tabs.length;
        return AnimatedBuilder(
          animation: Listenable.merge([_at, _lift]),
          builder: (context, _) => _bar(context),
        );
      },
    ),
  );

  Widget _bar(BuildContext context) {
    final p = Palette.of(context);
    // The drop leaves the bar while held or travelling.
    final speed = _at.isAnimating || _lift.value > .01
        ? (_at.isAnimating ? _at.velocity : _dragSpeed).abs()
        : 0.0;
    final lift = math.max(_lift.value, (speed / 8).clamp(0.0, 1.0));
    final stretch = (speed * .035).clamp(0.0, .3);
    final dropWidth = _tabWidth * (1 + stretch + .08 * lift);
    final dropHeight = _tabHeight + 20 * lift - 24 * stretch * lift;
    final dropLeft =
        _inset + _at.value * _tabWidth - (dropWidth - _tabWidth) / 2;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTapDown: (details) {
        _move(_lift, 1);
        _move(_at, _tabAt(details.localPosition.dx).toDouble());
      },
      onTapUp: (details) => _choose(_tabAt(details.localPosition.dx)),
      onTapCancel: () {
        _move(_lift, 0);
        if (widget.selected >= 0) _move(_at, widget.selected.toDouble());
      },
      onHorizontalDragStart: (details) {
        _move(_lift, 1);
        _drag(details.localPosition.dx);
      },
      onHorizontalDragUpdate: (details) => _drag(details.localPosition.dx),
      onHorizontalDragEnd: (details) => _choose(
        (_at.value + details.velocity.pixelsPerSecond.dx / _tabWidth * .08)
            .round()
            .clamp(0, widget.tabs.length - 1),
      ),
      child: SizedBox(
        height: kTabBarHeight,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            const Positioned.fill(
              child: GlassSurface(child: SizedBox.expand()),
            ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(_inset),
                child: Row(
                  textDirection: TextDirection.ltr,
                  children: [
                    for (var i = 0; i < widget.tabs.length; i++)
                      Expanded(child: _tab(p, i)),
                  ],
                ),
              ),
            ),
            // Held, it is a clear lens over them.
            if (widget.selected >= 0 && lift > .02)
              Positioned(
                left: dropLeft,
                top: (kTabBarHeight - dropHeight) / 2,
                width: dropWidth,
                height: dropHeight,
                child: IgnorePointer(
                  // No Opacity here: the lens would no longer see the bar.
                  child: GlassSurface(
                    blur: 0,
                    shadow: false,
                    zoom: 1 + .16 * lift.clamp(0, 1),
                    tint: const Color(0x0affffff),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tab(Palette p, int index) {
    final tab = widget.tabs[index];
    final near = widget.selected < 0
        ? 0.0
        : (1 - (_at.value - index).abs()).clamp(0.0, 1.0);
    final color = Color.lerp(p.muted, p.accent, near)!;
    return Semantics(
      selected: index == widget.selected,
      button: true,
      onTap: () => _choose(index),
      child: FocusableActionDetector(
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _choose(index);
              return null;
            },
          ),
        },
        child: SizedBox(
          height: _tabHeight,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(tab.icon, size: 22, color: color),
              const SizedBox(height: 2),
              Text(
                tab.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: appFont,
                  fontSize: 12,
                  height: 16 / 12,
                  fontWeight: FontWeight.w500,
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

import 'dart:ui' as ui;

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
  });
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
        color: enabled ? p.accent : p.soft,
        gradient: enabled ? p.brandGradient : null,
        opacity: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kBarControlSize / 3),
        ),
        child: InkWell(
          onTap: enabled ? onPressed : null,
          child: SizedBox(
            width: kBarControlSize,
            height: kBarControlSize,
            child: busy
                ? const Center(
                    child: SizedBox.square(
                      dimension: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                  )
                : Icon(icon, size: 23, color: enabled ? p.onBrand : p.muted),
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

/// Frosted surface used by the bar and its buttons: a translucent fill over a
/// light blur of the content scrolling underneath. The child may use ink
/// effects (InkWell) as usual.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.color,
    required this.shape,
    required this.child,
    this.gradient,
    this.opacity = .78,
    this.elevation = 0,
    this.shadowColor = const Color(0x1017231f),
  });
  final Color color;

  /// Replaces the flat fill (used for the main actions).
  final Gradient? gradient;
  final ShapeBorder shape;
  final Widget child;
  final double opacity;
  final double elevation;
  final Color shadowColor;

  @override
  Widget build(BuildContext context) {
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        color: gradient == null ? color.withValues(alpha: opacity) : null,
        gradient: gradient,
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
    return Material(
      color: Colors.transparent,
      elevation: elevation,
      shadowColor: shadowColor,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: gradient == null && opacity < 1
          ? BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: surface,
            )
          : surface,
    );
  }
}

class NavTab {
  const NavTab(this.icon, this.label);
  final IconData icon;
  final String label;
}

/// One UI style navigation: a floating pill with icons only, the selected tab
/// highlighted by its own pill and the page actions inline on the right.
/// Colors and shapes stay Arche's own.
class PillNavBar extends StatelessWidget {
  const PillNavBar({
    super.key,
    required this.tabs,
    required this.selected,
    required this.onSelected,
    this.actions,
    this.actionsWidth = 0,
  });
  final List<NavTab> tabs;
  final int selected;
  final ValueChanged<int> onSelected;
  final Widget? actions;

  /// Space kept for the actions even when a page has none, so the bar keeps
  /// the same size on every page.
  final double actionsWidth;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: GlassSurface(
                color: p.bg,
                opacity: .45,
                shape: StadiumBorder(side: BorderSide(color: p.line)),
                child: SizedBox(
                  height: kBarControlSize,
                  child: Padding(
                    // Tabs add 2 on each side: 2 + 2 here = 4, the same gap
                    // as above and below the selected pill.
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        for (var i = 0; i < tabs.length; i++)
                          Expanded(
                            child: _PillTab(
                              tab: tabs[i],
                              active: i == selected,
                              duration: duration,
                              onTap: () => onSelected(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (actionsWidth > 0) ...[
              const SizedBox(width: 12),
              SizedBox(
                width: actionsWidth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [?actions],
                ),
              ),
            ] else if (actions != null) ...[
              const SizedBox(width: 12),
              actions!,
            ],
          ],
        ),
      ),
    );
  }
}

class _PillTab extends StatelessWidget {
  const _PillTab({
    required this.tab,
    required this.active,
    required this.duration,
    required this.onTap,
  });
  final NavTab tab;
  final bool active;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      selected: active,
      button: true,
      label: tab.label,
      excludeSemantics: true,
      child: Tooltip(
        message: tab.label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOut,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: active
                  ? p.accent.withValues(alpha: .14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            alignment: Alignment.center,
            child: TweenAnimationBuilder<Color?>(
              duration: duration,
              tween: ColorTween(end: active ? p.accent : p.muted),
              builder: (context, color, _) =>
                  Icon(tab.icon, size: 23, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

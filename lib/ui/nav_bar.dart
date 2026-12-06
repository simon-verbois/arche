import 'package:flutter/material.dart';

import 'style.dart';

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
              child: Material(
                color: p.surface,
                elevation: 3,
                shadowColor: const Color(0x2217231f),
                shape: StadiumBorder(side: BorderSide(color: p.line)),
                child: SizedBox(
                  height: 64,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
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

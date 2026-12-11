import 'dart:async';

import 'package:flutter/material.dart';

import 'nav_bar.dart';
import 'style.dart';

/// The app's standard overlay button for several actions: a frosted rounded
/// square that turns into the menu itself, growing from its own corner, and
/// folds back when an action is chosen or the user taps elsewhere.
///
/// Place it as a child of a [Stack] that fills the content: it covers it (to
/// catch the tap outside) and keeps the button in the [alignment] corner.
class OverlayMenuButton<T> extends StatefulWidget {
  const OverlayMenuButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.entries,
    required this.onSelected,
    this.alignment = Alignment.bottomRight,
    this.margin = const EdgeInsets.all(16),
  });
  final String tooltip;
  final IconData icon;

  /// The actions, asked when the button is pressed (it may need the network).
  /// An empty list opens nothing.
  final FutureOr<List<SheetAction<T>>> Function() entries;
  final ValueChanged<T> onSelected;
  final Alignment alignment;
  final EdgeInsets margin;

  @override
  State<OverlayMenuButton<T>> createState() => _OverlayMenuButtonState<T>();
}

class _OverlayMenuButtonState<T> extends State<OverlayMenuButton<T>>
    with SingleTickerProviderStateMixin {
  static const _width = 216.0;
  static const _row = 46.0;
  static const _inset = 6.0;

  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    reverseDuration: const Duration(milliseconds: 180),
  );
  List<SheetAction<T>> _entries = const [];
  bool _loading = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_loading || !_controller.isDismissed) return;
    _loading = true;
    try {
      final entries = await widget.entries();
      if (!mounted || entries.isEmpty) return;
      setState(() => _entries = entries);
      await _controller.forward();
    } finally {
      _loading = false;
    }
  }

  Future<void> _close() => _controller.reverse();

  void _choose(T value) {
    unawaited(_close());
    widget.onSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final animate = !MediaQuery.disableAnimationsOf(context);
    final height = _entries.length * _row + _inset * 2;
    return PopScope(
      canPop: _controller.isDismissed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_close());
      },
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final curved = Curves.easeOutCubic.transform(_controller.value);
          final t = animate ? curved : _controller.value.roundToDouble();
          final open = _controller.value > 0;
          return Stack(
            fit: StackFit.expand,
            children: [
              if (open)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _close,
                    child: const SizedBox.expand(),
                  ),
                ),
              Align(
                alignment: widget.alignment,
                child: Padding(
                  padding: widget.margin,
                  // Also folds back on a tap outside the content (a bar).
                  child: TapRegion(
                    onTapOutside: (_) {
                      if (open) unawaited(_close());
                    },
                    child: _panel(p, t, height),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _panel(Palette p, double t, double height) {
    const size = kBarControlSize;
    final radius = BorderRadius.circular(size / 3 - 2 * t);
    final width = size + (_width - size) * t;
    final tall = size + (height - size) * t;
    // The frosted button turns into an opaque panel while it grows.
    final fill = Color.lerp(p.bg.withValues(alpha: .78), p.surface, t)!;
    final expanded = _controller.value > 0;
    return Tooltip(
      message: expanded ? '' : widget.tooltip,
      child: Material(
        color: Colors.transparent,
        elevation: 3 * t,
        shadowColor: const Color(0x2217231f),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: p.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: width,
          height: tall,
          child: DecoratedBox(
            decoration: BoxDecoration(color: fill),
            child: Stack(
              alignment: Alignment.bottomRight,
              children: [
                // The button: fades out as the menu comes in.
                Opacity(
                  opacity: (1 - t * 2.4).clamp(0.0, 1.0),
                  child: IgnorePointer(
                    ignoring: expanded,
                    child: InkWell(
                      onTap: _open,
                      child: SizedBox(
                        width: size,
                        height: size,
                        child: Icon(widget.icon, size: 23, color: p.accent),
                      ),
                    ),
                  ),
                ),
                Opacity(
                  opacity: ((t - .35) / .65).clamp(0.0, 1.0),
                  child: IgnorePointer(
                    ignoring: t < .9,
                    child: OverflowBox(
                      alignment: Alignment.bottomRight,
                      minWidth: _width,
                      maxWidth: _width,
                      minHeight: height,
                      maxHeight: height,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: _inset),
                        child: Column(
                          children: [
                            for (final entry in _entries)
                              _Row(
                                entry: entry,
                                palette: p,
                                onTap: () => _choose(entry.value),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Row<T> extends StatelessWidget {
  const _Row({required this.entry, required this.palette, required this.onTap});
  final SheetAction<T> entry;
  final Palette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final color = entry.danger ? p.danger : p.ink;
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: _OverlayMenuButtonState._row,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(
                entry.icon,
                size: 19,
                color: entry.danger ? p.danger : p.muted,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

part of 'style.dart';

/// Opens a menu against its trigger, leaving a close button in the same slot.
Future<T?> anchoredActions<T>(
  BuildContext anchor,
  List<SheetAction<T>> actions, {
  bool besideRow = false,
  Widget Function(BuildContext, VoidCallback)? closeButton,
  Widget? header,
  Set<T> dividersBefore = const {},
  Widget? Function(T)? trailing,
}) async {
  if (actions.isEmpty || ModalRoute.of(anchor)?.isCurrent == false) return null;
  final navigator = Navigator.of(anchor);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final target = anchor.findRenderObject();
  if (target is! RenderBox || !target.hasSize) return null;
  Rect bounds() =>
      target.localToGlobal(Offset.zero, ancestor: overlay) & target.size;
  final initialBounds = bounds();
  final themes = InheritedTheme.capture(from: anchor, to: navigator.context);
  final route = _MorphRoute<T>(
    barrierColor: Colors.transparent,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    transitionDuration: MediaQuery.disableAnimationsOf(anchor)
        ? Duration.zero
        : const Duration(milliseconds: 360),
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (context, animation, _) => themes.wrap(
      LayoutBuilder(
        builder: (context, constraints) {
          final rect = target.attached && target.hasSize
              ? bounds()
              : initialBounds;
          return _ActionsOverlay<T>(
            anchor: rect,
            size: constraints.biggest,
            animation: animation,
            actions: actions,
            besideRow: besideRow,
            closeButton: closeButton,
            header: header,
            dividersBefore: dividersBefore,
            trailing: trailing,
          );
        },
      ),
    ),
  );
  final picked = await navigator.push(route);
  await route.completed;
  return picked;
}

/// Opens with a bounce, closes faster: what was picked should not wait.
class _MorphRoute<T> extends RawDialogRoute<T> {
  _MorphRoute({
    required super.pageBuilder,
    required super.barrierColor,
    required super.barrierLabel,
    required super.transitionDuration,
    required super.traversalEdgeBehavior,
    required super.transitionBuilder,
  });

  @override
  Duration get reverseTransitionDuration => transitionDuration * .6;
}

class _Overshoot extends Curve {
  const _Overshoot();

  @override
  double transformInternal(double t) {
    final u = t - 1;
    return 1 + u * u * (2.1 * u + 1.1);
  }
}

class _ActionsOverlay<T> extends StatelessWidget {
  const _ActionsOverlay({
    required this.anchor,
    required this.size,
    required this.animation,
    required this.actions,
    required this.besideRow,
    required this.closeButton,
    required this.header,
    required this.dividersBefore,
    required this.trailing,
  });

  final Rect anchor;
  final Size size;
  final Animation<double> animation;
  final List<SheetAction<T>> actions;
  final bool besideRow;
  final Widget Function(BuildContext, VoidCallback)? closeButton;
  final Widget? header;
  final Set<T> dividersBefore;
  final Widget? Function(T)? trailing;

  @override
  Widget build(BuildContext context) {
    const gap = 8.0;
    final palette = Palette.of(context);
    final media = MediaQuery.of(context);
    final ltr = Directionality.of(context) == TextDirection.ltr;
    final left = media.padding.left + gap;
    final right = math.max(left, size.width - media.padding.right - gap);
    final top = media.padding.top + gap;
    final bottom =
        size.height -
        math.max(media.padding.bottom, media.viewInsets.bottom) -
        gap;
    final button = besideRow
        ? Rect.fromCenter(
            center: Offset(
              ltr ? anchor.right - 28 : anchor.left + 28,
              anchor.center.dy,
            ),
            width: 44,
            height: 44,
          )
        : anchor;
    final spaceAbove = button.top - gap - top;
    final spaceBelow = bottom - button.bottom - gap;
    final above = spaceAbove >= spaceBelow;
    final width = math.min(300.0, right - left);
    // The panel grows out of the button, overshooting a little, and goes back
    // into it without bouncing.
    final progress = CurvedAnimation(
      parent: animation,
      curve: const _Overshoot(),
      reverseCurve: Curves.easeInCubic,
    );
    final panelLeft = (ltr ? button.right - width : button.left).clamp(
      left,
      right - width,
    );
    final close = () => Navigator.pop(context);
    return Stack(
      children: [
        AnimatedBuilder(
          animation: progress,
          builder: (context, panel) {
            final t = progress.value;
            final grown = t.clamp(0.0, 1.0);
            // From the edges of the button to those of the open panel.
            final edge = ui.lerpDouble(
              above ? size.height - button.bottom : button.top,
              above ? size.height - button.top + gap : button.bottom + gap,
              t,
            )!;
            final side = ltr
                ? ui.lerpDouble(
                    size.width - button.right,
                    size.width - panelLeft - width,
                    grown,
                  )!
                : ui.lerpDouble(button.left, panelLeft, grown)!;
            return Positioned(
              left: ltr ? null : side,
              right: ltr ? side : null,
              top: above ? null : edge,
              bottom: above ? edge : null,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.max(0, above ? spaceAbove : spaceBelow),
                ),
                child: GlassSurface(
                  // The glass only looks behind once the panel stopped growing.
                  live: animation.isCompleted,
                  radius: ui.lerpDouble(button.shortestSide / 2, 28, grown)!,
                  blur: 14,
                  // Denser than a bar: the rows underneath must not compete
                  // with the labels.
                  tint: palette.surface.withValues(
                    alpha: palette.dark ? .72 : .9,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: math.min(button.width, width),
                      minHeight: button.height * (1 - grown),
                    ),
                    child: Align(
                      alignment: above
                          ? AlignmentDirectional.bottomEnd
                          : AlignmentDirectional.topEnd,
                      widthFactor: ui.lerpDouble(button.width / width, 1, t),
                      heightFactor: math.max(0, t),
                      child: Opacity(
                        opacity: ((grown - .25) / .75).clamp(0, 1),
                        // Drawn at the size of the glass while it grows.
                        child: Transform.scale(
                          scale: ui.lerpDouble(button.width / width, 1, grown)!,
                          alignment:
                              (above
                                      ? AlignmentDirectional.bottomEnd
                                      : AlignmentDirectional.topEnd)
                                  .resolve(Directionality.of(context)),
                          child: SizedBox(width: width, child: panel),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            role: SemanticsRole.menu,
            child: ListView(
              primary: false,
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 6),
              children: [
                ?header,
                for (final item in actions) ...[
                  if (dividersBefore.contains(item.value)) const SheetDivider(),
                  PopupMenuItem<T>(
                    value: item.value,
                    child: Row(
                      children: [
                        Icon(
                          item.icon,
                          size: 19,
                          color: item.danger ? palette.danger : palette.muted,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.label,
                                style: TextStyle(
                                  fontSize: 14,
                                  color: item.danger
                                      ? palette.danger
                                      : palette.ink,
                                ),
                              ),
                              if (item.detail case final detail?)
                                Text(
                                  detail,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: palette.muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        ?trailing?.call(item.value),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        Positioned.fromRect(
          rect: button,
          child:
              closeButton?.call(context, close) ??
              Material(
                color: palette.surface,
                borderRadius: BorderRadius.circular(11),
                child: ArcheIconButton(
                  icon: LucideIcons.x,
                  tooltip: MaterialLocalizations.of(context).closeButtonLabel,
                  onPressed: close,
                  width: button.width,
                  height: button.height,
                ),
              ),
        ),
      ],
    );
  }
}

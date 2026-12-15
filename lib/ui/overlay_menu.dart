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
  final route = RawDialogRoute<T>(
    barrierColor: Colors.transparent,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
    transitionDuration: MediaQuery.disableAnimationsOf(anchor)
        ? Duration.zero
        : const Duration(milliseconds: 220),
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
    final progress = animation.drive(CurveTween(curve: Curves.easeInOutCubic));
    final close = () => Navigator.pop(context);
    return Stack(
      children: [
        Positioned(
          left: (ltr ? button.right - width : button.left).clamp(
            left,
            right - width,
          ),
          width: width,
          top: above ? null : button.bottom + gap,
          bottom: above ? size.height - button.top + gap : null,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(0, above ? spaceAbove : spaceBelow),
            ),
            child: Material(
              color: palette.surface,
              elevation: 6,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: palette.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: SizeTransition(
                sizeFactor: progress,
                alignment: above ? Alignment.bottomCenter : Alignment.topCenter,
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
                        if (dividersBefore.contains(item.value))
                          const SheetDivider(),
                        PopupMenuItem<T>(
                          value: item.value,
                          child: Row(
                            children: [
                              Icon(
                                item.icon,
                                size: 19,
                                color: item.danger
                                    ? palette.danger
                                    : palette.muted,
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

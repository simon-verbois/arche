part of 'style.dart';

/// Opens an action menu at the control that triggered it.
Future<T?> anchoredActions<T>(
  BuildContext anchor,
  List<SheetAction<T>> actions, {
  bool besideRow = false,
}) async {
  if (actions.isEmpty) return null;
  final overlay =
      Navigator.of(anchor).overlay!.context.findRenderObject()! as RenderBox;
  final button = anchor.findRenderObject()! as RenderBox;
  final p = Palette.of(anchor);
  final origin = button.localToGlobal(Offset.zero, ancestor: overlay);
  final bounds = origin & button.size;
  final above = bounds.center.dy > overlay.size.height / 2;
  final edge = besideRow
      ? (above ? bounds.top : bounds.bottom)
      : (above ? bounds.bottom : bounds.top);
  final top = above
      ? math.max(0.0, edge - actions.length * kMinInteractiveDimension - 16)
      : edge;
  final left = besideRow ? bounds.right : bounds.left;
  return showMenu<T>(
    context: anchor,
    position: RelativeRect.fromRect(
      Rect.fromLTRB(left, top, bounds.right, math.max(top, bounds.bottom)),
      Offset.zero & overlay.size,
    ),
    items: [
      for (final item in actions)
        PopupMenuItem<T>(
          value: item.value,
          child: Row(
            children: [
              Icon(
                item.icon,
                size: 19,
                color: item.danger ? p.danger : p.muted,
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Text(
                  item.label,
                  style: TextStyle(
                    fontSize: 14,
                    color: item.danger ? p.danger : p.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

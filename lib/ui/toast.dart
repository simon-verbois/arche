import 'dart:async';

import 'package:flutter/material.dart';

import 'style.dart';

/// Short messages shown at the bottom of the screen, just above the navigation
/// bar, as green banners with an optional action. Up to [maxToasts] are stacked
/// (the oldest leaves when a new one arrives); each one disappears by itself or
/// when swiped down.
const int maxToasts = 3;

/// Height of the navigation bar the messages stay above, and the gap to it.
const double toastLift = 72 + 14;

class ToastHandle {
  ToastHandle._(this._toasts, this.id);
  final Toasts _toasts;
  final int id;

  /// Removes the message now (no effect once it has gone).
  void dismiss() => _toasts._remove(id);
}

class _Toast {
  _Toast(this.id, this.message, this.busy, this.action);
  final int id;
  final String message;
  final bool busy;
  (String, VoidCallback)? action;
  Timer? timer;
}

class Toasts extends ChangeNotifier {
  Toasts._();
  static final instance = Toasts._();

  final _items = <_Toast>[];
  int _next = 0;

  List<_Toast> get _visible => List.unmodifiable(_items);

  /// Number of messages currently shown.
  int get length => _items.length;

  /// Shows [message]. [busy] adds a spinner and keeps it until dismissed (with
  /// a long safety timeout) for work in progress.
  ToastHandle show(
    String message, {
    bool busy = false,
    Duration duration = const Duration(milliseconds: 2800),
    (String, VoidCallback)? action,
  }) {
    final same = _items.where((item) => item.message == message).firstOrNull;
    final toast = same ?? _Toast(_next++, message, busy, action);
    toast.action = action;
    toast.timer?.cancel();
    toast.timer = Timer(
      busy ? const Duration(minutes: 2) : duration,
      () => _remove(toast.id),
    );
    if (same == null) {
      _items.add(toast);
      while (_items.length > maxToasts) {
        _items.removeAt(0).timer?.cancel();
      }
    }
    notifyListeners();
    return ToastHandle._(this, toast.id);
  }

  void _remove(int id) {
    final index = _items.indexWhere((item) => item.id == id);
    if (index < 0) return;
    _items.removeAt(index).timer?.cancel();
    notifyListeners();
  }

  /// Removes everything (the app goes to the background).
  void clear() {
    if (_items.isEmpty) return;
    for (final item in _items) {
      item.timer?.cancel();
    }
    _items.clear();
    notifyListeners();
  }
}

/// Shows a short message at the bottom of the screen.
ToastHandle showToast(
  String message, {
  bool busy = false,
  Duration duration = const Duration(milliseconds: 2800),
  (String, VoidCallback)? action,
}) => Toasts.instance.show(
  message,
  busy: busy,
  duration: duration,
  action: action,
);

/// Draws the stack of messages above [child]; it sits above every route, so
/// sheets and dialogs do not hide it either.
class ToastHost extends StatefulWidget {
  const ToastHost({super.key, required this.child});
  final Widget child;
  @override
  State<ToastHost> createState() => _ToastHostState();
}

class _ToastHostState extends State<ToastHost> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A message must not wait for the user's return: it would be stale.
    if (state != AppLifecycleState.resumed &&
        state != AppLifecycleState.inactive) {
      Toasts.instance.clear();
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      widget.child,
      ListenableBuilder(
        listenable: Toasts.instance,
        builder: (context, _) {
          final toasts = Toasts.instance._visible;
          if (toasts.isEmpty) return const SizedBox.shrink();
          final p = Palette.of(context);
          return Positioned(
            left: 16,
            right: 16,
            // Clears the navigation bar of the main screen.
            bottom: MediaQuery.paddingOf(context).bottom + toastLift,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final toast in toasts)
                  _ToastTile(
                    key: ValueKey(toast.id),
                    toast: toast,
                    palette: p,
                    dismiss: () => Toasts.instance._remove(toast.id),
                  ),
              ],
            ),
          );
        },
      ),
    ],
  );
}

const _toastInk = Color(0xff1b1a23);

class _ToastTile extends StatelessWidget {
  const _ToastTile({
    super.key,
    required this.toast,
    required this.palette,
    required this.dismiss,
  });
  final _Toast toast;
  final Palette palette;
  final VoidCallback dismiss;

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final animate = !MediaQuery.disableAnimationsOf(context);
    final action = toast.action;
    return Dismissible(
      key: ValueKey('toast-${toast.id}'),
      direction: DismissDirection.down,
      onDismissed: (_) => dismiss(),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: animate ? 0 : 1, end: 1),
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        builder: (context, value, child) => Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, (1 - value) * 12),
            child: child,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: p.positive,
            elevation: 0,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                action == null ? 14 : 8,
                action == null ? 16 : 8,
                action == null ? 14 : 8,
              ),
              child: Row(
                children: [
                  if (toast.busy) ...[
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _toastInk,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      toast.message,
                      style: const TextStyle(color: _toastInk, fontSize: 15),
                    ),
                  ),
                  if (action != null)
                    TextButton(
                      style: TextButton.styleFrom(
                        foregroundColor: _toastInk,
                        textStyle: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      onPressed: () {
                        dismiss();
                        action.$2();
                      },
                      child: Text(action.$1),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

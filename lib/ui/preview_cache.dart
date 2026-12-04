import 'dart:async';
import 'dart:typed_data';

/// A byte-bounded, least-recently-used cache for authenticated thumbnails.
class PreviewCache {
  PreviewCache({this.maxBytes = 64 * 1024 * 1024});
  final int maxBytes;
  final _entries = <String, Future<Uint8List>>{};
  final _sizes = <String, int>{};
  var _bytes = 0;

  Future<Uint8List> get(String key, Future<Uint8List> Function() load) {
    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing;
      return existing;
    }

    final future = load();
    _entries[key] = future;
    unawaited(
      future.then<void>(
        (value) {
          if (!identical(_entries[key], future)) return;
          _sizes[key] = value.length;
          _bytes += value.length;
          while (_bytes > maxBytes && _entries.isNotEmpty) {
            final oldest = _entries.keys.first;
            _entries.remove(oldest);
            _bytes -= _sizes.remove(oldest) ?? 0;
          }
        },
        onError: (Object _) {
          if (identical(_entries[key], future)) {
            _entries.remove(key);
            _sizes.remove(key);
          }
        },
      ),
    );
    return future;
  }

  void clear() {
    _entries.clear();
    _sizes.clear();
    _bytes = 0;
  }
}

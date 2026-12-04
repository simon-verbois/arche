import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:folira/ui/preview_cache.dart';

void main() {
  test(
    'thumbnail cache evicts the least recently used entries by bytes',
    () async {
      final cache = PreviewCache(maxBytes: 10);
      final loads = <String, int>{};
      Future<Uint8List> load(String key, int size) {
        loads[key] = (loads[key] ?? 0) + 1;
        return Future.value(Uint8List(size));
      }

      await cache.get('a', () => load('a', 4));
      await cache.get('b', () => load('b', 4));
      await cache.get('c', () => load('c', 4));
      await Future<void>.delayed(Duration.zero);
      expect(loads, {'a': 1, 'b': 1, 'c': 1});

      // Refresh B, then insert D. C must be evicted before B.
      await cache.get('b', () => load('b', 4));
      await cache.get('d', () => load('d', 4));
      await Future<void>.delayed(Duration.zero);
      await cache.get('b', () => load('b', 4));
      expect(loads['b'], 1);
      await cache.get('c', () => load('c', 4));
      expect(loads['c'], 2);

      cache.clear();
      await cache.get('b', () => load('b', 4));
      expect(loads['b'], 2);
    },
  );
}

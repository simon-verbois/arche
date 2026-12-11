import 'dart:convert';

import 'package:arche/cloud/session.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'stale clients preserve removals, selection and rotated tokens',
    () async {
      Account account(String user) => Account(
        Uri.https('example.org'),
        user,
        user,
        'client',
        'https://example.org',
        const [],
        'old',
        'refresh',
        null,
      );
      final first = account('first'), second = account('second');
      void seed() => FlutterSecureStorage.setMockInitialValues({
        'arche.sessions': jsonEncode({
          'active': first.id,
          'accounts': [first.toJson(), second.toJson()],
        }),
      });
      seed();
      final foreground = Sessions(), provider = Sessions();
      await foreground.load();
      await provider.load();
      first.access = 'rotated';
      seed();
      await foreground.select(second.id);
      await provider.renew(provider.accounts.first);
      expect(provider.accounts.first.access, 'rotated');
      await foreground.remove(first.id);
      await expectLater(
        provider.renew(provider.accounts.first),
        throwsStateError,
      );
      final restored = Sessions();
      await restored.load();
      expect(restored.active, second.id);
      expect(restored.accounts.map((a) => a.id), [second.id]);
    },
  );
}

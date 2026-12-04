import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/opencloud.dart';
import 'package:folira/cloud/session.dart';
import 'package:folira/cloud/storage.dart';
import 'package:folira/ui/preferences.dart';
import 'package:folira/ui/reader.dart';
import 'package:folira/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

AccountStorage _storage() => AccountStorage(
  OpenCloud(
    Sessions(),
    Account(
      Uri.parse('https://example.org'),
      'user',
      'User',
      'client',
      'https://example.org',
      const [],
      'token',
      null,
      null,
      basic: true,
    ),
  ),
  Directory.current,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('external Markdown images are blocked by default', (
    tester,
  ) async {
    final storage = _storage();
    addTearDown(storage.dispose);
    final file = CloudFile(
      uri: Uri.parse('https://example.org/dav/README.md'),
      name: 'README.md',
      folder: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: const Palette(false).theme(),
        home: Scaffold(
          body: MarkdownContent(
            storage: storage,
            file: file,
            source: '![Tracker](https://tracker.invalid/pixel.png)',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('External image blocked'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('external images can be explicitly enabled in Settings', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({'language': 'en'});
    final preferences = Preferences(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: const Palette(false).theme(),
        home: SettingsPage(preferences),
      ),
    );
    await tester.pumpAndSettle();

    final label = find.text('External Markdown images');
    expect(preferences.enabled('externalImages'), isFalse);
    await tester.ensureVisible(label);
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(preferences.enabled('externalImages'), isTrue);
    expect(tester.takeException(), isNull);
  });
}

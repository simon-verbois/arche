import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/ui/changelog.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('displayChangelog removes only empty introductory sections', () {
    const source = '''
# Changelog

## [Unreleased]

## [1.0.0] - 2026-01-01

- First release.
''';
    expect(
      displayChangelog(source),
      '## [1.0.0] - 2026-01-01\n\n- First release.',
    );
    const unreleased = '''
# Changelog

## [Unreleased]

### Added

- Next feature.
''';
    expect(displayChangelog(unreleased), contains('- Next feature.'));
    expect(displayChangelog(unreleased), contains('## [Unreleased]'));
  });

  testWidgets('About opens the bundled changelog above OpenCloud', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({'language': 'fr'});
    final preferences = Preferences(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: const Palette(false).theme(),
        home: SettingsPage(preferences),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.getCenter(find.text('Changelog')).dy,
      lessThan(tester.getCenter(find.text('OpenCloud')).dy),
    );
    await tester.ensureVisible(find.text('Changelog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Changelog'));
    await tester.pumpAndSettle();

    expect(find.text('Changelog'), findsOneWidget);
    expect(
      tester.widget<Markdown>(find.byType(Markdown)).data,
      contains('Align the complete interface'),
    );
    expect(tester.takeException(), isNull);
  });
}

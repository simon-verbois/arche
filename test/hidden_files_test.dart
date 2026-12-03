import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/opencloud.dart';
import 'package:folira/ui/preferences.dart';
import 'package:folira/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dotfiles are filtered unless hidden files are enabled', () {
    final visible = CloudFile(
      uri: Uri.parse('https://example.org/Notes.txt'),
      name: 'Notes.txt',
      folder: false,
    );
    final hidden = CloudFile(
      uri: Uri.parse('https://example.org/.personal_data_export.json'),
      name: '.personal_data_export.json',
      folder: false,
    );
    expect(visibleCloudFiles([visible, hidden], false), [visible]);
    expect(visibleCloudFiles([visible, hidden], true), [visible, hidden]);
  });

  testWidgets('hidden files setting is off by default and can be enabled', (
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
        home: SettingsPage(preferences, accounts: () async {}),
      ),
    );
    await tester.pumpAndSettle();

    final label = find.text('Afficher les fichiers cachés');
    final control = find.descendant(
      of: find.ancestor(of: label, matching: find.byType(ListTile)),
      matching: find.byType(FoliraSwitch),
    );
    expect(tester.widget<FoliraSwitch>(control).value, isFalse);
    await tester.ensureVisible(label);
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(preferences.enabled('hidden'), isTrue);
    expect(tester.widget<FoliraSwitch>(control).value, isTrue);
    expect(tester.takeException(), isNull);
  });
}

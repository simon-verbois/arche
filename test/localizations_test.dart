import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/ui/localizations.dart';
import 'package:folira/ui/preferences.dart';
import 'package:folira/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('loads every additional language with preserved placeholders', () async {
    await loadTranslations();
    expect(translate('de', 'Files'), 'Dateien');
    expect(translate('es', 'Choose this folder'), 'Elegir esta carpeta');
    expect(translate('it', 'Accounts'), 'Account');
    expect(translate('nl', 'Accounts and instances'), 'Accounts en instanties');
    expect(translate('pt', 'Make available offline'), 'Disponibilizar offline');
    expect(
      translate('de', r'Move ${files.single.name} to trash?'),
      contains(r'${files.single.name}'),
    );
    expect(translate('en', 'Files'), 'Files');
    expect(translate('unknown', 'Files'), 'Files');
  });

  test('supports all additional locales in preferences', () async {
    for (final code in ['de', 'es', 'it', 'nl', 'pt']) {
      SharedPreferences.setMockInitialValues({'language': code});
      final preferences = Preferences(await SharedPreferences.getInstance());
      expect(preferences.locale?.languageCode, code);
    }
  });

  testWidgets('uses localized translations and plural forms', (tester) async {
    await loadTranslations();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        supportedLocales: appLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (context) => Text(
            '${tr(context, 'Dateien', 'Files')} · ${amount(context, 2, 'élément', 'item')}',
            textDirection: TextDirection.ltr,
          ),
        ),
      ),
    );
    expect(find.textContaining('Dateien'), findsOneWidget);
    expect(find.textContaining('2 Elemente'), findsOneWidget);
  });
}

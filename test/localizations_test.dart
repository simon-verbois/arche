import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/ui/localizations.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/style.dart';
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

  test('every English string used in the code has every translation', () {
    final call = RegExp(
      r"(?<![\w.])(?:tr\(\s*context\s*,|_?t\(|count\()\s*"
      r"(?:'(?:[^'\\]|\\.)*'\s*)+,\s*"
      r"((?:'(?:[^'\\]|\\.)*'\s*)+)",
      dotAll: true,
    );
    final literal = RegExp(r"'((?:[^'\\]|\\.)*)'");
    final used = <String>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final match in call.allMatches(file.readAsStringSync())) {
        final english = literal
            .allMatches(match.group(1)!)
            .map((part) => part.group(1)!)
            .join()
            .replaceAllMapped(
              RegExp(r'\\(.)'),
              (m) => m.group(1) == 'n' ? '\n' : m.group(1)!,
            );
        used.add(english);
      }
    }
    expect(used.length, greaterThan(300));
    for (final code in ['de', 'es', 'it', 'nl', 'pt']) {
      final translations = jsonDecode(
        File('assets/translations/$code.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final missing = used.where((text) => !translations.containsKey(text));
      expect(missing, isEmpty, reason: 'missing in $code.json');
    }
  });
}

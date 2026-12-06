import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const appLocales = [
  Locale('en'),
  Locale('fr'),
  Locale('de'),
  Locale('es'),
  Locale('it'),
  Locale('nl'),
  Locale('pt'),
];

const languageNames = {
  'system': 'System',
  'en': 'English',
  'fr': 'Français',
  'de': 'Deutsch',
  'es': 'Español',
  'it': 'Italiano',
  'nl': 'Nederlands',
  'pt': 'Português',
};

final _translations = <String, Map<String, String>>{};
var _loaded = false;

Future<void> loadTranslations() async {
  if (_loaded) return;
  await Future.wait([
    for (final code in appLocales.map((locale) => locale.languageCode))
      if (code != 'en' && code != 'fr')
        rootBundle.loadString('assets/translations/$code.json').then((source) {
          _translations[code] = (jsonDecode(source) as Map<String, dynamic>)
              .map((key, value) => MapEntry(key, value as String));
        }),
  ]);
  _loaded = true;
}

String translate(String languageCode, String english) =>
    _translations[languageCode]?[english] ?? english;

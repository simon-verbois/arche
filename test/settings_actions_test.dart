import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StorageProbe extends AccountStorage {
  _StorageProbe(Account account)
    : super(OpenCloud(Sessions(), account), Directory.systemTemp);

  int measurements = 0;

  @override
  Future<int> size({bool pinned = false}) async {
    measurements++;
    return 1024;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('account and space actions are available from Settings', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({'language': 'fr'});
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    final server = Uri.https('example.org');
    final usage = _StorageProbe(
      Account(
        server,
        'demo',
        'Demo',
        'client',
        server.origin,
        const [],
        '',
        null,
        null,
      ),
    );
    addTearDown(usage.dispose);
    var added = 0,
        reconnected = 0,
        removed = 0,
        spaces = 0,
        storage = 0,
        switched = 0;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: const Palette(false).theme(),
        home: SettingsPage(
          preferences,
          storage: usage,
          accountItems: [
            ListTile(title: const Text('Compte test'), onTap: () => switched++),
          ],
          createSpace: () async => spaces++,
          showStorage: () async => storage++,
          addAccount: () async => added++,
          reconnectAccount: () async => reconnected++,
          removeAccount: () async => removed++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Thème'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Sombre')),
    );
    await tester.pumpAndSettle();
    expect(preferences.theme, ThemeMode.dark);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('Langue'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);

    // Choices with icons open a page of their own.
    await tester.tap(find.text('Onglet d’accueil par défaut'));
    await tester.pumpAndSettle();
    expect(find.byType(ChoicePage), findsOneWidget);
    await tester.tap(find.text('Favoris'));
    await tester.pumpAndSettle();
    expect(find.byType(ChoicePage), findsNothing);
    expect(preferences.value('homeTab', 'files'), 'favorites');

    for (final (label, expected) in [
      ('Compte test', () => switched),
      ('Ajouter une instance', () => added),
      ('Reconnecter ce compte', () => reconnected),
      ('Déconnecter et supprimer le compte', () => removed),
      ('Créer un espace', () => spaces),
      ('Stockage utilisé', () => storage),
    ]) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(expected(), 1);
    }
    expect(usage.measurements, 2);
    await preferences.put('hidden', true);
    await tester.pumpAndSettle();
    expect(usage.measurements, 2);
    expect(tester.takeException(), isNull);
  });
}

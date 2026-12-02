import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/session.dart';
import 'package:folira/main.dart';
import 'package:folira/ui/preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('invites a French-speaking user to connect an instance', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'language': 'fr'});
    final preferences = Preferences(await SharedPreferences.getInstance());
    await tester.pumpWidget(Folira(preferences, Sessions()));
    await tester.pumpAndSettle();
    expect(find.text('Mes fichiers'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Se connecter'));
    await tester.pumpAndSettle();
    expect(find.text('URL OpenCloud'), findsOneWidget);
    await tester.tap(find.text('Utiliser un jeton d’application'));
    await tester.pumpAndSettle();
    expect(find.text('Nom d’utilisateur'), findsOneWidget);
    expect(find.text('Jeton d’application'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

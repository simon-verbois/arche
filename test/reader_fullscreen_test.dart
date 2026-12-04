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

class _ImageStorage extends AccountStorage {
  _ImageStorage(this.image)
    : super(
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
  final File image;

  @override
  Future<File> fileFor(CloudFile file, {bool allowStale = true}) async => image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'image reader uses full width and toggles immersive mode on tap',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({'language': 'fr'});
      final preferences = Preferences(await SharedPreferences.getInstance());
      final file = CloudFile(
        uri: Uri.parse('https://example.org/Horaire.jpg'),
        name: 'Horaire.jpg',
        folder: false,
        mime: 'image/jpeg',
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          supportedLocales: const [Locale('fr')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: const Palette(false).theme(),
          home: ReaderPage(
            file: file,
            storage: _ImageStorage(File('assets/brand/app-icon.png')),
            preferences: preferences,
            siblings: [file],
            onMenu: (_) async {},
            open: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byType(InteractiveViewer)).width, 390);
      expect(find.byTooltip('Plein écran'), findsNothing);
      await tester.tap(find.byKey(const Key('readingDocument')));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('Quitter le plein écran'), findsNothing);
      await tester.tap(find.byKey(const Key('readingDocument')));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

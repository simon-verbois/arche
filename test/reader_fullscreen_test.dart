import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/reader.dart';
import 'package:arche/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ImageStorage extends AccountStorage {
  _ImageStorage(this.image, {this.images = const {}})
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
  final Map<String, File> images;
  final requested = <String>[];

  @override
  Future<File> fileFor(CloudFile file, {bool allowStale = true}) async {
    requested.add(file.name);
    return images[file.name] ?? image;
  }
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
      String? chosen;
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
            share: (selected) async {
              chosen = selected.name;
            },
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
      tester.view.physicalSize = const Size(390, 320);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions'));
      await tester.pumpAndSettle();
      expect(find.text('Rotation').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Partager'));
      await tester.pumpAndSettle();
      expect(chosen, file.name);
      expect(find.byTooltip('Actions'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('preloads adjacent images and reuses them when swiping', (
    tester,
  ) async {
    final temporary = Directory.systemTemp.createTempSync('reader-photos-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final photos = [
      for (var index = 1; index <= 5; index++)
        CloudFile(
          uri: Uri.parse('https://example.org/image-$index.png'),
          name: 'image-$index.png',
          folder: false,
          mime: 'image/png',
        ),
    ];
    final image = File('assets/brand/app-icon.png');
    final images = {
      for (final photo in photos)
        photo.name: image.copySync('${temporary.path}/${photo.name}'),
    };
    final storage = _ImageStorage(image, images: images);
    addTearDown(storage.dispose);
    SharedPreferences.setMockInitialValues({});
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPage(
          file: photos[2],
          storage: storage,
          preferences: preferences,
          siblings: photos,
          share: (_) async {},
          open: (_) async {},
        ),
      ),
    );

    final nextImage = FileImage(images['image-4.png']!);
    for (
      var attempt = 0;
      attempt < 30 && storage.requested.length < 3;
      attempt++
    ) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    expect(storage.requested, ['image-3.png', 'image-4.png', 'image-2.png']);
    expect(
      PaintingBinding.instance.imageCache.statusForKey(nextImage).keepAlive,
      isTrue,
    );

    await tester.drag(find.byType(InteractiveViewer), const Offset(-240, 0));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.widget<Image>(find.byType(Image)).image, nextImage);
    expect(
      storage.requested.where((name) => name == 'image-4.png'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });
}

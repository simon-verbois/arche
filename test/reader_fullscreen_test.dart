import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/reader.dart';
import 'package:arche/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _account = Account(
  Uri.https('example.org'),
  'user',
  'User',
  'client',
  'https://example.org',
  const [],
  'token',
  null,
  null,
  basic: true,
);

class _PreviewCloud extends OpenCloud {
  _PreviewCloud() : super(Sessions(), _account);

  Uri? requested;

  @override
  Future<Uint8List> bytes(
    Uri uri, {
    int limit = 5 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    requested = uri;
    throw const SocketException('No preview');
  }
}

class _ImageStorage extends AccountStorage {
  _ImageStorage(this.image, {this.images = const {}})
    : super(OpenCloud(Sessions(), _account), Directory.current);
  final File image;
  final Map<String, File> images;
  final requested = <String>[];

  @override
  Future<File> fileFor(CloudFile file, {bool allowStale = true}) async {
    requested.add(file.name);
    return images[file.name] ?? image;
  }
}

class _OfficeStorage extends AccountStorage {
  _OfficeStorage(OpenCloud cloud) : super(cloud, Directory.current);

  final original = Completer<File>();
  CloudFile? requested;

  @override
  Future<File> fileFor(CloudFile file, {bool allowStale = true}) {
    requested = file;
    return original.future;
  }
}

String _testPdf({List<Size> pages = const [Size(600, 800)]}) {
  const drawing = '0.1 0.4 0.8 rg 120 400 360 8 re f\n';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [${[for (var i = 0; i < pages.length; i++) '${3 + i} 0 R'].join(' ')}] /Count ${pages.length} >>',
    for (var i = 0; i < pages.length; i++)
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${pages[i].width.toInt()} ${pages[i].height.toInt()}] /Contents ${3 + pages.length} 0 R >>',
    '<< /Length ${drawing.length} >>\nstream\n${drawing}endstream',
  ];
  var source = '%PDF-1.4\n';
  final offsets = <int>[];
  for (final (index, object) in objects.indexed) {
    offsets.add(source.length);
    source += '${index + 1} 0 obj\n$object\nendobj\n';
  }
  final xref = source.length;
  return '$source'
      'xref\n0 ${objects.length + 1}\n0000000000 65535 f \n'
      '${offsets.map((offset) => '${offset.toString().padLeft(10, '0')} 00000 n \n').join()}'
      'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a zoomed PDF stays fixed while app and system bars change', (
    tester,
  ) async {
    const systemBars = FakeViewPadding(top: 26, bottom: 24);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = tester.view.viewPadding = systemBars;
    addTearDown(tester.view.reset);
    final directory = Directory.systemTemp.createTempSync('arche-pdf-');
    addTearDown(() => directory.deleteSync(recursive: true));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => directory.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
    final pdf = File('${directory.path}/sample.pdf')
      ..writeAsStringSync(_testPdf());
    final storage = _ImageStorage(pdf);
    addTearDown(storage.dispose);
    SharedPreferences.setMockInitialValues({});
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    final viewer = find.byType(PdfViewer);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderPage(
            file: CloudFile(
              uri: Uri.file(pdf.path),
              name: 'sample.pdf',
              folder: false,
            ),
            storage: storage,
            preferences: preferences,
            siblings: const [],
            share: (_) async {},
            open: (_) async {},
          ),
        ),
      );
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (viewer.evaluate().isNotEmpty &&
            tester.widget<PdfViewer>(viewer).controller!.isReady) {
          return;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    final controller = tester.widget<PdfViewer>(viewer).controller!;
    expect(controller.isReady, isTrue);
    await controller.goToPosition(
      documentOffset: const Offset(75, 135),
      zoom: 1.6,
    );
    await tester.pump();

    final area = tester.getRect(viewer);
    final matrix = controller.value.clone();
    const documentPoint = Offset(225, 400);
    final anchor = controller.documentToGlobal(documentPoint);
    expect(anchor, isNotNull);
    expect(area.contains(anchor!), isTrue);
    void expectSameView() {
      expect(tester.getRect(viewer), area);
      expect(controller.value, matrix);
      expect(controller.documentToGlobal(documentPoint), anchor);
    }

    await tester.tapAt(area.center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 80));
    expectSameView();
    tester.view.padding = tester.view.viewPadding = FakeViewPadding.zero;
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(AppBar), findsNothing);
    expectSameView();

    tester.view.padding = tester.view.viewPadding = systemBars;
    await tester.pump();
    expectSameView();
    await tester.tapAt(area.center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.byType(AppBar), findsOneWidget);
    expectSameView();
    expect(storage.requested, ['sample.pdf']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (name, pages) in [
    ('a single portrait page', const [Size(595, 842)]),
    ('a single landscape page', const [Size(842, 595)]),
    (
      'a landscape page among portrait pages',
      const [Size(595, 842), Size(842, 595), Size(595, 842)],
    ),
  ]) {
    testWidgets('$name opens as wide as the screen', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final directory = Directory.systemTemp.createTempSync('arche-pdf-');
      addTearDown(() => directory.deleteSync(recursive: true));
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        pathProvider,
        (_) async => directory.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
      final pdf = File('${directory.path}/sample.pdf')
        ..writeAsStringSync(_testPdf(pages: pages));
      final storage = _ImageStorage(pdf);
      addTearDown(storage.dispose);
      SharedPreferences.setMockInitialValues({});
      final preferences = Preferences(await SharedPreferences.getInstance());
      addTearDown(preferences.dispose);
      final viewer = find.byType(PdfViewer);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: ReaderPage(
              file: CloudFile(
                uri: Uri.file(pdf.path),
                name: 'sample.pdf',
                folder: false,
              ),
              storage: storage,
              preferences: preferences,
              siblings: const [],
              share: (_) async {},
              open: (_) async {},
            ),
          ),
        );
        for (var attempt = 0; attempt < 100; attempt++) {
          await tester.pump(const Duration(milliseconds: 16));
          if (viewer.evaluate().isNotEmpty &&
              tester.widget<PdfViewer>(viewer).controller!.isReady) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await tester.pump(const Duration(milliseconds: 200));
      });
      final controller = tester.widget<PdfViewer>(viewer).controller!;
      expect(controller.isReady, isTrue);
      final width = tester.getRect(viewer).width;
      for (final rect in controller.layout.pageLayouts) {
        // Fitted to the width of the screen (up to its small margin), never
        // wider: the picture of a page cropped on both sides is the bug.
        expect(
          rect.width * controller.currentZoom,
          inInclusiveRange(width - 24, width),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('the first and last pages are not hidden by the bars', (
    tester,
  ) async {
    const systemBars = FakeViewPadding(top: 26, bottom: 24);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = tester.view.viewPadding = systemBars;
    addTearDown(tester.view.reset);
    final directory = Directory.systemTemp.createTempSync('arche-pdf-');
    addTearDown(() => directory.deleteSync(recursive: true));
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => directory.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
    final pdf = File('${directory.path}/sample.pdf')
      ..writeAsStringSync(
        _testPdf(pages: const [Size(595, 842), Size(595, 842), Size(595, 842)]),
      );
    final storage = _ImageStorage(pdf);
    addTearDown(storage.dispose);
    SharedPreferences.setMockInitialValues({});
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    final viewer = find.byType(PdfViewer);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ReaderPage(
            file: CloudFile(
              uri: Uri.file(pdf.path),
              name: 'sample.pdf',
              folder: false,
            ),
            storage: storage,
            preferences: preferences,
            siblings: const [],
            share: (_) async {},
            open: (_) async {},
          ),
        ),
      );
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (viewer.evaluate().isNotEmpty &&
            tester.widget<PdfViewer>(viewer).controller!.isReady) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await tester.pump(const Duration(milliseconds: 200));
    });
    final controller = tester.widget<PdfViewer>(viewer).controller!;
    expect(controller.isReady, isTrue);
    final pages = controller.layout.pageLayouts;
    // The toolbar covers the top of the screen (status bar and 56 dp bar) and
    // the navigation bar the bottom.
    const top = 26 + 56.0;
    final bottom = tester.getRect(viewer).bottom - 24;
    final first = controller.documentToGlobal(pages.first.topLeft)!;
    expect(first.dy, greaterThanOrEqualTo(top));

    // Scroll to the very end of the document.
    for (var i = 0; i < 4; i++) {
      await tester.drag(viewer, const Offset(0, -700));
      await tester.pump(const Duration(seconds: 2));
    }
    final last = controller.documentToGlobal(pages.last.bottomLeft)!;
    expect(last.dy, lessThanOrEqualTo(bottom));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('office preview only downloads the original on request', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'language': 'en'});
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    final cloud = _PreviewCloud();
    final storage = _OfficeStorage(cloud);
    addTearDown(storage.dispose);
    final file = CloudFile(
      uri: Uri.https('example.org', '/example.docx'),
      name: 'example.docx',
      folder: false,
      preview: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReaderPage(
          file: file,
          storage: storage,
          preferences: preferences,
          siblings: const [],
          share: (_) async {},
          open: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(cloud.requested?.queryParameters['preview'], '1');
    expect(storage.requested, isNull);
    await tester.tap(find.text('Open with'));
    await tester.pump();
    expect(storage.requested, file);
    await tester.pumpWidget(const SizedBox.shrink());
    storage.original.complete(File('example.docx'));
    await tester.pumpAndSettle();
  });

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

      expect(tester.getSize(find.byKey(ValueKey(file.key))).width, 390);
      expect(find.byTooltip('Plein écran'), findsNothing);
      final viewport = find.byKey(const Key('readingDocument'));
      final center = tester.getCenter(viewport);
      final left = await tester.startGesture(center - const Offset(45, 0));
      final right = await tester.startGesture(center + const Offset(45, 0));
      for (var step = 0; step < 4; step++) {
        await tester.pump(const Duration(milliseconds: 16));
        await left.moveBy(const Offset(-15, 0));
        await right.moveBy(const Offset(15, 0));
      }
      await tester.pump();
      final image = tester.renderObject<RenderBox>(find.byType(Image));
      final imageCenter = image.size.center(Offset.zero);
      final releaseWidth =
          image.localToGlobal(Offset(image.size.width, 0)).dx -
          image.localToGlobal(Offset.zero).dx;
      expect(releaseWidth, greaterThan(390));
      expect(
        (image.localToGlobal(imageCenter) - center).distance,
        lessThan(20),
      );
      await left.up();
      await right.up();
      await tester.pumpAndSettle();
      final settledWidth =
          image.localToGlobal(Offset(image.size.width, 0)).dx -
          image.localToGlobal(Offset.zero).dx;
      expect(settledWidth / releaseWidth, closeTo(1, 0.051));
      expect(
        (image.localToGlobal(imageCenter) - center).distance,
        lessThan(20),
      );
      expect(find.byType(AppBar), findsOneWidget);

      await tester.tap(find.byKey(const Key('readingDocument')));
      // A single tap waits to be sure it is not a double tap.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byTooltip('Quitter le plein écran'), findsNothing);
      await tester.tap(find.byKey(const Key('readingDocument')));
      // A single tap waits to be sure it is not a double tap.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      tester.view.physicalSize = const Size(390, 320);
      await tester.pumpAndSettle();
      final trigger = find.byTooltip('Actions');
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.text('Rotation'), findsOneWidget);
      // The sheet closes with the system back gesture.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);

      await tester.tap(trigger);
      await tester.pumpAndSettle();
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

    await tester.drag(
      find.byKey(ValueKey(photos[2].key)),
      const Offset(-240, 0),
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.widget<Image>(find.byType(Image)).image, nextImage);
    expect(
      storage.requested.where((name) => name == 'image-4.png'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
    // The double-tap detector of the reader lets its timer run out.
    await tester.pump(const Duration(milliseconds: 350));
  });
}

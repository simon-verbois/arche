import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';
import 'package:arche/ui/reader.dart';
import 'package:arche/ui/style.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class _MemoryFile implements File {
  _MemoryFile(this.content);
  final String content;

  @override
  Future<String> readAsString({Encoding encoding = utf8}) async => content;

  @override
  Future<int> length() async => utf8.encode(content).length;

  @override
  Stream<List<int>> openRead([int? start, int? end]) =>
      Stream.value(utf8.encode(content).sublist(start ?? 0, end));

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Only readAsString is available in this test');
}

class _ReadmeStorage extends AccountStorage {
  _ReadmeStorage(this.source)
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
  final File source;

  @override
  File? localCopy(CloudFile file) => source;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('README uses a faded 19 percent preview and expands as text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final source = _MemoryFile(
      '# Projet\n\n${List.generate(100, (index) => 'Ligne $index').join('\n\n')}',
    );
    final storage = _ReadmeStorage(source);
    addTearDown(storage.dispose);
    final file = CloudFile(
      uri: Uri.parse('https://example.org/dav/README.md'),
      name: 'README.md',
      folder: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: const Palette(true).theme(),
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: const SizedBox(height: 80),
          body: SingleChildScrollView(
            // The real list also reserves room for the bottom bar.
            padding: const EdgeInsets.only(bottom: 17 + 80),
            child: ReadmeCard(
              file: file,
              storage: storage,
              openLink: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('README.md'), findsNothing);
    expect(find.byIcon(LucideIcons.chevronRight), findsNothing);
    expect(find.byType(Panel), findsNothing);
    expect(
      tester.getSize(find.byKey(const ValueKey('readme-preview'))).height,
      152,
    );
    expect(find.text('Afficher la suite'), findsOneWidget);
    expect(tester.getCenter(find.text('Afficher la suite')).dx, 195);
    expect(tester.getTopLeft(find.byType(TextButton)).dy, 152);

    await tester.tap(find.text('Afficher la suite'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('readme-preview')), findsNothing);

    // Long README: "Réduire" floats centered at the bottom of the viewport…
    final label = find.text('Réduire');
    expect(label, findsNWidgets(2));
    final floating = label.last;
    expect(tester.getCenter(floating).dx, 195);
    // The page extends under the 80 px bottom bar: the button stays above it.
    expect(tester.getBottomLeft(floating).dy, lessThanOrEqualTo(800 - 80));

    // …and attaches to the README once its end is scrolled into view.
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(find.text('Réduire'), findsOneWidget);

    await tester.tap(find.text('Réduire'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('readme-preview')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Show less follows the scroll without lag', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final storage = _ReadmeStorage(
      _MemoryFile(
        '# Projet\n\n${List.generate(60, (index) => 'Ligne $index').join('\n\n')}',
      ),
    );
    addTearDown(storage.dispose);
    final file = CloudFile(
      uri: Uri.parse('https://example.org/dav/README.md'),
      name: 'README.md',
      folder: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: const Palette(true).theme(),
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: const SizedBox(height: 80),
          body: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: ReadmeCard(
                  file: file,
                  storage: storage,
                  openLink: (_) async {},
                ),
              ),
              SliverList.builder(
                itemCount: 30,
                itemBuilder: (_, index) =>
                    SizedBox(height: 70, child: Text('$index')),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Afficher la suite'));
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    const floatTop = 800 - 80 - 12 - 44.0;
    final button = find.byType(TextButton, skipOffstage: false);
    final card = find.byType(ReadmeCard, skipOffstage: false);
    var checked = 0;
    // Big steps, like a fling: the button must sit at the floating spot until
    // its own slot reaches it, in the very frame that shows each offset.
    for (var offset = 0.0; offset < 3000; offset += 37) {
      if (button.evaluate().isEmpty) break;
      position.jumpTo(offset);
      await tester.pump(const Duration(milliseconds: 16));
      final slotTop = tester.getTopLeft(button).dy;
      final floating =
          tester.getTopLeft(card).dy < floatTop && slotTop > floatTop;
      final shown = find.text('Réduire').hitTestable();
      if (shown.evaluate().isEmpty) continue;
      expect(
        tester.getCenter(shown.first).dy,
        closeTo((floating ? floatTop : slotTop) + 22, 1.5),
        reason: 'offset $offset',
      );
      checked++;
    }
    expect(checked, greaterThan(20));
  });

  testWidgets('README reserves its space while loading and is cached', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final storage = _ReadmeStorage(_MemoryFile('# Projet\n\nContenu'));
    addTearDown(storage.dispose);
    final file = CloudFile(
      uri: Uri.parse('https://example.org/dav/cached/README.md'),
      name: 'README.md',
      folder: false,
      etag: 'v1',
    );
    Widget page() => MaterialApp(
      locale: const Locale('fr'),
      supportedLocales: const [Locale('fr')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: const Palette(true).theme(),
      home: Scaffold(
        body: Column(
          children: [
            ReadmeCard(file: file, storage: storage, openLink: (_) async {}),
            const SizedBox(key: ValueKey('below'), height: 10),
          ],
        ),
      ),
    );

    // First open: the first frame already holds the space of the loaded card.
    await tester.pumpWidget(page());
    expect(find.text('Afficher la suite'), findsNothing);
    final reserved = tester.getTopLeft(find.byKey(const ValueKey('below'))).dy;
    await tester.pump();
    await tester.pump();
    expect(find.text('Afficher la suite'), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const ValueKey('below'))).dy, reserved);

    // Reopened: the README is there in the very first frame.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page());
    expect(find.text('Afficher la suite'), findsOneWidget);
    expect(tester.getTopLeft(find.byKey(const ValueKey('below'))).dy, reserved);
  });

  testWidgets('A long README builds only its head while closed', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final storage = _ReadmeStorage(
      _MemoryFile(
        '# Projet\n\n${List.generate(3000, (index) => 'Ligne $index').join('\n\n')}',
      ),
    );
    addTearDown(storage.dispose);
    final file = CloudFile(
      uri: Uri.parse('https://example.org/dav/long/README.md'),
      name: 'README.md',
      folder: false,
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: const Palette(false).theme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReadmeCard(
              file: file,
              storage: storage,
              openLink: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Ligne 5', skipOffstage: false), findsWidgets);
    expect(find.text('Ligne 2999', skipOffstage: false), findsNothing);
    await tester.tap(find.text('Afficher la suite'));
    await tester.pumpAndSettle();
    expect(find.text('Ligne 2999', skipOffstage: false), findsOneWidget);
  });
}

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

  testWidgets('README uses a faded 24 percent preview and expands as text', (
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
          body: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 17),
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
      192,
    );
    expect(find.text('Afficher la suite'), findsOneWidget);
    expect(tester.getCenter(find.text('Afficher la suite')).dx, 195);
    expect(tester.getTopLeft(find.byType(TextButton)).dy, 192);

    await tester.tap(find.text('Afficher la suite'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('readme-preview')), findsNothing);

    // Long README: "Réduire" floats centered at the bottom of the viewport…
    final label = find.text('Réduire');
    expect(label, findsNWidgets(2));
    final floating = label.last;
    expect(tester.getCenter(floating).dx, 195);
    expect(tester.getBottomLeft(floating).dy, lessThan(800));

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
}

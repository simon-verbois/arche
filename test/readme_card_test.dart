import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/opencloud.dart';
import 'package:folira/cloud/session.dart';
import 'package:folira/cloud/storage.dart';
import 'package:folira/ui/reader.dart';
import 'package:folira/ui/style.dart';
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
    expect(tester.getSize(find.byType(ShaderMask)).height, 192);
    expect(find.text('Afficher la suite'), findsOneWidget);
    expect(tester.getCenter(find.text('Afficher la suite')).dx, 195);
    expect(tester.getTopLeft(find.byType(TextButton)).dy, 194);

    await tester.tap(find.text('Afficher la suite'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('Réduire'), findsOneWidget);

    await tester.ensureVisible(find.text('Réduire'));
    await tester.tap(find.text('Réduire'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

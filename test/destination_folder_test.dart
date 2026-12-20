import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';
import 'package:arche/ui/home.dart';

class _DestinationCloud extends OpenCloud {
  _DestinationCloud()
    : super(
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
      );
  final root = Uri.parse('https://example.org/dav/spaces/personal');
  final project = Uri.parse('https://example.org/dav/spaces/team');
  late final folder = CloudFile(
    uri: root,
    name: 'Mes fichiers',
    folder: true,
    permissions: 'K',
  );
  final children = <CloudFile>[];
  final archive = Completer<FolderListing>();
  final requests = <Uri>[];
  String? created;

  @override
  Future<FolderListing> list(Uri uri) async {
    requests.add(uri);
    if (uri == root) return FolderListing(folder, children);
    if (uri == childUri(root, ['Archive'])) return archive.future;
    return FolderListing(
      CloudFile(
        uri: uri,
        name: uri.pathSegments.last,
        folder: true,
        permissions: 'K',
      ),
      const [],
    );
  }

  @override
  Future<void> mkdir(Uri parent, String name) async {
    created = name;
    children.add(
      CloudFile(uri: childUri(parent, [name]), name: name, folder: true),
    );
  }
}

class _DestinationStorage extends AccountStorage {
  _DestinationStorage(OpenCloud cloud) : super(cloud, Directory.current);

  @override
  Future<FolderListing> list(Uri uri) => cloud.list(uri);
}

void main() {
  testWidgets(
    'destination picker starts in the source and keeps actions fixed',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(375, 812);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final cloud = _DestinationCloud();
      final source = CloudFile(
        uri: childUri(cloud.root, ['Archive.pdf']),
        name: 'Archive.pdf',
        folder: false,
      );
      for (final name in ['notes', 'documents 10', 'Archive', 'Documents 2']) {
        cloud.children.add(
          CloudFile(
            uri: childUri(cloud.root, [name]),
            name: name,
            folder: true,
          ),
        );
      }
      cloud.children.add(source);
      final storage = _DestinationStorage(cloud);
      addTearDown(storage.dispose);
      Uri? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await Navigator.of(context).push(
                    MaterialPageRoute<Uri>(
                      builder: (_) => DestinationPage(
                        store: storage,
                        spaces: [
                          Space({
                            'id': 'personal',
                            'driveType': 'personal',
                            'root': {'webDavUrl': cloud.root.toString()},
                          }, Uri.parse('https://example.org')),
                          Space({
                            'id': 'team',
                            'name': 'Team',
                            'driveType': 'project',
                            'root': {'webDavUrl': cloud.project.toString()},
                          }, Uri.parse('https://example.org')),
                        ],
                        exclude: [source],
                        selection: [source],
                        initialFolder: cloud.root,
                        confirmLabel: 'Move here',
                        showHidden: false,
                        errorText: (error) => '$error',
                      ),
                    ),
                  );
                },
                child: const Text('Open picker'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open picker'));
      await tester.pumpAndSettle();
      expect(cloud.requests, [cloud.root]);
      expect(find.text('My files'), findsOneWidget);
      expect(find.byTooltip('New folder'), findsOneWidget);
      // Once as the item being moved, once in the folder.
      expect(find.text('Archive.pdf'), findsNWidgets(2));
      final fileRow = find.ancestor(
        of: find.text('Archive.pdf').last,
        matching: find.byType(InkWell),
      );
      expect(tester.widget<InkWell>(fileRow).onTap, isNull);
      final confirmDestination = find.widgetWithText(FilledButton, 'Move here');
      expect(tester.widget<FilledButton>(confirmDestination).onPressed, isNull);
      final barPosition = tester.getRect(confirmDestination);
      final positions = [
        for (final name in ['Archive', 'Documents 2', 'documents 10', 'notes'])
          tester.getTopLeft(find.text(name)).dy,
      ];
      expect(positions, orderedEquals([...positions]..sort()));

      await tester.tap(find.text('Archive'));
      await tester.pump();
      expect(find.text('Documents 2'), findsNothing);
      expect(tester.getRect(confirmDestination), barPosition);
      expect(tester.widget<FilledButton>(confirmDestination).onPressed, isNull);
      cloud.archive.complete(
        FolderListing(
          CloudFile(
            uri: childUri(cloud.root, ['Archive']),
            name: 'Archive',
            folder: true,
          ),
          const [],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirmDestination).onPressed, isNull);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Documents 2'), findsOneWidget);

      await tester.tap(find.byTooltip('Change location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Team'));
      await tester.pumpAndSettle();
      expect(cloud.requests.last, cloud.project);
      expect(
        tester.widget<FilledButton>(confirmDestination).onPressed,
        isNotNull,
      );

      await tester.tap(find.byTooltip('Change location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('My files').hitTestable());
      await tester.pumpAndSettle();
      expect(cloud.requests.last, cloud.root);

      await tester.tap(find.byTooltip('New folder'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Test');
      await tester.tap(find.text('Create'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(cloud.created, 'Test');
      expect(find.text('Test'), findsOneWidget);
      expect(find.text('Archive'), findsNothing);
      expect(selected, isNull);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Archive'), findsOneWidget);
      await tester.tap(find.text('Test'));
      await tester.pumpAndSettle();
      await tester.tap(confirmDestination);
      await tester.pumpAndSettle();
      expect(selected, childUri(cloud.root, ['Test']));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );
}

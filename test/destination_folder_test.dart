import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/opencloud.dart';
import 'package:folira/cloud/session.dart';
import 'package:folira/cloud/storage.dart';
import 'package:folira/ui/home.dart';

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
  late final folder = CloudFile(
    uri: root,
    name: 'Mes fichiers',
    folder: true,
    permissions: 'K',
  );
  final children = <CloudFile>[];
  String? created;

  @override
  Future<FolderListing> list(Uri uri) async => FolderListing(folder, children);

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
}

void main() {
  testWidgets('destination picker creates a folder through a dialog', (
    tester,
  ) async {
    final cloud = _DestinationCloud();
    final storage = _DestinationStorage(cloud);
    addTearDown(storage.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: DestinationPage(
          store: storage,
          spaces: [
            Space({
              'id': 'personal',
              'driveType': 'personal',
              'root': {'webDavUrl': cloud.root.toString()},
            }, Uri.parse('https://example.org')),
          ],
          exclude: const [],
          showHidden: false,
          errorText: (error) => '$error',
        ),
      ),
    );
    await tester.tap(find.text('My files'));
    await tester.pumpAndSettle();
    expect(find.text('New folder'), findsOneWidget);
    expect(find.text('Choose this folder'), findsOneWidget);

    await tester.tap(find.text('New folder'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Test');
    await tester.tap(find.text('Create'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(cloud.created, 'Test');
    // The new folder appears immediately after the dialog closes.
    expect(find.text('Test'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}

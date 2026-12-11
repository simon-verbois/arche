import 'dart:convert';
import 'dart:io';

import 'package:arche/cloud/storage.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:flutter_test/flutter_test.dart';

class _Listings extends Fake implements OpenCloud {
  late FolderListing listing;
  @override
  Future<FolderListing> list(Uri uri) async => listing;
}

void main() {
  test(
    'cold search ignores orphan descendants and invalidates a paged result',
    () async {
      final directory = await Directory.systemTemp.createTemp('index-test');
      addTearDown(() => directory.delete(recursive: true));
      final cache = await Directory('${directory.path}/listings').create();
      CloudFile entry(String path, {bool folder = false}) => CloudFile(
        uri: Uri.https('example.org', path),
        name: path.split('/').last,
        folder: folder,
      );
      final root = entry('/space', folder: true),
          removed = entry('/space/removed', folder: true);
      final good = entry('/space/note-a'), fresh = entry('/space/note-b');
      for (final listing in [
        FolderListing(root, [good, fresh]),
        FolderListing(removed, [entry('/space/removed/note-old')]),
      ]) {
        await File('${cache.path}/${digest(listing.folder.uri.path)}.json')
            .writeAsString(jsonEncode(listing.toJson()));
      }
      final cloud = _Listings();
      final store = AccountStorage(cloud, directory);
      expect(
        (await store.searchIndex('note', online: false, limit: 1))!.total,
        2,
      );
      expect(
        (await store.searchIndex(
          'note',
          online: false,
          offset: 1,
        ))!.files.single.name,
        'note-b',
      );
      cloud.listing = FolderListing(root, [fresh]);
      await store.list(root.uri);
      expect((await store.searchIndex('note', online: false))!.total, 1);
      // Wait for the asynchronous fallback listing to reach disk.
      final file = File('${cache.path}/${digest(root.uri.path)}.json');
      while ((jsonDecode(await file.readAsString())['files'] as List).length !=
          1) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    },
  );
}

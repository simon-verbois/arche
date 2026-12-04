import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/opencloud.dart';
import 'package:folira/cloud/session.dart';
import 'package:folira/cloud/storage.dart';

class _ArchiveCloud extends OpenCloud {
  _ArchiveCloud()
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

  final folders = <Uri, String>{};
  final files = <Uri, String>{};
  final uploadStarted = Completer<void>();
  bool holdUpload = false;

  @override
  Future<void> download(
    Uri uri,
    File file,
    CancelToken cancel,
    ProgressCallback tick, {
    String? resumeEtag,
  }) async {
    final zip = Archive()
      ..addFile(ArchiveFile.string('nested/note.txt', 'Bonjour'))
      ..addFile(ArchiveFile.directory('empty/'));
    final bytes = ZipEncoder().encode(zip);
    await file.writeAsBytes(bytes);
    tick(bytes.length, bytes.length);
  }

  @override
  Future<List<CloudFile>> propfind(
    Uri uri, {
    String depth = '1',
    CancelToken? cancel,
  }) async => [
    if (folders[uri] case final id?)
      CloudFile(uri: uri, name: uri.pathSegments.last, folder: true, id: id),
  ];

  @override
  Future<void> mkdir(Uri folder, String name) async {
    final uri = childUri(folder, [name]);
    folders[uri] = uri.path;
  }

  @override
  Future<void> upload(
    Uri uri,
    File file,
    CancelToken cancel,
    ProgressCallback tick, {
    String? replaceEtag,
    String? resumeKey,
    Uri? uploadSession,
    Future<void> Function(Uri?)? rememberSession,
  }) async {
    files[uri] = await file.readAsString();
    tick(3, 7);
    uploadStarted.complete();
    if (holdUpload) throw await cancel.whenCancel;
  }

  @override
  Future<void> relocate(Uri from, Uri to, {bool copy = false}) async {
    void move<T>(Map<Uri, T> entries) {
      for (final entry in entries.entries.toList()) {
        if (entry.key == from || entry.key.path.startsWith('${from.path}/')) {
          entries[entry.key.replace(
                path: '${to.path}${entry.key.path.substring(from.path.length)}',
              )] =
              entry.value;
          entries.remove(entry.key);
        }
      }
    }

    move(folders);
    move(files);
  }

  @override
  Future<void> delete(Uri uri) async {
    folders.removeWhere(
      (key, _) => key == uri || key.path.startsWith('${uri.path}/'),
    );
    files.removeWhere(
      (key, _) => key == uri || key.path.startsWith('${uri.path}/'),
    );
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');
  final destination = Uri.parse('https://example.org/dav/destination');
  final archive = CloudFile(
    uri: Uri.parse('https://example.org/dav/archive.zip'),
    name: 'archive.zip',
    folder: false,
  );
  late AccountStorage storage;
  late _ArchiveCloud cloud;
  late Directory directory;

  setUp(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => ['wifi'],
    );
    directory = await Directory.systemTemp.createTemp('archive-task-test-');
    cloud = _ArchiveCloud();
    storage = AccountStorage(cloud, directory);
  });

  tearDown(() async {
    await storage.close(terminateNetwork: true);
    await directory.delete(recursive: true);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(connectivity, null);
  });

  test('tracks the whole extraction as one task through publication', () async {
    final progress = <int>[];
    final phases = <ArchivePhase?>{};
    storage.addListener(() {
      final item = storage.transfers.single;
      progress.add(item.received);
      phases.add(item.archivePhase);
    });

    final item = (await storage.queueArchive(archive, destination))!;
    await storage.runRecovery();

    expect(groupTransfers(storage.transfers).single.progress, 1);
    expect(item.status, TransferStatus.done);
    expect(item.kind, TransferKind.extract);
    expect(progress, orderedEquals([...progress]..sort()));
    expect(phases, containsAll(ArchivePhase.values));
    expect(cloud.files, {
      childUri(destination, ['archive', 'nested', 'note.txt']): 'Bonjour',
    });
    expect(
      cloud.folders.keys,
      contains(childUri(destination, ['archive', 'empty'])),
    );
    final restored = Transfer.fromJson(item.toJson());
    expect(restored.archive?.uri, archive.uri);
    expect(restored.status, TransferStatus.done);
  });

  test('canceling an upload rolls back the staged archive', () async {
    cloud.holdUpload = true;
    final item = (await storage.queueArchive(archive, destination))!;
    await cloud.uploadStarted.future;
    expect(item.status, TransferStatus.running);
    expect(item.progress, inInclusiveRange(.5, .99));

    await storage.cancelArchive(item);
    await storage.runRecovery();

    expect(item.status, TransferStatus.canceled);
    expect(cloud.files, isEmpty);
    expect(cloud.folders, isEmpty);
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/documents.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';

class _Node {
  _Node.folder() : bytes = null, version = 1;
  _Node.file(this.bytes) : version = 1;
  Uint8List? bytes;
  int version;
  bool get folder => bytes == null;
  String get etag => '"v$version"';
}

/// An in-memory OpenCloud that answers the WebDAV and Graph requests the
/// document provider makes, so scenarios run without a network.
class _FakeCloud extends OpenCloud {
  _FakeCloud()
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
      ) {
    for (final space in ['personal\$home', 'project\$team']) {
      tree['/dav/spaces/$space'] = _Node.folder();
    }
  }

  final tree = <String, _Node>{};
  final downloads = <String>[];
  var offline = false;
  var blockWrites = false;
  Completer<void>? writeGate;
  Completer<void>? previewStarted;

  static const home = '/dav/spaces/personal\$home';

  void put(String path, String text) =>
      tree[path] = _Node.file(Uint8List.fromList(utf8.encode(text)));
  void folder(String path) => tree[path] = _Node.folder();
  String text(String path) => utf8.decode(tree[path]!.bytes!);

  static String _path(Uri uri) {
    final path = Uri.decodeComponent(uri.path);
    return path.length > 1 && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
  }

  DioException _error(RequestOptions options, int? status) => status == null
      ? DioException.connectionError(requestOptions: options, reason: 'offline')
      : DioException.badResponse(
          statusCode: status,
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: status),
        );

  Response<T> _reply<T>(
    RequestOptions options,
    Object? data, [
    int status = 200,
    Headers? headers,
  ]) => Response<T>(
    data: data as T,
    statusCode: status,
    headers: headers ?? Headers(),
    requestOptions: options,
  );

  @override
  Future<Response<T>> request<T>(
    String method,
    Uri uri, {
    Object? data,
    Map<String, String> headers = const {},
    ResponseType? type,
    CancelToken? cancel,
    ProgressCallback? progress,
    Duration? receiveTimeout,
    bool redirectDownload = false,
  }) async {
    final options = RequestOptions(path: uri.toString(), method: method);
    if (offline) throw _error(options, null);
    if (cancel?.isCancelled == true) throw cancel!.cancelError!;
    final path = _path(uri);
    if (path == '/graph/v1.0/me/drives') {
      return _reply<T>(options, {
        'value': [
          for (final entry in {
            'personal\$home': ('personal', 'Mock User'),
            'project\$team': ('project', 'Team'),
            'project\$gone': ('project', 'Gone'),
          }.entries)
            {
              'id': entry.key,
              'name': entry.value.$2,
              'driveType': entry.value.$1,
              'root': {
                'webDavUrl':
                    'https://example.org/dav/spaces/${Uri.encodeComponent(entry.key)}',
                if (entry.key == 'project\$gone')
                  'deleted': {'state': 'trashed'},
              },
            },
        ],
      });
    }
    final node = tree[path];
    switch (method) {
      case 'GET':
        if (uri.queryParameters['preview'] == '1' && previewStarted != null) {
          previewStarted!.complete();
          throw await cancel!.whenCancel;
        }
        if (node == null || node.folder) throw _error(options, 404);
        downloads.add(path);
        return _reply<T>(
          options,
          ResponseBody.fromBytes(node.bytes!, 200),
          200,
          Headers()..add(Headers.contentLengthHeader, '${node.bytes!.length}'),
        );
      case 'PROPFIND':
        if (node == null) throw _error(options, 404);
        final depth = headers['Depth'] ?? '1';
        final entries = [
          path,
          if (depth != '0' && node.folder)
            ...tree.keys.where(
              (key) =>
                  key.startsWith('$path/') &&
                  !key.substring(path.length + 1).contains('/'),
            ),
        ];
        return _reply<T>(options, _multistatus(entries), 207);
      case 'PUT':
        await writeGate?.future;
        if (blockWrites) throw _error(options, 403);
        final parent = path.substring(0, path.lastIndexOf('/'));
        if (tree[parent]?.folder != true) throw _error(options, 409);
        final match = headers['If-Match'];
        if (match != null && node != null && match != node.etag) {
          throw _error(options, 412);
        }
        final builder = BytesBuilder();
        await for (final chunk in data! as Stream<List<int>>) {
          builder.add(chunk);
        }
        final next = _Node.file(builder.takeBytes());
        if (node != null) next.version = node.version + 1;
        tree[path] = next;
        return _reply<T>(options, null, node == null ? 201 : 204);
      case 'MKCOL':
        if (node != null) throw _error(options, 405);
        tree[path] = _Node.folder();
        return _reply<T>(options, null, 201);
      case 'DELETE':
        if (node == null) throw _error(options, 404);
        tree.removeWhere((key, _) => key == path || key.startsWith('$path/'));
        return _reply<T>(options, null, 204);
      case 'MOVE' || 'COPY':
        if (node == null) throw _error(options, 404);
        final target = _path(Uri.parse(headers['Destination']!));
        if (tree.containsKey(target)) throw _error(options, 412);
        final moved = {
          for (final entry in tree.entries)
            if (entry.key == path || entry.key.startsWith('$path/'))
              target + entry.key.substring(path.length): entry.value,
        };
        if (method == 'MOVE') {
          tree.removeWhere((key, _) => key == path || key.startsWith('$path/'));
        }
        tree.addAll(moved);
        return _reply<T>(options, null, 201);
    }
    throw _error(options, 405);
  }

  String _multistatus(List<String> paths) {
    final rows = StringBuffer();
    for (final path in paths) {
      final node = tree[path]!;
      final href = path.replaceAll('\$', '%24');
      rows.write(
        '<d:response><d:href>$href${node.folder ? '/' : ''}</d:href>'
        '<d:propstat><d:prop><d:displayname>${path.split('/').last}</d:displayname>'
        '${node.folder ? '<d:resourcetype><d:collection/></d:resourcetype>' : '<d:resourcetype/><d:getcontentlength>${node.bytes!.length}</d:getcontentlength>'}'
        '<d:getetag>${node.etag}</d:getetag>'
        '<d:getlastmodified>Fri, 05 Dec 2026 10:00:00 GMT</d:getlastmodified>'
        '<oc:has-preview>1</oc:has-preview>'
        '<oc:fileid>id-${path.hashCode}</oc:fileid>'
        '<oc:permissions>${node.folder ? 'RDNVCK' : 'RDNVW'}</oc:permissions>'
        '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
      );
    }
    return '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" '
        'xmlns:oc="http://owncloud.org/ns">$rows</d:multistatus>';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late _FakeCloud cloud;
  late DocumentsService service;
  late String space;
  const channel = MethodChannel('eu.arche/documents-host');
  final notices = <MethodCall>[];

  Future<Object?> call(String method, Map<String, Object?> arguments) =>
      service.handle(MethodCall(method, arguments));
  String id(String path) => '$space${path.isEmpty ? '' : '/$path'}';

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('documents-test-');
    cloud = _FakeCloud();
    space = DocId(cloud.account.id, 'personal\$home').value;
    notices.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          notices.add(call);
          return null;
        });
    service = DocumentsService(
      channel,
      'en',
      connect: (_) async => cloud,
      accounts: [cloud.account],
      cache: Directory('${temporary.path}/cache')..createSync(),
      support: Directory('${temporary.path}/support')..createSync(),
    );
  });

  tearDown(() async {
    cloud.terminate();
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  group('document identifiers', () {
    test('round trip a nested path', () {
      final parsed = DocId.parse(id('Docs/Report.pdf'));
      expect(parsed.space, 'personal\$home');
      expect(parsed.segments, ['Docs', 'Report.pdf']);
      expect(parsed.value, id('Docs/Report.pdf'));
      expect(parsed.parent.value, id('Docs'));
    });

    test('reject traversal and empty segments', () {
      for (final bad in ['a', '${cloud.account.id}/x/../y', '$space//x']) {
        expect(() => DocId.parse(bad), throwsA(anything), reason: bad);
      }
    });

    test('unique names keep the extension', () {
      expect(uniqueName('a.txt', ['b']), 'a.txt');
      expect(uniqueName('a.txt', ['a.txt']), 'a (1).txt');
      expect(uniqueName('a.txt', ['a.txt', 'a (1).txt']), 'a (2).txt');
      expect(uniqueName('Folder', ['Folder']), 'Folder (1)');
      expect(uniqueName('.env', ['.env']), '.env (1)');
    });

    test('conflict names are explicit', () {
      expect(
        conflictName('a.txt', DateTime(2026, 12, 5, 9, 7)),
        'a (conflict 2026-12-05 0907).txt',
      );
    });
  });

  group('browsing', () {
    test('lists the personal and project spaces as roots', () async {
      final roots = (await call('roots', {}) as List).cast<Map>();
      expect(roots.map((root) => root['title']), ['Personal files', 'Team']);
      expect(roots.first['id'], space);
    });

    test('lists children with permissions and hides upload stages', () async {
      cloud
        ..put('${_FakeCloud.home}/hello.txt', 'hi')
        ..put('${_FakeCloud.home}/arche-upload-1.part', 'x')
        ..folder('${_FakeCloud.home}/Docs');
      final answer = await call('children', {'id': space}) as Map;
      final items = (answer['items'] as List).cast<Map>();
      expect(items.map((item) => item['name']).toSet(), {'hello.txt', 'Docs'});
      final file = items.firstWhere((item) => item['name'] == 'hello.txt');
      expect(file['id'], id('hello.txt'));
      expect(file['write'], true);
      expect(file['size'], 2);
      final docs = items.firstWhere((item) => item['name'] == 'Docs');
      expect(docs['mime'], 'vnd.android.document/directory');
      expect(docs['create'], true);
      expect(answer['stale'], false);
    });

    test('serves the saved listing when the network is down', () async {
      cloud.put('${_FakeCloud.home}/hello.txt', 'hi');
      await call('children', {'id': space});
      service = DocumentsService(
        channel,
        'en',
        connect: (_) async => cloud,
        accounts: [cloud.account],
        cache: Directory('${temporary.path}/cache'),
        support: Directory('${temporary.path}/support'),
      );
      cloud.offline = true;
      // Nothing was ever saved by the app: the failure must be reported.
      await expectLater(
        call('children', {'id': space}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'offline'),
        ),
      );
      // The app keeps listings it has browsed; they are served read-only.
      final listings = Directory(
        '${temporary.path}/support/accounts/${cloud.account.id}/listings',
      )..createSync(recursive: true);
      File('${listings.parent.path}/spaces.json').writeAsStringSync(
        jsonEncode({
          'spaces': [
            {
              'id': 'personal\$home',
              'name': 'Mock User',
              'driveType': 'personal',
              'root': {
                'webDavUrl': 'https://example.org/dav/spaces/personal%24home',
              },
            },
          ],
        }),
      );
      final root = Uri.parse('https://example.org$_root');
      File(
        '${listings.path}/${digest(OpenCloud.pathKey(root))}.json',
      ).writeAsStringSync(
        jsonEncode(
          FolderListing(CloudFile(uri: root, name: 'Personal', folder: true), [
            CloudFile(
              uri: Uri.parse('https://example.org$_root/cached.txt'),
              name: 'cached.txt',
              folder: false,
              size: 3,
              permissions: 'RDNVW',
            ),
          ]).toJson(),
        ),
      );
      final answer = await call('children', {'id': space}) as Map;
      expect(answer['stale'], true);
      expect((answer['items'] as List).single['name'], 'cached.txt');
    });

    test('stats a file and the space root', () async {
      cloud.put('${_FakeCloud.home}/hello.txt', 'hi');
      final file = await call('stat', {'id': id('hello.txt')}) as Map;
      expect(file['mime'], 'text/plain');
      expect(file['name'], 'hello.txt');
      final root = await call('stat', {'id': space}) as Map;
      expect(root['name'], 'Personal files');
      expect(root['create'], true);
    });

    test('reports a missing document', () async {
      await expectLater(
        call('stat', {'id': id('nope.txt')}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'not_found'),
        ),
      );
    });
  });

  group('reading', () {
    test('downloads a file that is not available locally, once', () async {
      cloud.put('${_FakeCloud.home}/remote.txt', 'remote data');
      final first = await call('read', {'id': id('remote.txt')}) as Map;
      expect(File(first['path'] as String).readAsStringSync(), 'remote data');
      final second = await call('read', {'id': id('remote.txt')}) as Map;
      expect(second['path'], first['path']);
      expect(cloud.downloads, hasLength(1));
    });

    test(
      'isolates cached documents with matching remote metadata by account',
      () async {
        cloud.put('${_FakeCloud.home}/a.txt', 'first');
        final first = await service.read(id('a.txt'), null);
        cloud.put('${_FakeCloud.home}/a.txt', 'other');
        final otherId = DocId('other-account', 'personal\$home', [
          'a.txt',
        ]).value;
        final other = await service.read(otherId, null);
        expect(File(first['path'] as String).readAsStringSync(), 'first');
        expect(File(other['path'] as String).readAsStringSync(), 'other');
        expect(cloud.downloads, hasLength(2));
      },
    );

    test('cancels the upstream thumbnail request', () async {
      cloud.put('${_FakeCloud.home}/photo.png', 'image');
      cloud.previewStarted = Completer<void>();
      final result = call('thumbnail', {
        'id': id('photo.png'),
        'width': 64,
        'height': 64,
        'request': 19,
      });
      final check = expectLater(
        result,
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      await cloud.previewStarted!.future;
      await call('cancel', {'request': 19});
      await check;
    });

    test(
      'isolates and trims provider thumbnails and removes legacy cache files',
      () async {
        cloud.put('${_FakeCloud.home}/photo.png', 'first');
        final first = File(
          (await service.thumbnail(id('photo.png'), 64, 64, null))!,
        );
        cloud.put('${_FakeCloud.home}/photo.png', 'other');
        final other = File(
          (await service.thumbnail(
            DocId('other', 'personal\$home', ['photo.png']).value,
            64,
            64,
            null,
          ))!,
        );
        expect(first.readAsStringSync(), 'first');
        expect(other.readAsStringSync(), 'other');
        first.setLastModifiedSync(DateTime(2000));
        final legacy = File(
          '${temporary.path}/cache/provider/files/old/document',
        );
        await legacy.create(recursive: true);
        await service.trimCache();
        expect(first.existsSync(), false);
        expect(legacy.existsSync(), false);
        expect(other.existsSync(), true);
      },
    );

    test('downloads again after the file changed on the server', () async {
      cloud.put('${_FakeCloud.home}/a.txt', 'one');
      final first = await call('read', {'id': id('a.txt')}) as Map;
      cloud.put('${_FakeCloud.home}/a.txt', 'two');
      cloud.tree['${_FakeCloud.home}/a.txt']!.version = 9;
      final second = await call('read', {'id': id('a.txt')}) as Map;
      expect(second['path'], isNot(first['path']));
      expect(File(second['path'] as String).readAsStringSync(), 'two');
    });

    test('uses the offline copy of the app without any download', () async {
      cloud.put('${_FakeCloud.home}/pinned.txt', 'server');
      final entry = await call('stat', {'id': id('pinned.txt')}) as Map;
      final listing = (await cloud.propfind(
        Uri.parse('https://example.org${_FakeCloud.home}/pinned.txt'),
        depth: '0',
      )).single;
      expect(entry['size'], 6);
      final account = Directory(
        '${temporary.path}/support/accounts/${cloud.account.id}',
      );
      File('${account.path}/offline/${digest(listing.key)}')
        ..createSync(recursive: true)
        ..writeAsStringSync('local copy');
      File('${account.path}/state.json').writeAsStringSync(
        jsonEncode({
          'offline': {listing.key: listing.toJson()},
          'versions': {listing.key: listing.etag},
        }),
      );
      final answer = await call('read', {'id': id('pinned.txt')}) as Map;
      expect(File(answer['path'] as String).readAsStringSync(), 'local copy');
      expect(cloud.downloads, isEmpty);
    });

    test('reading works while offline once the file was fetched', () async {
      cloud.put('${_FakeCloud.home}/a.txt', 'cached');
      final first = await call('read', {'id': id('a.txt')}) as Map;
      cloud.offline = true;
      await expectLater(
        call('read', {'id': id('a.txt')}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'offline'),
        ),
      );
      expect(File(first['path'] as String).existsSync(), true);
    });

    test('refuses to read a folder', () async {
      cloud.folder('${_FakeCloud.home}/Docs');
      await expectLater(
        call('read', {'id': id('Docs')}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unsupported'),
        ),
      );
    });
  });

  group('writing', () {
    Future<File> staged(String name, String text) async {
      final directory = Directory('${temporary.path}/stage')
        ..createSync(recursive: true);
      return File('${directory.path}/$name')..writeAsStringSync(text);
    }

    Future<void> publish(Map<String, Object?> data) async {
      final journal = Directory('${temporary.path}/support/provider/pending');
      await journal.create(recursive: true);
      // Also exercises pending journals left behind by a previous version.
      await File('${journal.path}/edit.json').writeAsString(
        jsonEncode({...data, 'created': '2000-01-01T00:00:00Z', 'attempts': 0}),
      );
      await service.resume();
    }

    test('acknowledges a journal wakeup while the upload is blocked', () async {
      cloud.put('${_FakeCloud.home}/note.txt', 'old');
      final begun = await service.begin(id('note.txt'));
      final file = await staged('note.txt', 'saved');
      final receipt = File("${begun['journal']}/edit.json");
      await receipt.writeAsString(
        jsonEncode({
          'id': id('note.txt'),
          'path': file.path,
          'etag': begun['etag'],
        }),
      );
      cloud.writeGate = Completer<void>();
      final idle = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'busy' &&
                call.arguments == false &&
                !idle.isCompleted) {
              idle.complete();
            }
            return null;
          });
      await call('resume', {}).timeout(const Duration(seconds: 1));
      expect(file.existsSync(), true);
      expect(receipt.existsSync(), true);
      await call('resume', {});
      cloud.writeGate!.complete();
      await idle.future;
      expect(cloud.text('${_FakeCloud.home}/note.txt'), 'saved');
      expect(file.existsSync(), false);
    });

    test('replaces a file when it was not changed meanwhile', () async {
      cloud.put('${_FakeCloud.home}/note.txt', 'old');
      final begun = await call('begin', {'id': id('note.txt')}) as Map;
      final file = await staged('note.txt', 'new content');
      await publish({
        'id': id('note.txt'),
        'path': file.path,
        'etag': begun['etag'],
      });
      expect(cloud.text('${_FakeCloud.home}/note.txt'), 'new content');
      expect(file.existsSync(), false, reason: 'staged data is cleaned up');
      expect(
        notices.where((notice) => notice.method == 'changed'),
        hasLength(1),
      );
    });

    test('keeps both versions when the file changed meanwhile', () async {
      cloud.put('${_FakeCloud.home}/note.txt', 'old');
      final begun = await call('begin', {'id': id('note.txt')}) as Map;
      cloud.put('${_FakeCloud.home}/note.txt', 'edited elsewhere');
      cloud.tree['${_FakeCloud.home}/note.txt']!.version = 5;
      final file = await staged('note.txt', 'my edit');
      await publish({
        'id': id('note.txt'),
        'path': file.path,
        'etag': begun['etag'],
      });
      expect(cloud.text('${_FakeCloud.home}/note.txt'), 'edited elsewhere');
      final copies = cloud.tree.keys.where(
        (key) => key.contains('note (conflict'),
      );
      expect(copies, hasLength(1));
      expect(cloud.text(copies.single), 'my edit');
    });

    test('keeps the data for a retry after a permanent refusal', () async {
      cloud.put('${_FakeCloud.home}/note.txt', 'old');
      final begun = await call('begin', {'id': id('note.txt')}) as Map;
      final file = await staged('note.txt', 'precious');
      cloud.blockWrites = true;
      await publish({
        'id': id('note.txt'),
        'path': file.path,
        'etag': begun['etag'],
      });
      expect(cloud.text('${_FakeCloud.home}/note.txt'), 'old');
      expect(file.existsSync(), true, reason: 'must not lose the user data');
      expect(
        notices.where((notice) => notice.method == 'notify'),
        hasLength(1),
      );
      cloud.blockWrites = false;
      await service.resume();
      expect(cloud.text('${_FakeCloud.home}/note.txt'), 'precious');
      expect(file.existsSync(), false);
    });

    test('refuses to write a folder', () async {
      cloud.folder('${_FakeCloud.home}/Docs');
      await expectLater(
        call('begin', {'id': id('Docs')}),
        throwsA(isA<PlatformException>()),
      );
    });
  });

  group('creating and organising', () {
    test('creates an empty file and a folder', () async {
      final file = await call('create', {
        'parent': space,
        'mime': 'text/plain',
        'name': 'new.txt',
      });
      expect(file, id('new.txt'));
      expect(cloud.tree['${_FakeCloud.home}/new.txt']!.bytes, isEmpty);
      final folder = await call('create', {
        'parent': space,
        'mime': 'vnd.android.document/directory',
        'name': 'Photos',
      });
      expect(folder, id('Photos'));
      expect(cloud.tree['${_FakeCloud.home}/Photos']!.folder, true);
    });

    test('never overwrites: a taken name gets a numeric suffix', () async {
      cloud.put('${_FakeCloud.home}/new.txt', 'keep me');
      final created = await call('create', {
        'parent': space,
        'mime': 'text/plain',
        'name': 'new.txt',
      });
      expect(created, id('new (1).txt'));
      expect(cloud.text('${_FakeCloud.home}/new.txt'), 'keep me');
    });

    test('neutralises path separators in names', () async {
      final created = await call('create', {
        'parent': space,
        'mime': 'text/plain',
        'name': '../evil.txt',
      });
      expect(created, id('.._evil.txt'));
      expect(cloud.tree.keys.where((key) => key.contains('evil')), [
        '${_FakeCloud.home}/.._evil.txt',
      ]);
    });

    test('renames and refuses an existing name', () async {
      cloud
        ..put('${_FakeCloud.home}/a.txt', 'a')
        ..put('${_FakeCloud.home}/b.txt', 'b');
      expect(
        await call('rename', {'id': id('a.txt'), 'name': 'c.txt'}),
        id('c.txt'),
      );
      expect(cloud.tree.containsKey('${_FakeCloud.home}/c.txt'), true);
      await expectLater(
        call('rename', {'id': id('c.txt'), 'name': 'b.txt'}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'exists'),
        ),
      );
      expect(cloud.text('${_FakeCloud.home}/b.txt'), 'b');
    });

    test('moves and copies inside a space, naming collisions apart', () async {
      cloud
        ..folder('${_FakeCloud.home}/Dest')
        ..put('${_FakeCloud.home}/a.txt', 'a')
        ..put('${_FakeCloud.home}/Dest/a.txt', 'already there');
      final copied = await call('copy', {
        'id': id('a.txt'),
        'target': id('Dest'),
      });
      expect(copied, id('Dest/a (1).txt'));
      expect(cloud.text('${_FakeCloud.home}/a.txt'), 'a');
      final moved = await call('move', {
        'id': id('a.txt'),
        'target': id('Dest'),
      });
      expect(moved, id('Dest/a (2).txt'));
      expect(cloud.tree.containsKey('${_FakeCloud.home}/a.txt'), false);
      expect(cloud.text('${_FakeCloud.home}/Dest/a.txt'), 'already there');
    });

    test('copies a whole folder', () async {
      cloud
        ..folder('${_FakeCloud.home}/Src')
        ..put('${_FakeCloud.home}/Src/x.txt', 'x')
        ..folder('${_FakeCloud.home}/Dest');
      await call('copy', {'id': id('Src'), 'target': id('Dest')});
      expect(cloud.text('${_FakeCloud.home}/Dest/Src/x.txt'), 'x');
    });

    test('lets the system copy across spaces itself', () async {
      cloud.put('${_FakeCloud.home}/a.txt', 'a');
      final other = DocId(cloud.account.id, 'project\$team').value;
      for (final operation in ['move', 'copy']) {
        await expectLater(
          call(operation, {'id': id('a.txt'), 'target': other}),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'unsupported',
            ),
          ),
        );
      }
    });

    test('deletes files and folders but never a space', () async {
      cloud
        ..folder('${_FakeCloud.home}/Docs')
        ..put('${_FakeCloud.home}/Docs/a.txt', 'a');
      await call('delete', {'id': id('Docs')});
      expect(cloud.tree.keys.where((key) => key.contains('Docs')), isEmpty);
      await expectLater(
        call('delete', {'id': space}),
        throwsA(isA<PlatformException>()),
      );
    });

    test('lists a fresh state after a change', () async {
      cloud.put('${_FakeCloud.home}/a.txt', 'a');
      await call('children', {'id': space});
      await call('delete', {'id': id('a.txt')});
      final answer = await call('children', {'id': space}) as Map;
      expect(answer['items'], isEmpty);
    });
  });

  test('forgets cached downloads that are too old', () async {
    cloud.put('${_FakeCloud.home}/a.txt', 'a');
    final read = await call('read', {'id': id('a.txt')}) as Map;
    final file = File(read['path'] as String);
    file.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 10)));
    await service.trimCache();
    expect(file.existsSync(), false);
  });
}

const _root = '/dav/spaces/personal\$home';

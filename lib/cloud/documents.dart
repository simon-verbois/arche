import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show FlutterError, FlutterErrorDetails;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/localizations.dart';
import 'opencloud.dart';
import 'session.dart';
import 'storage.dart';

const _directory = 'vnd.android.document/directory';
const _maxAttempts = 6;
const _staleAfter = Duration(seconds: 20);
const _cacheLimit = 1024 * 1024 * 1024;
const _cacheAge = Duration(days: 3);

/// Identifies a document exposed to the Android Storage Access Framework.
///
/// The layout is `<account>/<space>[/<path segment>...]`. The space is
/// percent-encoded and path segments never contain `/`, so the identifier can be
/// split without ambiguity and checked for traversal before it reaches WebDAV.
class DocId {
  const DocId(this.account, this.space, [this.segments = const []]);

  factory DocId.parse(String value) {
    final parts = value.split('/');
    if (parts.length < 2 ||
        parts[0].isEmpty ||
        parts[1].isEmpty ||
        parts
            .skip(2)
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw const _Failure('not_found', 'Invalid document');
    }
    return DocId(
      parts[0],
      Uri.decodeComponent(parts[1]),
      parts.skip(2).toList(),
    );
  }

  final String account, space;
  final List<String> segments;

  bool get isRoot => segments.isEmpty;
  String get name => segments.last;
  String get value =>
      [account, Uri.encodeComponent(space), ...segments].join('/');
  DocId child(String name) => DocId(account, space, [...segments, name]);
  DocId get parent =>
      DocId(account, space, segments.sublist(0, segments.length - 1));
  bool sameSpace(DocId other) =>
      account == other.account && space == other.space;
}

class _Failure implements Exception {
  const _Failure(this.code, this.message);
  final String code, message;
}

/// Names a new item so it never collides with [taken], like `Report (1).pdf`.
String uniqueName(String wanted, Iterable<String> taken) {
  final used = taken.toSet();
  if (!used.contains(wanted)) return wanted;
  final dot = wanted.lastIndexOf('.');
  final hasExtension = dot > 0;
  final stem = hasExtension ? wanted.substring(0, dot) : wanted;
  final extension = hasExtension ? wanted.substring(dot) : '';
  for (var index = 1; ; index++) {
    final candidate = '$stem ($index)$extension';
    if (!used.contains(candidate)) return candidate;
  }
}

String conflictName(String name, DateTime now) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final extension = dot > 0 ? name.substring(dot) : '';
  String two(int value) => value.toString().padLeft(2, '0');
  return '$stem (conflict ${now.year}-${two(now.month)}-${two(now.day)} '
      '${two(now.hour)}${two(now.minute)})$extension';
}

Uri _parent(Uri uri) {
  final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
  return uri.replace(pathSegments: parts.sublist(0, parts.length - 1));
}

String _normalized(Uri uri) {
  final path = OpenCloud.pathKey(uri);
  try {
    return Uri.decodeComponent(path);
  } on ArgumentError {
    return path;
  }
}

bool _hidden(String name) =>
    name.startsWith('arche-upload-') && name.endsWith('.part');

/// Serves the Android document provider from a headless Dart isolate.
///
/// It talks to the server directly and keeps its own cache and journal. It only
/// reads the app's offline index, never writing the state owned by the
/// foreground app, so both can run at the same time.
class DocumentsService {
  DocumentsService(
    this.host,
    this.language, {
    this.connect,
    this.accounts,
    Directory? cache,
    this._support,
  }) : _temporary = cache;

  final MethodChannel host;
  final String language;

  /// Replaces the stored sessions, mostly for tests.
  final Future<OpenCloud> Function(String account)? connect;
  final List<Account>? accounts;
  final _clouds = <String, (String, String?, OpenCloud)>{};
  final _spaces = <String, (DateTime, List<Space>)>{};
  final _listings = <String, (DateTime, List<CloudFile>)>{};
  final _cancels = <int, CancelToken>{};
  final _retrying = <String>{};
  var _uploads = 0;
  Directory? _support, _temporary;

  String _t(String french, String english) =>
      language == 'fr' ? french : translate(language, english);

  Future<Directory> get _cache async {
    final root = _temporary ??= await getTemporaryDirectory();
    return Directory('${root.path}/provider')..createSync(recursive: true);
  }

  Future<Directory> get _journal async {
    final root = _support ??= await getApplicationSupportDirectory();
    return Directory('${root.path}/provider/pending')
      ..createSync(recursive: true);
  }

  Future<Directory> _account(String id) async {
    final root = _support ??= await getApplicationSupportDirectory();
    return Directory('${root.path}/accounts/$id');
  }

  Future<dynamic> handle(MethodCall call) async {
    final arguments = (call.arguments as Map?)?.cast<String, Object?>() ?? {};
    try {
      return switch (call.method) {
        'roots' => await roots(),
        'stat' => await stat(arguments['id']! as String),
        'children' => await children(arguments['id']! as String),
        'begin' => await begin(arguments['id']! as String),
        'read' => await read(
          arguments['id']! as String,
          arguments['request'] as int?,
        ),
        'resume' => _scheduleResume(),
        'create' => await create(
          arguments['parent']! as String,
          arguments['mime']! as String,
          arguments['name']! as String,
        ),
        'delete' => await delete(arguments['id']! as String),
        'rename' => await rename(
          arguments['id']! as String,
          arguments['name']! as String,
        ),
        'move' => await relocate(
          arguments['id']! as String,
          arguments['target']! as String,
          copy: false,
        ),
        'copy' => await relocate(
          arguments['id']! as String,
          arguments['target']! as String,
          copy: true,
        ),
        'thumbnail' => await thumbnail(
          arguments['id']! as String,
          arguments['width']! as int,
          arguments['height']! as int,
          arguments['request'] as int?,
        ),
        'cancel' => cancel(arguments['request']! as int),
        _ => throw const _Failure('unsupported', 'Unknown call'),
      };
    } on _Failure catch (failure) {
      throw PlatformException(code: failure.code, message: failure.message);
    } on DioException catch (error) {
      throw PlatformException(code: _code(error), message: _message(error));
    } on FileSystemException catch (error) {
      throw PlatformException(code: 'io', message: error.message);
    }
  }

  String _code(DioException error) {
    if (CancelToken.isCancel(error)) return 'cancelled';
    return switch (error.response?.statusCode) {
      null => 'offline',
      404 || 410 => 'not_found',
      401 || 403 => 'denied',
      405 || 409 || 412 => 'exists',
      507 => 'quota',
      _ => 'io',
    };
  }

  String _message(DioException error) =>
      error.response?.statusMessage ?? error.message ?? 'Network error';

  bool _offline(DioException error) =>
      error.response == null && !CancelToken.isCancel(error);

  // Credentials may change in the foreground app, so every operation reads the
  // current session and only reuses a client while the tokens are unchanged.
  Future<OpenCloud> _cloud(String id) async {
    if (connect != null) return connect!(id);
    final sessions = Sessions();
    await sessions.load();
    final account = sessions.accounts
        .where((item) => item.id == id)
        .firstOrNull;
    if (account == null) throw const _Failure('denied', 'Account removed');
    final known = _clouds[id];
    if (known != null &&
        known.$1 == account.access &&
        known.$2 == account.refresh) {
      return known.$3;
    }
    if (known != null) {
      Timer(const Duration(minutes: 2), known.$3.terminate);
    }
    final cloud = OpenCloud(sessions, account);
    _clouds[id] = (account.access, account.refresh, cloud);
    return cloud;
  }

  Future<List<Account>> _stored() async {
    final sessions = Sessions();
    await sessions.load();
    return sessions.accounts;
  }

  Future<List<Space>> _spacesOf(String id, {bool refresh = false}) async {
    final cached = _spaces[id];
    if (!refresh &&
        cached != null &&
        DateTime.now().difference(cached.$1) < _staleAfter * 3) {
      return cached.$2;
    }
    final cloud = await _cloud(id);
    try {
      final all = (await cloud.spaces())
          .where(
            (space) =>
                !space.disabled &&
                (space.type == 'personal' || space.type == 'project'),
          )
          .toList();
      _spaces[id] = (DateTime.now(), all);
      return all;
    } on DioException catch (error) {
      if (!_offline(error)) rethrow;
      final data = await _readJson(
        File('${(await _account(id)).path}/spaces.json'),
      );
      final stored = (data?['spaces'] as List? ?? [])
          .whereType<Json>()
          .map((item) => Space(item, cloud.account.server))
          .where(
            (space) =>
                !space.disabled &&
                (space.type == 'personal' || space.type == 'project'),
          )
          .toList();
      if (stored.isEmpty) rethrow;
      return stored;
    }
  }

  Future<Json?> _readJson(File file) async {
    try {
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString()) as Json;
    } on FormatException {
      return null;
    }
  }

  Future<(OpenCloud, Space, Uri)> _resolve(DocId id) async {
    final cloud = await _cloud(id.account);
    var spaces = await _spacesOf(id.account);
    var space = spaces.where((item) => item.id == id.space).firstOrNull;
    if (space == null) {
      spaces = await _spacesOf(id.account, refresh: true);
      space = spaces.where((item) => item.id == id.space).firstOrNull;
    }
    if (space == null) throw const _Failure('not_found', 'Space unavailable');
    return (cloud, space, childUri(space.root, id.segments));
  }

  Map<String, Object?> _info(DocId id, CloudFile file, {String? name}) => {
    'id': id.value,
    'name': name ?? file.name,
    'mime': file.folder ? _directory : file.contentType,
    'size': file.size ?? -1,
    'modified': file.modified?.millisecondsSinceEpoch ?? 0,
    'write': !file.folder && file.allows('W'),
    'create': file.folder && (file.allows('C') || file.allows('K')),
    'delete': file.allows('D'),
    'rename': file.allows('N'),
    'move': file.allows('V'),
    'thumbnail': !file.folder && file.preview,
  };

  Future<List<Map<String, Object?>>> roots() async {
    final result = <Map<String, Object?>>[];
    final known = accounts ?? await _stored();
    for (final account in known) {
      try {
        final spaces = await _spacesOf(account.id);
        for (final space in spaces) {
          result.add({
            'id': DocId(account.id, space.id).value,
            'title': space.type == 'personal'
                ? _t('Fichiers personnels', 'Personal files')
                : space.name,
            'summary': '${account.name} · ${account.server.host}',
          });
        }
      } on DioException {
        // An unreachable account must not hide the others.
      } on _Failure {
        // The account was removed meanwhile.
      }
    }
    return result;
  }

  Future<Map<String, Object?>> stat(String value) async {
    final id = DocId.parse(value);
    final (cloud, space, uri) = await _resolve(id);
    final file = await _entry(cloud, uri, id);
    if (id.isRoot) {
      return _info(
        id,
        file,
        name: space.type == 'personal'
            ? _t('Fichiers personnels', 'Personal files')
            : space.name,
      );
    }
    return _info(id, file);
  }

  Future<CloudFile> _entry(OpenCloud cloud, Uri uri, DocId id) async {
    try {
      final found = (await cloud.propfind(uri, depth: '0')).firstOrNull;
      if (found == null) throw const _Failure('not_found', 'Missing document');
      return found;
    } on DioException catch (error) {
      if (!_offline(error)) rethrow;
      // Offline: derive the entry from the cached parent listing when possible.
      if (!id.isRoot) {
        final siblings = await _cachedListing(id.parent);
        final match = siblings
            ?.where((item) => item.name == id.name)
            .firstOrNull;
        if (match != null) return match;
      }
      if (id.isRoot) {
        return CloudFile(
          uri: uri,
          name: id.space,
          folder: true,
          permissions: '',
        );
      }
      rethrow;
    }
  }

  Future<List<CloudFile>?> _cachedListing(DocId id) async {
    final memory = _listings[id.value];
    if (memory != null) return memory.$2;
    final cloud = await _cloud(id.account);
    final spaces = _spaces[id.account]?.$2 ?? await _spacesOf(id.account);
    final space = spaces.where((item) => item.id == id.space).firstOrNull;
    if (space == null) return null;
    final uri = childUri(space.root, id.segments);
    final folder = Directory(
      '${(await _account(cloud.account.id)).path}/listings',
    );
    // The app keys its listings by the path as the server wrote it.
    for (final key in {
      OpenCloud.pathKey(uri),
      OpenCloud.pathKey(uri).replaceAll(r'$', '%24'),
    }) {
      final data = await _readJson(File('${folder.path}/${digest(key)}.json'));
      if (data != null) return FolderListing.fromJson(data).files;
    }
    return null;
  }

  Future<Map<String, Object?>> children(String value) async {
    final id = DocId.parse(value);
    final cached = _listings[value];
    if (cached != null && DateTime.now().difference(cached.$1) < _staleAfter) {
      await _cloud(id.account);
      return {'items': _items(id, cached.$2), 'stale': false};
    }
    final (cloud, _, uri) = await _resolve(id);
    try {
      final files = await _children(cloud, uri);
      _listings[value] = (DateTime.now(), files);
      return {'items': _items(id, files), 'stale': false};
    } on DioException catch (error) {
      if (!_offline(error)) rethrow;
      final stored = await _cachedListing(id);
      if (stored == null) rethrow;
      return {'items': _items(id, stored), 'stale': true};
    }
  }

  List<Map<String, Object?>> _items(DocId parent, List<CloudFile> files) => [
    for (final file in files)
      if (!_hidden(file.name) &&
          file.name.isNotEmpty &&
          !file.name.contains('/'))
        _info(parent.child(file.name), file),
  ];

  // The version already available offline in the app, if it is current.
  Future<File?> _offlineCopy(String account, CloudFile file) async {
    final directory = await _account(account);
    final state = await _readJson(File('${directory.path}/state.json'));
    if (state == null) return null;
    final key = file.key;
    if ((state['offline'] as Json?)?.containsKey(key) != true) return null;
    final version = (state['versions'] as Json?)?[key];
    if (file.etag != null && version != file.etag) return null;
    final copy = File('${directory.path}/offline/${digest(key)}');
    return await copy.exists() ? copy : null;
  }

  Future<Map<String, Object?>> begin(String value) async {
    final id = DocId.parse(value);
    final (cloud, _, uri) = await _resolve(id);
    final file = await _entry(cloud, uri, id);
    if (file.folder) throw const _Failure('unsupported', 'Folder');
    if (!file.allows('W')) throw const _Failure('denied', 'Read only');
    return {'etag': file.etag, 'journal': (await _journal).path};
  }

  Future<Map<String, Object?>> read(String value, int? request) async {
    final id = DocId.parse(value);
    final (cloud, _, uri) = await _resolve(id);
    final file = await _entry(cloud, uri, id);
    if (file.folder) throw const _Failure('unsupported', 'Folder');
    final offline = await _offlineCopy(id.account, file);
    if (offline != null) {
      return {'path': offline.path, 'size': await offline.length()};
    }
    final version =
        file.etag ?? file.modified?.toIso8601String() ?? '${file.size}';
    final folder = Directory(
      '${(await _cache).path}/accounts/${digest(id.account)}/files/${digest('${file.key}:$version')}',
    );
    final target = File('${folder.path}/${localName(file.name)}');
    if (await target.exists()) {
      await target.setLastModified(DateTime.now());
      return {'path': target.path, 'size': await target.length()};
    }
    await folder.create(recursive: true);
    final stage = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    final token = CancelToken();
    if (request != null) _cancels[request] = token;
    try {
      await cloud.download(file.uri, stage, token, (_, _) {});
      await stage.rename(target.path);
      _cacheWritten(target);
    } finally {
      if (request != null) _cancels.remove(request);
      if (await stage.exists()) await stage.delete();
    }
    return {'path': target.path, 'size': await target.length()};
  }

  Object? cancel(int request) {
    _cancels.remove(request)?.cancel();
    return null;
  }

  Future<String?> thumbnail(
    String value,
    int width,
    int height,
    int? request,
  ) async {
    final token = CancelToken();
    if (request != null) _cancels[request] = token;
    try {
      final id = DocId.parse(value);
      final (cloud, _, uri) = await _resolve(id);
      final file = await _entry(cloud, uri, id);
      if (file.folder || !file.preview) {
        throw const _Failure('unsupported', 'No preview');
      }
      final x = width.clamp(32, 512), y = height.clamp(32, 512);
      final target = File(
        '${(await _cache).path}/accounts/${digest(id.account)}/thumbnails/${digest('${file.key}:${file.etag}:$x:$y')}',
      );
      if (token.isCancelled) throw token.cancelError!;
      if (await target.exists()) {
        await target.setLastModified(DateTime.now());
        return target.path;
      }
      final bytes = await cloud.bytes(
        file.uri.replace(
          queryParameters: {'preview': '1', 'x': '$x', 'y': '$y'},
        ),
        limit: 2 * 1024 * 1024,
        cancel: token,
      );
      await target.parent.create(recursive: true);
      final stage = File(
        '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
      );
      try {
        await stage.writeAsBytes(bytes, flush: true);
        await stage.rename(target.path);
        _cacheWritten(target);
      } finally {
        if (await stage.exists()) await stage.delete();
      }
      return target.path;
    } finally {
      if (request != null) _cancels.remove(request);
    }
  }

  // Space identifiers contain characters that servers and clients percent-encode
  // differently, so the folder itself is recognised by its decoded path.
  Future<List<CloudFile>> _children(OpenCloud cloud, Uri uri) async {
    final files = await cloud.propfind(uri);
    final wanted = _normalized(uri);
    final self = files
        .where((file) => _normalized(file.uri) == wanted)
        .firstOrNull;
    if (self == null || !self.folder) {
      throw const _Failure('not_found', 'Not a folder');
    }
    return files.where((file) => !identical(file, self)).toList();
  }

  Future<Set<String>> _names(OpenCloud cloud, Uri folder) async =>
      (await _children(cloud, folder)).map((file) => file.name).toSet();

  Future<String> create(String parent, String mime, String name) async {
    final folder = DocId.parse(parent);
    final clean = localName(name);
    final (cloud, _, uri) = await _resolve(folder);
    final unique = uniqueName(clean, await _names(cloud, uri));
    final child = folder.child(unique);
    if (mime == _directory) {
      await cloud.mkdir(uri, unique);
    } else {
      final scratch = Directory('${(await _cache).path}/new')
        ..createSync(recursive: true);
      final directory = await scratch.createTemp();
      try {
        final empty = File('${directory.path}/${localName(unique)}')
          ..createSync();
        await cloud.upload(
          childUri(uri, [unique]),
          empty,
          CancelToken(),
          (_, _) {},
        );
      } finally {
        await directory.delete(recursive: true);
      }
    }
    _listings.remove(parent);
    return child.value;
  }

  Future<void> delete(String value) async {
    final id = DocId.parse(value);
    if (id.isRoot) throw const _Failure('denied', 'A space cannot be deleted');
    final (cloud, _, uri) = await _resolve(id);
    await cloud.delete(uri);
    _listings.remove(id.parent.value);
    _listings.remove(value);
  }

  Future<String> rename(String value, String name) async {
    final id = DocId.parse(value);
    if (id.isRoot) throw const _Failure('denied', 'A space cannot be renamed');
    final clean = localName(name);
    final (cloud, _, uri) = await _resolve(id);
    final target = id.parent.child(clean);
    await cloud.relocate(uri, childUri(_parent(uri), [clean]));
    _listings.remove(id.parent.value);
    return target.value;
  }

  Future<String> relocate(
    String value,
    String destination, {
    required bool copy,
  }) async {
    final id = DocId.parse(value);
    final folder = DocId.parse(destination);
    if (id.isRoot) throw const _Failure('denied', 'A space cannot be moved');
    // Across spaces the system falls back to copying through the provider.
    if (!id.sameSpace(folder)) {
      throw const _Failure('unsupported', 'Different spaces');
    }
    final (cloud, _, from) = await _resolve(id);
    final (_, _, to) = await _resolve(folder);
    final unique = uniqueName(id.name, await _names(cloud, to));
    await cloud.relocate(from, childUri(to, [unique]), copy: copy);
    _listings.remove(id.parent.value);
    _listings.remove(destination);
    return folder.child(unique).value;
  }

  // ---- Durable uploads -----------------------------------------------------

  Object? _scheduleResume() {
    unawaited(
      resume().catchError((Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }),
    );
    return null;
  }

  Future<void> resume() async {
    final directory = await _journal;
    final uploads = <Future<void>>[];
    await for (final entity in directory.list()) {
      if (entity is File && entity.path.endsWith('.json')) {
        uploads.add(_flush(entity));
      }
    }
    await Future.wait(uploads);
  }

  Future<void> _discard(File entry, Json? data) async {
    final path = data?['path'] as String?;
    if (path != null) {
      final file = File(path);
      if (await file.exists()) await file.parent.delete(recursive: true);
    }
    if (await entry.exists()) await entry.delete();
  }

  Future<void> _busy(int change) async {
    final before = _uploads > 0;
    _uploads += change;
    final after = _uploads > 0;
    if (before != after) {
      await host.invokeMethod<void>('busy', after).catchError((Object _) {});
    }
  }

  Future<void> _flush(File entry) async {
    if (!_retrying.add(entry.path)) return;
    await _busy(1);
    try {
      for (var attempt = 0; ; attempt++) {
        final data = await _readJson(entry);
        if (data == null) return;
        final id = DocId.parse(data['id'] as String);
        if (!await File(data['path'] as String).exists()) {
          await _discard(entry, data);
          return;
        }
        try {
          await _upload(
            id,
            File(data['path'] as String),
            data['etag'] as String?,
          );
          await _discard(entry, data);
          _listings.remove(id.parent.value);
          await host
              .invokeMethod<void>('changed', {'id': id.parent.value})
              .catchError((Object _) {});
          return;
        } on DioException catch (error) {
          final status = error.response?.statusCode;
          final transient =
              status == null || status == 408 || status == 429 || status >= 500;
          if (!transient || attempt + 1 >= _maxAttempts) {
            await _fail(id, permanent: !transient);
            return;
          }
          await Future<void>.delayed(Duration(seconds: 5 * (1 << attempt)));
        } on _Failure {
          await _fail(id, permanent: true);
          return;
        }
      }
    } finally {
      _retrying.remove(entry.path);
      await _busy(-1);
    }
  }

  Future<void> _fail(DocId id, {required bool permanent}) async {
    await host
        .invokeMethod<void>('notify', {
          'id': id.value.hashCode & 0x7fffffff,
          'name': id.name,
          'status': permanent
              ? _t('Échec de l’envoi', 'Upload failed')
              : _t(
                  'Envoi en attente de connexion',
                  'Upload waiting for a connection',
                ),
        })
        .catchError((Object _) {});
  }

  Future<void> _upload(DocId id, File file, String? etag) async {
    final (cloud, _, uri) = await _resolve(id);
    if (!await file.exists()) throw const _Failure('not_found', 'Missing data');
    final length = await file.length();
    try {
      if (etag == null) {
        await cloud.request<void>(
          'PUT',
          uri,
          data: file.openRead(),
          headers: {'Content-Length': '$length'},
        );
      } else {
        await cloud.upload(
          uri,
          file,
          CancelToken(),
          (_, _) {},
          replaceEtag: etag,
        );
      }
    } on DioException catch (error) {
      if (error.response?.statusCode != 412) rethrow;
      // Someone changed the file meanwhile: keep both versions.
      final parent = _parent(uri);
      final copy = uniqueName(
        conflictName(id.name, DateTime.now()),
        await _names(cloud, parent),
      );
      await cloud.upload(
        childUri(parent, [copy]),
        file,
        CancelToken(),
        (_, _) {},
      );
    }
  }

  // ---- Cache ---------------------------------------------------------------

  int _cacheWrites = 0;
  bool _trimming = false;

  void _cacheWritten(File file) {
    if (++_cacheWrites % 16 == 0) {
      unawaited(trimCache(keep: file.path).catchError((Object _) {}));
    }
  }

  static Future<void> purgeCache(String account) async {
    final root = await getTemporaryDirectory();
    final directory = Directory(
      '${root.path}/provider/accounts/${digest(account)}',
    );
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<void> trimCache({String? keep}) async {
    if (_trimming) return;
    _trimming = true;
    try {
      final root = await _cache;
      // Previous versions had a shared namespace which cannot be attributed to accounts.
      for (final name in ['files', 'thumbnails']) {
        final legacy = Directory('${root.path}/$name');
        if (await legacy.exists()) await legacy.delete(recursive: true);
      }
      final accounts = Directory('${root.path}/accounts');
      if (!await accounts.exists()) return;
      final entries = <(File, FileStat)>[];
      var total = 0;
      await for (final file in accounts.list(
        recursive: true,
        followLinks: false,
      )) {
        if (file is! File || file.path.endsWith('.part')) continue;
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) continue;
        total += stat.size;
        if (file.path != keep) entries.add((file, stat));
      }
      entries.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
      final cutoff = DateTime.now().subtract(_cacheAge);
      for (final (file, stat) in entries) {
        if (stat.modified.isAfter(cutoff) && total <= _cacheLimit) break;
        try {
          await file.delete();
          total -= stat.size;
          if (file.parent.parent.path.endsWith('/files')) {
            await file.parent.delete();
          }
        } on FileSystemException {
          // A concurrent request or account removal may have changed the cache.
        }
      }
    } finally {
      _trimming = false;
    }
  }
}

Future<void> serveDocuments() async {
  const channel = MethodChannel('eu.arche/documents');
  const host = MethodChannel('eu.arche/documents-host');
  final preferences = await SharedPreferences.getInstance();
  final configured = preferences.getString('language');
  final language = configured == null || configured == 'system'
      ? PlatformDispatcher.instance.locale.languageCode
      : configured;
  final service = DocumentsService(host, language);
  channel.setMethodCallHandler(service.handle);
  await host.invokeMethod<void>('ready');
  unawaited(service.trimCache().catchError((Object _) {}));
  unawaited(service.resume().catchError((Object _) {}));
}

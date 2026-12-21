import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:mime/mime.dart';
import 'package:xml/xml.dart';

import 'session.dart';

Uri childUri(Uri parent, Iterable<String> names) => parent.replace(
  pathSegments: [
    ...parent.pathSegments.where((part) => part.isNotEmpty),
    ...names,
  ],
  query: '',
);

class CloudFile {
  const CloudFile({
    required this.uri,
    required this.name,
    required this.folder,
    this.id = '',
    this.size,
    this.modified,
    this.etag,
    this.permissions,
    this.favorite = false,
    this.shared = false,
    this.preview = false,
    this.original,
    this.count,
    this.mime,
    this.tags = const [],
    this.lock,
  });

  factory CloudFile.fromJson(Json json) => CloudFile(
    uri: Uri.parse(json['uri'] as String),
    name: json['name'] as String,
    folder: json['folder'] as bool,
    id: json['id'] as String,
    size: json['size'] as int?,
    modified: DateTime.tryParse(json['modified'] as String? ?? ''),
    etag: json['etag'] as String?,
    permissions: json['permissions'] as String?,
    favorite: json['favorite'] == true,
    shared: json['shared'] == true,
    preview: json['preview'] == true,
    original: json['original'] as String?,
    count: json['count'] as int?,
    mime: json['mime'] as String?,
    tags: [for (final tag in json['tags'] as List? ?? []) tag.toString()],
    lock: json['lock'] as String?,
  );

  final Uri uri;
  final String id, name;
  final bool folder, favorite, shared, preview;
  final int? size, count;
  final DateTime? modified;
  final String? permissions, etag, original, mime;

  /// The tags attached to the item (empty when it has none).
  final List<String> tags;

  /// Who holds the lock on the file (an empty text when the owner is not
  /// known), or null when it is not locked.
  final String? lock;
  bool get locked => lock != null;
  String get extension =>
      name.contains('.') ? name.split('.').last.toLowerCase() : '';
  String get contentType =>
      mime ?? lookupMimeType(name) ?? 'application/octet-stream';
  String get key => id.isNotEmpty ? id : uri.path;
  bool get hidden => name.startsWith('.');
  bool allows(String permission) => permissions?.contains(permission) ?? false;
  bool get downloadable => !folder && !allows('X');

  Json toJson() => {
    'uri': uri.toString(),
    'name': name,
    'folder': folder,
    'id': id,
    'size': size,
    'modified': modified?.toIso8601String(),
    'etag': etag,
    'permissions': permissions,
    'favorite': favorite,
    'shared': shared,
    'preview': preview,
    'original': original,
    'count': count,
    'mime': mime,
    'tags': tags,
    'lock': lock,
  };
}

Iterable<CloudFile> visibleCloudFiles(
  Iterable<CloudFile> files,
  bool showHidden,
) => showHidden ? files : files.where((file) => !file.hidden);

class Space {
  Space(this.data, Uri server)
    : root = Uri.parse(
        (data['root'] as Json?)?['webDavUrl'] as String? ??
            server
                .resolve(
                  '/dav/spaces/${Uri.encodeComponent(data['id'] as String)}',
                )
                .toString(),
      );
  final Json data;
  final Uri root;
  String get id => data['id'] as String;
  String get name => data['name'] as String? ?? '';
  String get type => data['driveType'] as String? ?? '';
  String get description => data['description'] as String? ?? '';
  bool get disabled =>
      ((data['root'] as Json?)?['deleted'] as Json?)?['state'] == 'trashed';
  Uri? get illustration {
    for (final item in (data['special'] as List? ?? []).whereType<Json>()) {
      if ((item['specialFolder'] as Json?)?['name'] != 'image') continue;
      final path = item['webDavUrl'] as String?;
      final name = item['name'] as String?;
      if (path != null) return root.resolve(path);
      if (name != null) return childUri(root, ['.space', name]);
    }
    return null;
  }

  Json get quota => data['quota'] as Json? ?? {};

  /// The id of the space's root folder, the item that is followed.
  String get rootId => ((data['root'] as Json?)?['id'] ?? id).toString();

  bool get favorite =>
      data['@libre.graph.me.following'] == true ||
      (data['root'] as Json?)?['@libre.graph.me.following'] == true;

  set favorite(bool value) => data['@libre.graph.me.following'] = value;
}

class FolderListing {
  const FolderListing(this.folder, this.files);
  final CloudFile folder;
  final List<CloudFile> files;
  Json toJson() => {
    'folder': folder.toJson(),
    'files': files.map((e) => e.toJson()).toList(),
  };
  factory FolderListing.fromJson(Json json) => FolderListing(
    CloudFile.fromJson(json['folder'] as Json),
    (json['files'] as List)
        .map((value) => CloudFile.fromJson(value as Json))
        .toList(),
  );
}

class SearchResults {
  const SearchResults(this.files, this.total);
  final List<CloudFile> files;
  final int total;
}

List<CloudFile> parseDavResponse(String source, Uri server) {
  final nodes = XmlDocument.parse(source).rootElement.childElements;
  final items = <CloudFile>[];
  for (final node in nodes.where((node) => node.name.local == 'response')) {
    final relative = node.childElements
        .where((tag) => tag.name.local == 'href')
        .firstOrNull
        ?.innerText;
    if (relative == null) continue;
    final uri = server.resolve(relative);
    if (uri.scheme != 'https' ||
        uri.origin != server.origin ||
        uri.userInfo.isNotEmpty) {
      continue;
    }
    final props = <String, XmlElement>{};
    for (final stat in node.childElements.where(
      (tag) => tag.name.local == 'propstat',
    )) {
      final status = stat.childElements
          .where((tag) => tag.name.local == 'status')
          .firstOrNull
          ?.innerText;
      if (status?.contains(' 200 ') != true) continue;
      final prop = stat.childElements
          .where((tag) => tag.name.local == 'prop')
          .firstOrNull;
      if (prop == null) continue;
      for (final value in prop.childElements) {
        props[value.name.local] = value;
      }
    }
    if (props.isEmpty) continue;
    String? get(String name) => props[name]?.innerText;
    final time = get('trashbin-delete-datetime') ?? get('getlastmodified');
    final seconds = int.tryParse(get('trashbin-delete-timestamp') ?? '');
    DateTime? modified;
    if (seconds != null) {
      modified = DateTime.fromMillisecondsSinceEpoch(
        seconds * 1000,
        isUtc: true,
      );
    } else if (time != null) {
      modified = DateTime.tryParse(time);
      if (modified == null) {
        final offset = RegExp(r' ([+-])(\d{2})(\d{2})$').firstMatch(time);
        try {
          if (offset == null) {
            modified = HttpDate.parse(time);
          } else {
            final minutes = int.parse(offset[2]!) * 60 + int.parse(offset[3]!);
            modified = HttpDate.parse('${time.substring(0, offset.start)} GMT')
                .subtract(
                  Duration(minutes: offset[1] == '+' ? minutes : -minutes),
                );
          }
        } on HttpException {
          // Dates are optional WebDAV properties.
        }
      }
    }
    final name =
        get('trashbin-original-filename') ?? get('name') ?? get('displayname');
    final lock = props['lockdiscovery']?.descendantElements
        .where((element) => element.name.local == 'activelock')
        .firstOrNull;
    final owner = lock?.descendantElements
        .where((element) => element.name.local == 'owner')
        .firstOrNull
        ?.innerText
        .trim();
    final childFiles = int.tryParse(get('contained-file-count') ?? '');
    final childFolders = int.tryParse(get('contained-folder-count') ?? '');
    items.add(
      CloudFile(
        uri: uri,
        name: name == null || name.isEmpty
            ? (uri.pathSegments.where((part) => part.isNotEmpty).lastOrNull ??
                  '')
            : name,
        id: get('fileid') ?? '',
        folder:
            props['resourcetype']?.childElements.any(
              (element) => element.name.local == 'collection',
            ) ??
            false,
        size: int.tryParse(get('getcontentlength') ?? get('size') ?? ''),
        count: childFiles != null && childFolders != null
            ? childFiles + childFolders
            : null,
        mime: get('getcontenttype'),
        modified: modified,
        permissions: get('permissions'),
        favorite: get('favorite') == '1',
        preview: get('has-preview') == '1',
        shared: props['share-types']?.childElements.isNotEmpty ?? false,
        etag: get('getetag'),
        original: get('trashbin-original-location'),
        tags: [
          for (final tag in (get('tags') ?? '').split(','))
            if (tag.trim().isNotEmpty) tag.trim(),
        ],
        lock: lock == null ? null : owner ?? '',
      ),
    );
  }
  return items;
}

Future<List<CloudFile>> _parseDavInIsolate(String source, Uri server) =>
    Isolate.run(() => parseDavResponse(source, server));

class OpenCloud {
  OpenCloud(this.sessions, this.account);
  final Sessions sessions;
  final Account account;
  final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 40),
      sendTimeout: const Duration(seconds: 40),
      followRedirects: false,
    ),
  );

  void terminate() => _dio.close(force: true);

  Uri url(String path) => account.server.resolve(path);

  bool trusted(Uri uri) =>
      uri.scheme == 'https' &&
      uri.origin == account.server.origin &&
      uri.userInfo.isEmpty;

  Future<Response<T>> request<T>(
    String method,
    Uri uri, {
    Object? data,
    Map<String, String> headers = const {},
    ResponseType? type,
    CancelToken? cancel,
    ProgressCallback? progress,
    bool redirectDownload = false,
    Duration? receiveTimeout,
  }) async {
    if (!trusted(uri)) throw const FormatException('OpenCloud URL');
    if (!account.basic &&
        account.refresh != null &&
        account.expiry?.isBefore(
              DateTime.now().add(const Duration(seconds: 30)),
            ) ==
            true) {
      await sessions.renew(account);
    }
    final token = account.access;
    Future<Response<T>> send() => _dio.requestUri<T>(
      uri,
      data: data,
      cancelToken: cancel,
      onSendProgress: progress,
      options: Options(
        method: method,
        responseType: type,
        receiveTimeout: receiveTimeout,
        headers: {...headers, 'Authorization': account.header},
        validateStatus: (status) =>
            status != null &&
            ((status >= 200 && status < 300) ||
                (redirectDownload &&
                    [301, 302, 303, 307, 308].contains(status))),
      ),
    );
    Response<T> response;
    try {
      response = await send();
    } on DioException catch (error) {
      if (error.response?.statusCode != 401 ||
          account.refresh == null ||
          data is Stream) {
        rethrow;
      }
      if (account.access == token) await sessions.renew(account);
      response = await send();
    }
    for (var hop = 0; hop < 4 && redirectDownload; hop++) {
      final status = response.statusCode!;
      if (status < 300) return response;
      final location = response.headers.value('location');
      final target = location == null
          ? null
          : response.realUri.resolve(location);
      if (target == null ||
          target.scheme != 'https' ||
          target.userInfo.isNotEmpty) {
        throw const FormatException('OpenCloud redirect');
      }
      if (response.data is ResponseBody) {
        await (response.data as ResponseBody).stream.listen(null).cancel();
      }
      // Signed download redirects may point to object storage. Only the server
      // issuing the redirect receives the account's credentials.
      response = await _dio.requestUri<T>(
        target,
        cancelToken: cancel,
        options: Options(
          method: method,
          responseType: type,
          headers: {
            ...headers,
            if (trusted(target)) 'Authorization': account.header,
          },
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
        ),
      );
    }
    if (response.statusCode! >= 300) {
      throw const FormatException('OpenCloud redirect');
    }
    return response;
  }

  Future<Json> graph(
    String method,
    String path, {
    Object? data,
    bool beta = false,
    Map<String, String>? query,
  }) async {
    final endpoint = url('/graph/${beta ? 'v1beta1' : 'v1.0'}$path')
        .replace(queryParameters: query);
    final response = await request<Object>(method, endpoint, data: data);
    return switch (response.data) {
      Json value => value,
      List value => {"value": value},
      _ => {},
    };
  }

  Future<Json>? _capabilityRequest;
  Future<Set<String>>? _permissionRequest;
  Future<Json>? _appRequest;

  Future<Json> capabilities() => _capabilityRequest ??= (() async {
    try {
      final result = await request<Json>(
        'GET',
        url('/ocs/v1.php/cloud/capabilities?format=json'),
        headers: {'OCS-APIRequest': 'true', 'Accept': 'application/json'},
      );
      return (((result.data?['ocs'] as Json?)?['data']
                  as Json?)?['capabilities']
              as Json?) ??
          <String, dynamic>{};
    } catch (_) {
      _capabilityRequest = null;
      return <String, dynamic>{};
    }
  })();

  Future<Set<String>> userPermissions() => _permissionRequest ??= (() async {
    try {
      final response = await request<Json>(
        'POST',
        url('/api/v0/settings/permissions-list'),
        data: {'account_uuid': account.user},
      );
      return (response.data?['permissions'] as List? ?? [])
          .whereType<String>()
          .toSet();
    } catch (_) {
      _permissionRequest = null;
      return <String>{};
    }
  })();

  Future<bool> hasCollabora(CloudFile file) async {
    final catalog = await (_appRequest ??= (() async {
      try {
        final response = await request<Json>('GET', url('/app/list'));
        return response.data ?? <String, dynamic>{};
      } catch (_) {
        _appRequest = null;
        return <String, dynamic>{};
      }
    })());
    for (final type
        in (catalog['mime-types'] as List? ?? []).whereType<Json>()) {
      if (type['mime_type'] != file.contentType &&
          type['ext'] != file.extension) {
        continue;
      }
      if ((type['app_providers'] as List? ?? []).whereType<Json>().any(
        (app) => app['name'] == 'Collabora',
      )) {
        return true;
      }
    }
    return false;
  }

  Future<List<Space>> spaces() async {
    final data = await graph('GET', '/me/drives');
    return (data['value'] as List? ?? [])
        .whereType<Json>()
        .where((space) => space['id'] is String)
        .map((space) => Space(space, account.server))
        .where((space) => trusted(space.root))
        .toList();
  }

  static const _namespaces = 'xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns"';
  static const _props =
      '<d:prop><d:displayname/><d:resourcetype/><d:getetag/>'
      '<d:getcontenttype/><d:getcontentlength/><d:getlastmodified/><oc:fileid/>'
      '<oc:permissions/><oc:favorite/><oc:has-preview/><oc:share-types/><oc:size/>'
      '<oc:contained-file-count/><oc:contained-folder-count/>'
      '<oc:trashbin-original-filename/><oc:trashbin-original-location/>'
      '<oc:trashbin-delete-datetime/><oc:trashbin-delete-timestamp/>'
      '<oc:tags/><d:lockdiscovery/></d:prop>';

  Future<Response<String>> _dav(
    String method,
    Uri uri,
    String body, {
    String depth = '1',
    CancelToken? cancel,
  }) => request<String>(
    method,
    uri,
    data: body,
    headers: {'Depth': depth, 'Content-Type': 'application/xml'},
    type: ResponseType.plain,
    cancel: cancel,
  );

  List<CloudFile> parseDav(String source) =>
      parseDavResponse(source, account.server);

  /// Parses off the UI isolate once the response is big: a folder of a few
  /// thousand entries takes long enough to drop many frames otherwise.
  Future<List<CloudFile>> parseDavAsync(String source) =>
      source.length < 64 * 1024
      ? Future.value(parseDav(source))
      : _parseDavInIsolate(source, account.server);

  Future<List<CloudFile>> propfind(
    Uri uri, {
    String depth = '1',
    CancelToken? cancel,
  }) async => parseDavAsync(
    (await _dav(
      'PROPFIND',
      uri,
      '<d:propfind $_namespaces>$_props</d:propfind>',
      depth: depth,
      cancel: cancel,
    )).data!,
  );

  // Resolve the original resource after a path changes, even if a different
  // object has taken the old name.
  Future<CloudFile?> locate(CloudFile previous) async {
    Future<CloudFile?> stat(Uri uri) async {
      try {
        return (await propfind(uri, depth: '0')).firstOrNull;
      } on DioException catch (error) {
        if (error.response?.statusCode == 404) return null;
        rethrow;
      }
    }

    final current = await stat(previous.uri);
    if (current != null && (previous.id.isEmpty || current.id == previous.id)) {
      return current;
    }
    if (previous.id.isEmpty) return null;
    final Json item;
    try {
      item = await graph('GET', itemPath(previous));
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) return null;
      rethrow;
    }
    final parent = item['parentReference'] as Json?;
    final drive = parent?['driveId'] as String?;
    final parentPath = parent?['path'] as String?;
    final name = item['name'] as String?;
    if (drive == null || parentPath == null || name == null) {
      throw const FormatException('OpenCloud item location');
    }
    final parts = [
      ...parentPath.split('/').where((part) => part.isNotEmpty),
      name,
    ];
    if (parts.any(
      (part) => part == '..' || part == '.' || part.contains('/'),
    )) {
      throw const FormatException('OpenCloud item location');
    }
    final root = url('/dav/spaces/${Uri.encodeComponent(drive)}');
    final renamed = await stat(childUri(root, parts));
    if (renamed?.id != previous.id) {
      throw const FormatException('OpenCloud item identity');
    }
    return renamed;
  }

  static String pathKey(Uri uri) => uri.path.replaceFirst(RegExp(r'/+$'), '');

  Future<FolderListing> list(Uri uri) async {
    final files = await propfind(uri);
    final parent = files
        .where((file) => pathKey(file.uri) == pathKey(uri))
        .firstOrNull;
    if (parent == null || !parent.folder) {
      throw const FormatException('WebDAV directory');
    }
    return FolderListing(
      parent,
      files.where((file) => !identical(file, parent)).toList(),
    );
  }

  Future<SearchResults> search(
    String pattern, {
    int offset = 0,
    CancelToken? cancel,
  }) async {
    final value = XmlText(pattern).toXmlString();
    final response = await _dav(
      'REPORT',
      url('/dav/spaces'),
      '<oc:search-files $_namespaces>'
          '$_props<oc:search><oc:pattern>$value</oc:pattern><oc:limit>100</oc:limit>'
          '<oc:offset>$offset</oc:offset></oc:search></oc:search-files>',
      cancel: cancel,
    );
    final files = await parseDavAsync(response.data!);
    final total = int.tryParse(
      (response.headers.value('content-range') ?? '').split('/').last,
    );
    return SearchResults(files, total ?? offset + files.length);
  }

  Future<void> favorite(CloudFile file, bool value) async {
    final id = Uri.encodeComponent(file.id);
    try {
      await graph(
        value ? 'POST' : 'DELETE',
        value ? '/me/drive/items/$id/follow' : '/me/drive/following/$id',
      );
    } on DioException catch (error) {
      if (![404, 405, 501].contains(error.response?.statusCode)) rethrow;
      final response = await _dav(
        'PROPPATCH',
        file.uri,
        '<d:propertyupdate $_namespaces>'
            '<d:set><d:prop><oc:favorite>${value ? 1 : 0}</oc:favorite></d:prop></d:set></d:propertyupdate>',
      );
      if (response.data?.contains(' 200 ') != true) {
        throw UnsupportedError('WebDAV favorite');
      }
    }
  }

  Future<void> mkdir(Uri folder, String name) async {
    await request('MKCOL', childUri(folder, [name]));
  }

  Future<void> delete(Uri file) async {
    await request('DELETE', file);
  }

  Future<void> relocate(Uri from, Uri to, {bool copy = false}) async {
    if (!trusted(to)) throw const FormatException('OpenCloud destination');
    await request(
      copy ? 'COPY' : 'MOVE',
      from,
      headers: {'Destination': to.toString(), 'Overwrite': 'F'},
    );
  }

  Uri trash(Space space) =>
      url('/dav/spaces/trash-bin/${Uri.encodeComponent(space.id)}');
  Uri versions(CloudFile file) =>
      url('/dav/meta/${Uri.encodeComponent(file.id)}/v');

  Future<List<CloudFile>> entries(Uri uri) async =>
      (await propfind(uri))
          .where((file) => pathKey(file.uri) != pathKey(uri))
          .toList();

  Future<void> restoreVersion(CloudFile version, CloudFile file) async {
    await request(
      'COPY',
      version.uri,
      headers: {'Destination': file.uri.toString()},
    );
  }

  Future<Uint8List> bytes(
    Uri uri, {
    int limit = 5 * 1024 * 1024,
    CancelToken? cancel,
  }) async {
    final response = await request<ResponseBody>(
      'GET',
      uri,
      type: ResponseType.stream,
      cancel: cancel,
      redirectDownload: true,
    );
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.data!.stream) {
      if (builder.length + chunk.length > limit) {
        throw const FormatException('File size');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  Future<String> readText(Uri uri) async =>
      utf8.decode(await bytes(uri), allowMalformed: true);

  Future<void> downloadToSink(
    Uri uri,
    StreamConsumer<List<int>> output,
    CancelToken cancel,
    ProgressCallback tick,
  ) async {
    final response = await request<ResponseBody>(
      'GET',
      uri,
      type: ResponseType.stream,
      cancel: cancel,
      redirectDownload: true,
      headers: const {'Accept-Encoding': 'identity'},
    );
    final total = int.tryParse(response.headers.value('content-length') ?? '');
    var received = 0;
    try {
      await output.addStream(
        response.data!.stream.map((chunk) {
          if (cancel.isCancelled) throw cancel.cancelError!;
          received += chunk.length;
          tick(received, total ?? -1);
          return chunk;
        }),
      );
      if (total != null && received != total) {
        throw const FileSystemException('Incomplete download');
      }
    } finally {
      await output.close();
    }
  }

  Future<void> download(
    Uri uri,
    File file,
    CancelToken cancel,
    ProgressCallback tick, {
    String? resumeEtag,
  }) async {
    final existing = resumeEtag != null && await file.exists()
        ? await file.length()
        : 0;
    Future<Response<ResponseBody>> get({bool resume = false}) =>
        request<ResponseBody>(
          'GET',
          uri,
          type: ResponseType.stream,
          cancel: cancel,
          redirectDownload: true,
          headers: {
            'Accept-Encoding': 'identity',
            if (resume) 'Range': 'bytes=$existing-',
            if (resume) 'If-Range': resumeEtag!,
          },
        );
    Response<ResponseBody> response;
    try {
      response = await get(resume: existing > 0);
    } on DioException catch (error) {
      if (existing == 0 || error.response?.statusCode != 416) rethrow;
      response = await get();
    }
    if (existing > 0 &&
        response.statusCode == 206 &&
        response.headers.value('etag') != resumeEtag) {
      await response.data!.stream.listen(null).cancel();
      response = await get();
    }
    final contentRange = response.headers.value('content-range');
    final append =
        existing > 0 &&
        response.statusCode == 206 &&
        contentRange?.startsWith('bytes $existing-') == true;
    if (response.statusCode == 206 && !append) {
      await response.data!.stream.listen(null).cancel();
      throw const FormatException('Content-Range');
    }
    final remaining = int.tryParse(
      response.headers.value('content-length') ?? '',
    );
    final total = append
        ? int.tryParse(contentRange!.split('/').last) ?? -1
        : remaining ?? -1;
    var received = append ? existing : 0;
    final output = file.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    try {
      await output.addStream(
        response.data!.stream.map((chunk) {
          if (cancel.isCancelled) throw cancel.cancelError!;
          received += chunk.length;
          tick(received, total);
          return chunk;
        }),
      );
      if (total >= 0 && received != total) {
        throw const FileSystemException('Incomplete download');
      }
    } finally {
      await output.close();
    }
  }

  static const _tusHeaders = {'Tus-Resumable': '1.0.0'};

  Future<bool> _uploadTus(
    Uri target,
    File file,
    int length,
    CancelToken cancel,
    ProgressCallback tick,
    Uri? previous,
    Future<void> Function(Uri?) remember, {
    String? etag,
  }) async {
    if (length == 0) return false;
    var session = previous;
    var offset = 0;
    if (session != null) {
      try {
        final status = await request(
          'HEAD',
          session,
          headers: _tusHeaders,
          cancel: cancel,
        );
        offset =
            int.tryParse(status.headers.value('upload-offset') ?? '') ?? -1;
        if (offset < 0 || offset > length) {
          throw const FormatException('Upload offset');
        }
      } on DioException catch (error) {
        if (![404, 410].contains(error.response?.statusCode)) rethrow;
        session = null;
        await remember(null);
      }
    }
    if (session == null) {
      final names = target.pathSegments
          .where((part) => part.isNotEmpty)
          .toList();
      final filename = base64Encode(utf8.encode(names.removeLast()));
      final parent = target.replace(pathSegments: [...names, '']);
      final options = await request('OPTIONS', parent, cancel: cancel);
      if (options.headers
              .value('tus-extension')
              ?.split(',')
              .contains('creation') !=
          true) {
        return false;
      }
      final response = await request(
        'POST',
        parent,
        data: '',
        cancel: cancel,
        headers: {
          ..._tusHeaders,
          'Content-Length': '0',
          'Upload-Length': '$length',
          'Upload-Metadata': 'filename $filename',
          'If-Match': ?etag,
        },
      );
      final location = response.headers.value('location');
      final next = location == null ? null : parent.resolve(location);
      if (next == null || !trusted(next)) {
        throw const FormatException('Upload session URL');
      }
      session = next;
      await remember(session);
    }
    tick(offset, length);
    while (offset < length) {
      const chunk = 8 * 1024 * 1024;
      final end = offset + chunk < length ? offset + chunk : length;
      final start = offset;
      final response = await request(
        'PATCH',
        session,
        data: file.openRead(start, end),
        cancel: cancel,
        progress: (sent, _) => tick(start + sent, length),
        headers: {
          ..._tusHeaders,
          'Content-Type': 'application/offset+octet-stream',
          'Content-Length': '${end - start}',
          'Upload-Offset': '$start',
        },
      );
      offset =
          int.tryParse(response.headers.value('upload-offset') ?? '') ?? -1;
      if (offset != end) throw const FormatException('Upload offset');
    }
    return true;
  }

  Uri uploadStage(Uri target, String key) {
    final parts = target.pathSegments.where((part) => part.isNotEmpty).toList();
    parts[parts.length - 1] = 'arche-upload-$key.part';
    return target.replace(pathSegments: parts);
  }

  Future<void> discardUpload(Uri target, String key) async {
    try {
      await delete(uploadStage(target, key));
    } on DioException {
      /* The stage may not exist. */
    }
  }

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
    final length = await file.length();
    Future<void> put(Uri target, {String? etag}) async {
      await request(
        'PUT',
        target,
        data: file.openRead(),
        cancel: cancel,
        progress: tick,
        headers: {
          'Content-Length': length.toString(),
          'Content-Type':
              lookupMimeType(file.path) ?? 'application/octet-stream',
          'If-Match': ?etag,
        },
      );
    }

    if (replaceEtag != null) {
      if (rememberSession == null ||
          !await _uploadTus(
            uri,
            file,
            length,
            cancel,
            tick,
            uploadSession,
            rememberSession,
            etag: replaceEtag,
          )) {
        await put(uri, etag: replaceEtag);
      }
      return;
    }
    try {
      final existing = await propfind(uri, depth: '0', cancel: cancel);
      if (existing.isNotEmpty) {
        final options = RequestOptions(path: uri.toString(), method: 'PUT');
        throw DioException.badResponse(
          statusCode: 412,
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: 412),
        );
      }
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }
    // Some OpenCloud versions ignore If-None-Match on PUT. A staged upload
    // followed by a WebDAV MOVE with Overwrite: F keeps an existing file intact.
    final random = Random.secure();
    final key =
        resumeKey ??
        List.generate(
          16,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join();
    final staging = uploadStage(uri, key);
    var completed = false;
    try {
      var alreadyStaged = false;
      if (uploadSession != null) {
        try {
          final current = await propfind(staging, depth: '0', cancel: cancel);
          alreadyStaged = current.firstOrNull?.size == length;
        } on DioException catch (error) {
          if (error.response?.statusCode != 404) rethrow;
        }
      }
      if (!alreadyStaged &&
          (rememberSession == null ||
              !await _uploadTus(
                staging,
                file,
                length,
                cancel,
                tick,
                uploadSession,
                rememberSession,
              ))) {
        await put(staging);
      }
      if (cancel.isCancelled) throw cancel.cancelError!;
      await request(
        'MOVE',
        staging,
        headers: {'Destination': uri.toString(), 'Overwrite': 'F'},
      );
      completed = true;
    } finally {
      if (!completed && rememberSession == null) await discardUpload(uri, key);
    }
  }

  String itemPath(CloudFile file, {Space? root}) {
    if (root != null) return '/drives/${Uri.encodeComponent(root.id)}/root';
    final id = file.id;
    final space = id.split('!').first;
    return '/drives/${Uri.encodeComponent(space)}/items/${Uri.encodeComponent(id)}';
  }

  Uri previewUri(CloudFile file) => file.uri.replace(
    queryParameters: {'preview': '1', 'x': '128', 'y': '128'},
  );
}

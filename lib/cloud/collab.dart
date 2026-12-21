import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'opencloud.dart';
import 'session.dart';

/// One line of a file's activity feed ("Ana shared report.pdf").
class Activity {
  const Activity(this.id, this.time, this.message, this.variables);

  factory Activity.fromJson(Json json) {
    final template = json['template'] as Json? ?? const {};
    return Activity(
      json['id']?.toString() ?? '',
      DateTime.tryParse(
        ((json['times'] as Json?)?['recordedTime'] as String?) ?? '',
      ),
      template['message']?.toString() ?? '',
      template['variables'] as Json? ?? const {},
    );
  }

  final String id, message;
  final DateTime? time;
  final Json variables;

  /// The message with its `{placeholders}` replaced by the names they stand for.
  String get text => textFor('{user}');

  /// Like [text], with [unknownUser] standing in for who did it when the server
  /// does not name them (a user that was deleted, or that it cannot look up).
  String textFor(String unknownUser) =>
      message.replaceAllMapped(RegExp(r'\{(\w+)\}'), (match) {
        final name = _name(variables[match[1]]);
        if (name != null) return name;
        return match[1] == 'user' ? unknownUser : match[0]!;
      });

  /// Who did it, when the server says.
  String? get user => _name(variables['user']);

  static String? _name(Object? value) {
    if (value is String) return value.isEmpty ? null : value;
    if (value is Json) {
      for (final key in const [
        'displayName',
        'displayname',
        'name',
        'username',
      ]) {
        final name = value[key];
        if (name is String && name.isNotEmpty) return name;
      }
    }
    return null;
  }
}

/// A button a notification offers (accept or decline a federated share, …).
class NotificationAction {
  const NotificationAction(this.label, this.link, this.method, this.primary);
  final String label, link, method;
  final bool primary;
}

class AppNotification {
  const AppNotification({
    required this.id,
    required this.subject,
    required this.message,
    required this.type,
    this.time,
    this.actions = const [],
  });

  factory AppNotification.fromJson(Json json) => AppNotification(
    id: json['notification_id']?.toString() ?? '',
    subject: json['subject']?.toString() ?? '',
    message: json['message']?.toString() ?? '',
    type: json['object_type']?.toString() ?? '',
    time: DateTime.tryParse(json['datetime']?.toString() ?? ''),
    actions: [
      for (final action in (json['actions'] as List? ?? []).whereType<Json>())
        if (action['link'] is String)
          NotificationAction(
            action['label']?.toString() ?? '',
            action['link'] as String,
            (action['type']?.toString() ?? 'POST').toUpperCase(),
            action['primary'] == true,
          ),
    ],
  );

  final String id, subject, message, type;
  final DateTime? time;
  final List<NotificationAction> actions;
}

/// A server-sent event (`share-created`, `file-locked`, …) and its payload.
class ServerEvent {
  const ServerEvent(this.type, this.data);
  final String type;
  final Json data;
}

/// Turns the lines of an event stream into events. A blank line ends an event;
/// comment lines (keep-alives) and malformed payloads are skipped.
Stream<ServerEvent> parseServerEvents(Stream<String> lines) async* {
  var type = 'message';
  final data = StringBuffer();
  await for (final line in lines) {
    if (line.isEmpty) {
      if (data.isNotEmpty) {
        try {
          final payload = jsonDecode(data.toString());
          yield ServerEvent(
            type,
            payload is Json ? payload : {'value': payload},
          );
        } on FormatException {
          // Not JSON: nothing a client could act on.
        }
      }
      type = 'message';
      data.clear();
    } else if (line.startsWith('event:')) {
      type = line.substring(6).trim();
    } else if (line.startsWith('data:')) {
      if (data.isNotEmpty) data.write('\n');
      data.write(line.substring(5).trimLeft());
    }
  }
}

/// The text a search hit shows under its name: the server wraps the matching
/// words in markup, which is dropped.
String? cleanSummary(Object? summary) {
  if (summary is! String) return null;
  final text = summary
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return text.isEmpty ? null : text;
}

/// A search query in the server's KQL, from the words the user typed and the
/// filters they picked.
String buildSearchQuery(
  String text, {
  String? type,
  DateTime? since,
  String? tag,
}) {
  String quote(String value) => '"${value.replaceAll('"', '')}"';
  String two(int value) => value.toString().padLeft(2, '0');
  return [
    if (text.trim().isNotEmpty) text.trim(),
    if (type != null) 'mediatype:$type',
    if (since != null)
      'mtime>=${since.year}-${two(since.month)}-${two(since.day)}',
    if (tag != null) 'tag:${quote(tag)}',
  ].join(' AND ');
}

extension OpenCloudCollaboration on OpenCloud {
  static String _enc(String value) => Uri.encodeComponent(value);

  // Tags.

  Future<List<String>> allTags() async {
    final data = await graph('GET', '/extensions/org.libregraph/tags');
    return [for (final tag in data['value'] as List? ?? []) tag.toString()];
  }

  Future<void> assignTags(CloudFile file, List<String> tags) async {
    if (tags.isEmpty) return;
    await graph(
      'PUT',
      '/extensions/org.libregraph/tags',
      data: {'resourceId': file.id, 'tags': tags},
    );
  }

  Future<void> unassignTags(CloudFile file, List<String> tags) async {
    if (tags.isEmpty) return;
    await graph(
      'DELETE',
      '/extensions/org.libregraph/tags',
      data: {'resourceId': file.id, 'tags': tags},
    );
  }

  // Activities.

  Future<List<Activity>> activities(CloudFile file, {int limit = 50}) async {
    final data = await graph(
      'GET',
      '/extensions/org.libregraph/activities',
      beta: true,
      query: {'kql': 'itemid:${file.id} AND limit:$limit AND sort:desc'},
    );
    return [
      for (final item in (data['value'] as List? ?? []).whereType<Json>())
        Activity.fromJson(item),
    ];
  }

  // Search: what matched.

  /// The text around the match of each hit of [query], by file id. The WebDAV
  /// search does not return it, so this asks the Graph search for the same
  /// query; a server without it gives nothing.
  Future<Map<String, String>> searchSummaries(
    String query, {
    int from = 0,
    int size = 100,
    CancelToken? cancel,
  }) async {
    try {
      final response = await request<Object>(
        'POST',
        url('/graph/v1beta1/search/query'),
        data: {
          'requests': [
            {
              'entityTypes': ['driveItem'],
              'query': {'queryString': query},
              'from': from,
              'size': size,
            },
          ],
        },
        cancel: cancel,
      );
      final body = response.data;
      final List? responses = body is Json ? body['value'] as List? : null;
      final containers =
          (responses?.firstOrNull as Json?)?['hitsContainers'] as List?;
      final hits = (containers?.firstOrNull as Json?)?['hits'] as List?;
      final summaries = <String, String>{};
      for (final hit in (hits ?? []).whereType<Json>()) {
        final id = ((hit['resource'] as Json?)?['id'] ?? hit['hitId'])
            ?.toString();
        final text = cleanSummary(hit['summary']);
        if (id != null && text != null) summaries[id] = text;
      }
      return summaries;
    } on DioException catch (error) {
      if (CancelToken.isCancel(error)) rethrow;
      return const {};
    } on Object {
      return const {};
    }
  }

  // Favorites of spaces and shares.

  Future<void> follow(String id, bool value) async {
    await graph(
      value ? 'POST' : 'DELETE',
      value
          ? '/me/drive/items/${_enc(id)}/follow'
          : '/me/drive/following/${_enc(id)}',
    );
  }

  // Received shares.

  Future<void> hideShare(String drive, String item, bool hidden) async {
    await graph(
      'PATCH',
      '/drives/${_enc(drive)}/items/${_enc(item)}',
      beta: true,
      data: {'@UI.Hidden': hidden},
    );
  }

  /// Accepts a share: mounts it in the share jail so it syncs.
  Future<void> mountShare(String drive, String name, String remote) async {
    await graph(
      'POST',
      '/drives/${_enc(drive)}/root/children',
      beta: true,
      data: {
        'name': name,
        'remoteItem': {'id': remote},
      },
    );
  }

  /// Declines a share, or stops syncing it.
  Future<void> unmountShare(String drive, String item) async {
    await graph(
      'DELETE',
      '/drives/${_enc(drive)}/items/${_enc(item)}',
      beta: true,
    );
  }

  // Notifications.

  static const _notifications = '/ocs/v2.php/apps/notifications/api/v1';

  Future<List<AppNotification>> notifications() async {
    final response = await request<Object>(
      'GET',
      url('$_notifications/notifications?format=json'),
      headers: {'OCS-APIRequest': 'true', 'Accept': 'application/json'},
    );
    final body = response.data;
    final ocs = body is Json ? body['ocs'] : null;
    final Object? data = ocs is Json ? ocs['data'] : null;
    final list = [
      for (final item in (data as List? ?? []).whereType<Json>())
        AppNotification.fromJson(item),
    ]..sort((a, b) => (b.time ?? DateTime(0)).compareTo(a.time ?? DateTime(0)));
    return list;
  }

  Future<void> deleteNotifications(List<String> ids) async {
    await request<Object>(
      'DELETE',
      url('$_notifications/notifications?format=json'),
      data: {'ids': ids},
      headers: {'OCS-APIRequest': 'true', 'Accept': 'application/json'},
    );
  }

  Future<void> runNotificationAction(NotificationAction action) async {
    final target = url('/').resolve(action.link);
    await request<Object>(
      action.method,
      target,
      headers: {'OCS-APIRequest': 'true', 'Accept': 'application/json'},
    );
  }

  /// The server's live events for this user (shares, locks, notifications…).
  /// The stream reconnects by itself until it is cancelled, and ends when the
  /// server does not offer events.
  Stream<ServerEvent> serverEvents() {
    late StreamController<ServerEvent> controller;
    final cancel = CancelToken();
    var failures = 0;

    Future<void> run() async {
      while (!controller.isClosed) {
        try {
          final response = await request<ResponseBody>(
            'GET',
            url('$_notifications/notifications/sse'),
            headers: {
              'Accept': 'text/event-stream',
              'Cache-Control': 'no-cache',
            },
            type: ResponseType.stream,
            cancel: cancel,
            receiveTimeout: Duration.zero,
          );
          failures = 0;
          final lines = response.data!.stream
              .cast<List<int>>()
              .transform(utf8.decoder)
              .transform(const LineSplitter());
          await for (final event in parseServerEvents(lines)) {
            if (controller.isClosed) return;
            controller.add(event);
          }
        } on DioException catch (error) {
          if (CancelToken.isCancel(error)) return;
          // A server without live events: stop asking.
          if ({404, 405, 501}.contains(error.response?.statusCode)) {
            if (!controller.isClosed) unawaited(controller.close());
            return;
          }
        } on Object {
          // A dropped connection: reconnect below.
        }
        if (controller.isClosed) return;
        failures++;
        await Future<void>.delayed(
          Duration(seconds: math.min(120, 3 * failures)),
        );
      }
    }

    controller = StreamController<ServerEvent>(
      onListen: () => unawaited(run()),
      onCancel: () {
        cancel.cancel();
        return controller.close();
      },
    );
    return controller.stream;
  }

  // Creating documents with the server's office app.

  /// The kinds of document the office app can create: `(extension, name)`.
  Future<List<(String, String)>> creatableDocuments() async {
    try {
      final response = await request<Json>('GET', url('/app/list'));
      return [
        for (final type
            in (response.data?['mime-types'] as List? ?? []).whereType<Json>())
          if (type['allow_creation'] == true &&
              (type['ext']?.toString() ?? '').isNotEmpty)
            (
              type['ext'].toString().replaceFirst('.', ''),
              (type['name'] ?? type['ext']).toString(),
            ),
      ];
    } on Object {
      return const [];
    }
  }

  /// Creates an empty office document named [name] in the folder [parentId].
  Future<void> createWithApp(String parentId, String name) async {
    final capabilities = await this.capabilities();
    final providers =
        ((capabilities['files'] as Json?)?['app_providers'] as List? ?? [])
            .whereType<Json>();
    final target = url(
      providers.firstOrNull?['new_url'] as String? ?? '/app/new',
    );
    await request<Object>(
      'POST',
      target.replace(
        queryParameters: {'parent_container_id': parentId, 'filename': name},
      ),
    );
  }

  // Space image.

  /// Sets the picture of a space from PNG bytes: the file goes to
  /// `.space/image.png`, then the space points at it.
  Future<void> setSpaceImage(Space space, Uint8List png) async {
    final meta = childUri(space.root, ['.space']);
    try {
      await request<Object>('MKCOL', meta);
    } on DioException catch (error) {
      // 405: the folder is already there.
      if (error.response?.statusCode != 405) rethrow;
    }
    // A new name each time, so every cache of the previous picture is bypassed.
    final target = childUri(meta, [
      'image-${DateTime.now().millisecondsSinceEpoch}.png',
    ]);
    final previous = space.illustration;
    final response = await request<Object>(
      'PUT',
      target,
      data: png,
      headers: {'Content-Type': 'application/octet-stream'},
    );
    var fileId = response.headers.value('oc-fileid');
    fileId ??= (await propfind(target, depth: '0')).firstOrNull?.id;
    if (fileId == null || fileId.isEmpty) {
      throw const FormatException('Space image id');
    }
    await graph(
      'PATCH',
      '/drives/${_enc(space.id)}',
      data: {
        'special': [
          {
            'specialFolder': {'name': 'image'},
            'id': fileId,
          },
        ],
      },
    );
    // The old picture is no longer used: remove it, but never fail for it.
    if (previous != null && previous.path.contains('/.space/')) {
      try {
        await request<Object>('DELETE', previous);
      } on DioException {
        /* The new picture is already set. */
      }
    }
  }
}

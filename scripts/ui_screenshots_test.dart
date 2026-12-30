// Real-app screenshots for reviewing UI changes (not part of the default test
// run). The app runs against a local fixture server; images are written to
// artifacts/review/ (git-ignored) with:
//
//   flutter test scripts/ui_screenshots_test.dart --update-goldens
//
// Add a scenario here for every UI change and look at the PNGs afterwards.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/updates.dart';
import 'package:arche/main.dart';
import 'package:arche/ui/image_embed.dart';
import 'package:arche/ui/nav_bar.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/style.dart';
import 'package:arche/ui/text_editor.dart';
import 'package:arche/ui/toast.dart';
import 'package:arche/ui/updates.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:pdfrx/src/widgets/interactive_viewer.dart' as pdfrx_viewer;
import 'package:shared_preferences/shared_preferences.dart';

final _server = Uri.https('example.org');
final _root = _server.resolve('/dav/spaces/personal');
final _account = Account(
  _server,
  'demo',
  'Simon Verbois',
  'client',
  _server.origin,
  const [],
  'demo',
  null,
  null,
  basic: true,
);
const _defaultNames = [
  ('Archives', true),
  ('Documents', true),
  ('Photos', true),
  ('Garden plan.pdf', false),
  ('Project notes.md', false),
  ('Winter photos.zip', false),
];

var _names = _defaultNames;

// How long ago each file changed, by name; the others carry no date.
var _ages = <String, Duration>{};

// What the connectivity plugin reports.
var _network = ['wifi'];

// Delay applied to every response, to look at what shows before the server
// answers.
var _delay = Duration.zero;
Completer<void>? _holdArchives;
bool _favoriteArchive = false;
(String, Uri)? _relocated;

// Tags and locks by file name, what the server's activity feed and Graph search
// answer, the notifications it holds, and whether the office app can create
// documents.
var _tagged = <String, List<String>>{};
var _locked = <String, String>{};
var _activities = <Map<String, dynamic>>[];
var _summaries = <String, String>{};
var _notifications = <Map<String, dynamic>>[];
var _officeTypes = <Map<String, dynamic>>[];
var _sharedWithMe = <Map<String, dynamic>>[];
var _capabilityData = <String, dynamic>{};
var _permissionList = <String>[];
var _spaceList = <Map<String, dynamic>>[];
// The personal space's quota; a missing total means unlimited.
var _quota = <String, dynamic>{'used': 4864000000, 'total': 16106127360};
final _calls = <String>[];
// The open live-event connections of the app.
final _liveEvents = <HttpResponse>[];
var _liveEnabled = false;

// The path the fixture server sent to the trash, and the uploads it holds.
String? _trashed;
Completer<void>? _holdUploads;

class _FixtureHttpClient implements HttpClient {
  _FixtureHttpClient(this.client, this.port);
  final HttpClient client;
  final int port;
  @override
  set connectionTimeout(Duration? timeout) =>
      client.connectionTimeout = timeout;
  @override
  set idleTimeout(Duration timeout) => client.idleTimeout = timeout;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (url.origin != _server.origin) throw StateError('Unexpected URL: $url');
    return client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  void close({bool force = false}) => client.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Overrides extends HttpOverrides {
  _Overrides(this.port);
  final int port;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FixtureHttpClient(super.createHttpClient(context), port);
}

String _entry(
  String name,
  bool folder, {
  bool root = false,
  Uri? parent,
  Uri? self,
}) {
  final uri = self ?? (root ? _root : childUri(parent ?? _root, [name]));
  return '''
    <d:response><d:href>${uri.path}</d:href><d:propstat><d:prop>
    <d:displayname>$name</d:displayname>
    <d:resourcetype>${folder ? '<d:collection/>' : ''}</d:resourcetype>
    <d:getetag>"${_etags[name] ?? 1}"</d:getetag>
    <oc:fileid>${name.hashCode.abs()}</oc:fileid>
    ${_favoriteArchive && name == 'Archives' ? '<oc:favorite>1</oc:favorite>' : ''}
    ${name == 'Office preview.docx' ? '<oc:has-preview>1</oc:has-preview>' : ''}
    ${_tagged[name] == null ? '' : '<oc:tags>${_tagged[name]!.join(',')}</oc:tags>'}
    ${_locked[name] == null ? '' : '<d:lockdiscovery><d:activelock><d:owner>${_locked[name]}</d:owner></d:activelock></d:lockdiscovery>'}
    <oc:permissions>${folder ? 'RDNVCK' : 'RDNVW'}</oc:permissions>
    ${folder ? '' : '<d:getcontentlength>17280</d:getcontentlength>'}
    ${_ages[name] == null ? '' : '<d:getlastmodified>${HttpDate.format(DateTime.now().toUtc().subtract(_ages[name]!))}</d:getlastmodified>'}
    </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>''';
}

// The version of a file, bumped by a scenario to make it change on the server.
final _etags = <String, int>{};

// Permissions of the item opened in "Manage access", changed by the page.
List<Map<String, dynamic>> _shares = [];
const _roles = [
  {
    'id': 'viewer',
    'displayName': 'Can view',
    'description': 'View and download.',
  },
  {
    'id': 'editor',
    'displayName': 'Can edit',
    'description': 'View, upload, edit, delete.',
  },
];

Future<bool> _servePermissions(HttpRequest request, String body) async {
  final path = request.uri.path;
  final match = RegExp(
    r'^/graph/v1beta1/drives/[^/]+/items/[^/]+/(permissions|invite|createLink)(?:/([^/]+))?$',
  ).firstMatch(path);
  if (match == null) return false;
  final response = request.response..headers.contentType = ContentType.json;
  final data = body.isEmpty ? <String, dynamic>{} : jsonDecode(body) as Map;
  switch ((request.method, match.group(1))) {
    case ('GET', 'permissions'):
      response.write(
        jsonEncode({
          '@libre.graph.permissions.roles.allowedValues': _roles,
          'value': _shares,
        }),
      );
    case ('POST', 'invite'):
      final recipient = (data['recipients'] as List).first as Map;
      _shares.add({
        'id': 'u${_shares.length}',
        'roles': data['roles'],
        'grantedToV2': {
          recipient['@libre.graph.recipient.type'] ?? 'user': {
            'id': recipient['objectId'] ?? recipient['email'],
            'displayName': recipient['email'] != null
                ? recipient['email']
                : recipient['objectId'] == 'g1'
                ? 'Family'
                : 'Alice Martin',
          },
        },
      });
      response.write(jsonEncode({'value': _shares}));
    case ('POST', 'createLink'):
      final link = {
        'id': 'l${_shares.length}',
        'hasPassword': data['password'] != null,
        'link': {
          'type': data['type'],
          'webUrl': 'https://example.org/s/abc${_shares.length}',
          '@libre.graph.displayName': data['displayName'] ?? '',
        },
      };
      _shares.add(link);
      response.write(jsonEncode(link));
    case ('DELETE', 'permissions'):
      _shares.removeWhere((share) => share['id'] == match.group(2));
      response.statusCode = HttpStatus.noContent;
    case ('PATCH', 'permissions'):
      _shares.firstWhere((share) => share['id'] == match.group(2))['roles'] =
          data['roles'];
      response.write('{}');
    default:
      response.statusCode = HttpStatus.notFound;
  }
  await response.close();
  return true;
}

// Two levels of folders under the root, then plain files: a finite tree.
String _children(String path) {
  final folder = _server.resolve(path);
  final depth = path
      .replaceFirst('/dav/spaces/personal/', '')
      .split('/')
      .length;
  final names = depth < 2
      ? ['Taxes', 'Receipts']
      : ['Invoice.pdf', 'Notes.txt', 'README.md'];
  final relocated = _relocated;
  return [
    for (final name in names)
      if (relocated?.$1 != childUri(folder, [name]).path &&
          _trashed != childUri(folder, [name]).path)
        _entry(name, depth < 2, parent: folder),
    if (relocated case (_, final destination)
        when destination.path.startsWith('$path/') &&
            destination.pathSegments.length == folder.pathSegments.length + 1)
      _entry(destination.pathSegments.last, false, self: destination),
  ].join();
}

/// A one-page PDF (the cross-reference table is rebuilt by the reader).
final _pdf = utf8.encode(
  '%PDF-1.4\n'
  '1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n'
  '2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n'
  '3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 4 0 R'
  '/Resources<</Font<</F1 5 0 R>>>>>>endobj\n'
  '4 0 obj<</Length 74>>stream\n'
  'BT /F1 40 Tf 60 740 Td (Garden plan) Tj 0 -60 Td /F1 20 Tf (Page one) Tj ET\n'
  'endstream endobj\n'
  '5 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj\n'
  'trailer<</Root 1 0 R/Size 6>>\n'
  '%%EOF\n',
);

/// A three-page PDF whose middle page is landscape (A4 portrait, A4 landscape,
/// A4 portrait), like a report with a wide table in the middle.
final _mixedPdf = utf8.encode(
  '%PDF-1.4\n'
  '1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n'
  '2 0 obj<</Type/Pages/Kids[3 0 R 4 0 R 5 0 R]/Count 3>>endobj\n'
  '3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 6 0 R'
  '/Resources<</Font<</F1 7 0 R>>>>>>endobj\n'
  '4 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 842 595]/Contents 8 0 R'
  '/Resources<</Font<</F1 7 0 R>>>>>>endobj\n'
  '5 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents 9 0 R'
  '/Resources<</Font<</F1 7 0 R>>>>>>endobj\n'
  '6 0 obj<</Length 60>>stream\n'
  'BT /F1 40 Tf 60 740 Td (Portrait page) Tj ET 40 40 515 3 re f\n'
  'endstream endobj\n'
  '8 0 obj<</Length 60>>stream\n'
  'BT /F1 40 Tf 60 500 Td (Landscape page) Tj ET 40 40 762 3 re f\n'
  'endstream endobj\n'
  '9 0 obj<</Length 60>>stream\n'
  'BT /F1 40 Tf 60 740 Td (Portrait again) Tj ET 40 40 515 3 re f\n'
  'endstream endobj\n'
  '7 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj\n'
  'trailer<</Root 1 0 R/Size 10>>\n'
  '%%EOF\n',
);

/// A 68-page PDF: page N shows its number, so where a reader opens is visible.
final _longPdf = () {
  const pages = 68;
  final kids = [for (var i = 0; i < pages; i++) '${3 + i * 2} 0 R'].join(' ');
  final out = StringBuffer('%PDF-1.4\n')
    ..write('1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n')
    ..write('2 0 obj<</Type/Pages/Kids[$kids]/Count $pages>>endobj\n');
  for (var i = 0; i < pages; i++) {
    final page = 3 + i * 2;
    final text = 'BT /F1 120 Tf 60 250 Td (Page ${i + 1}) Tj ET';
    out
      ..write(
        '$page 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 842 595]'
        '/Contents ${page + 1} 0 R/Resources<</Font<</F1 ${3 + pages * 2} 0 R>>>>>>endobj\n',
      )
      ..write(
        '${page + 1} 0 obj<</Length ${text.length}>>stream\n$text\nendstream endobj\n',
      );
  }
  out
    ..write(
      '${3 + pages * 2} 0 obj<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>endobj\n',
    )
    ..write('trailer<</Root 1 0 R/Size ${4 + pages * 2}>>\n%%EOF\n');
  return utf8.encode(out.toString());
}();

Future<void> _serve(HttpRequest request) async {
  if (_holdUploads case final hold?
      when const ['PUT', 'POST', 'PATCH'].contains(request.method) &&
          request.uri.path.startsWith('/dav/')) {
    // The body is left unread: the upload stays in progress.
    await hold.future;
    request.response.statusCode = HttpStatus.internalServerError;
    await request.response.close();
    return;
  }
  if (_holdUploads != null &&
      (request.method == 'MKCOL' ||
          (request.method == 'PROPFIND' &&
              !_names.any(
                (e) => request.uri.path.endsWith(Uri.encodeComponent(e.$1)),
              ) &&
              request.uri.path.split('/').last.contains('.')))) {
    request.response.statusCode = request.method == 'MKCOL'
        ? HttpStatus.created
        : HttpStatus.notFound;
    await request.response.close();
    return;
  }
  final String body;
  try {
    body = utf8.decode([
      for (final chunk in await request.toList()) ...chunk,
    ], allowMalformed: true);
  } on HttpException {
    // The app dropped the request (a search it replaced).
    return;
  }
  if (_delay > Duration.zero) await Future<void>.delayed(_delay);
  if (request.method == 'PROPFIND' &&
      OpenCloud.pathKey(request.uri) == '${_root.path}/Archives') {
    await _holdArchives?.future;
  }
  if (await _servePermissions(request, body)) return;
  final response = request.response;
  if (request.uri.path.startsWith('/dav/spaces/proj1/')) {
    // The picture of the project space: folder, upload, then clean-up.
    _calls.add('${request.method} ${request.uri.path}');
    response.statusCode = request.method == 'DELETE'
        ? HttpStatus.noContent
        : HttpStatus.created;
    response.headers.set('oc-fileid', 'img1');
    await response.close();
    return;
  }
  if (request.method == 'DELETE') {
    _trashed = request.uri.path;
    response.statusCode = HttpStatus.noContent;
    await response.close();
    return;
  }
  if (request.method == 'MOVE' &&
      request.uri.path.startsWith('/dav/spaces/trash-bin/')) {
    _trashed = null;
    response.statusCode = HttpStatus.created;
    await response.close();
    return;
  }
  if (request.method == 'PROPFIND' &&
      request.uri.path == '/dav/spaces/trash-bin/personal') {
    final original = Uri.decodeComponent(
      (_trashed ?? '').replaceFirst('/dav/spaces/personal/', ''),
    );
    response.statusCode = 207;
    response.headers.contentType = ContentType('application', 'xml');
    response.write('''
      <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
      <d:response><d:href>/dav/spaces/trash-bin/personal</d:href><d:propstat><d:prop>
      <d:resourcetype><d:collection/></d:resourcetype></d:prop>
      <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
      <d:response><d:href>/dav/spaces/trash-bin/personal/entry-1</d:href><d:propstat><d:prop>
      <d:resourcetype/><oc:trashbin-original-filename>${original.split('/').last}</oc:trashbin-original-filename>
      <oc:trashbin-original-location>$original</oc:trashbin-original-location>
      <oc:trashbin-delete-timestamp>1766000000</oc:trashbin-delete-timestamp>
      </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
      </d:multistatus>''');
    await response.close();
    return;
  }
  if (request.method == 'MOVE') {
    _relocated = (
      request.uri.path,
      Uri.parse(request.headers.value('Destination')!),
    );
    response.statusCode = HttpStatus.created;
    await response.close();
    return;
  }
  switch (request.uri.path) {
    case '/graph/v1.0/users':
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'value': [
            {'id': 'u1', 'displayName': 'Alice Martin'},
            {'id': 'u2', 'displayName': 'Alicia Keys'},
          ],
        }),
      );
    case '/graph/v1.0/me/drives':
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'value': [
            {'id': 'personal', 'driveType': 'personal', 'quota': _quota},
            ..._spaceList,
          ],
        }),
      );
    case '/graph/v1.0/drives/proj1':
      _calls.add('${request.method} ${request.uri.path} $body');
      response.headers.contentType = ContentType.json;
      response.write('{}');
    case '/graph/v1.0/extensions/org.libregraph/tags':
      response.headers.contentType = ContentType.json;
      if (request.method == 'GET') {
        response.write(
          jsonEncode({
            'value': {for (final tags in _tagged.values) ...tags}.toList(),
          }),
        );
      } else {
        _calls.add('${request.method} tags $body');
        response.write('{}');
      }
    case '/graph/v1beta1/extensions/org.libregraph/activities':
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'value': _activities}));
    case '/graph/v1beta1/search/query':
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'value': [
            {
              'hitsContainers': [
                {
                  'hits': [
                    for (final entry in _summaries.entries)
                      {
                        'hitId': entry.key,
                        'summary': entry.value,
                        'resource': {'id': entry.key},
                      },
                  ],
                },
              ],
            },
          ],
        }),
      );
    case '/ocs/v2.php/apps/notifications/api/v1/notifications/sse'
        when _liveEnabled:
      // Live events: the connection stays open, the test writes to it.
      response.headers.contentType = ContentType('text', 'event-stream');
      response.bufferOutput = false;
      response.write(': connected\n\n');
      await response.flush();
      _liveEvents.add(response);
      return;
    case '/ocs/v2.php/apps/notifications/api/v1/notifications':
      response.headers.contentType = ContentType.json;
      if (request.method == 'DELETE') {
        _calls.add('DELETE notifications $body');
        _notifications = [];
      }
      response.write(
        jsonEncode({
          'ocs': {'data': _notifications},
        }),
      );
    case '/app/list':
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'mime-types': _officeTypes}));
    case '/app/new':
      _calls.add('POST app/new ${request.uri.query}');
      response.headers.contentType = ContentType.json;
      response.write('{}');
    case final path
        when path.startsWith('/graph/v1beta1/drives/') &&
            request.method != 'GET' &&
            !path.contains('/permissions') &&
            !path.contains('/invite'):
      _calls.add('${request.method} $path $body');
      response.headers.contentType = ContentType.json;
      response.write('{}');
    case final path
        when path.startsWith('/graph/v1.0/me/drive/') &&
            request.method != 'GET':
      _calls.add('${request.method} $path');
      response.statusCode = HttpStatus.noContent;
    case '/graph/v1.0beta1/me/drive/sharedWithMe':
    case '/graph/v1beta1/me/drive/sharedWithMe':
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'value': _sharedWithMe}));
    case '/graph/v1.0beta1/me/drive/sharedByMe':
    case '/graph/v1beta1/me/drive/sharedByMe':
      response.headers.contentType = ContentType.json;
      response.write('{"value":[]}');
    case '/graph/v1.0/me/photo/\$value':
      response.headers.contentType = ContentType('image', 'png');
      response.add(File('assets/brand/app-icon.png').readAsBytesSync());
    case final path
        when path.startsWith('/dav/spaces/personal/') &&
            request.method == 'GET':
      if (path.endsWith('.png') ||
          request.uri.queryParameters['preview'] == '1') {
        response.headers.contentType = ContentType('image', 'png');
        response.add(File('assets/brand/app-icon.png').readAsBytesSync());
      } else if (path.endsWith('.pdf')) {
        response.headers.contentType = ContentType('application', 'pdf');
        response.add(
          path.contains('Mixed')
              ? _mixedPdf
              : path.contains('Long')
              ? _longPdf
              : _pdf,
        );
      } else if (path.contains('Long')) {
        response.headers.contentType = ContentType('text', 'markdown');
        response.write(
          [
            for (var i = 1; i <= 80; i++)
              '## Chapter $i\n\nParagraph of chapter $i, long enough to take a few lines of the screen once it is rendered by the reader.\n',
          ].join('\n'),
        );
      } else if (path.endsWith('.txt')) {
        response.headers.contentType = ContentType('text', 'plain');
        response.write(
          'Shopping list\n\n- Bread\n- Olive oil\n- Tomatoes\n- Coffee\n- Lemons\n\nRemember to check the opening hours before leaving.\n',
        );
      } else {
        response.headers.contentType = ContentType('text', 'markdown');
        response.write(
          '# Project notes\n\nA short **summary** of the project, with a [link](https://example.org) and a list:\n\n- First point\n- Second point\n- Third point\n\n## Details\n\n```dart\nvoid main() => print("hello");\n```\n\n> A quote to finish.\n\n<!-- hidden comment -->\n<h3 align="center">Centered title</h3>\n<p align="center"><b>Bold</b>, <i>italic</i>, <del>struck</del>, <code>code</code> and <a href="https://example.org">a link</a>.</p>\n<hr>\n\n## Quote request\n\n| Request |\n| --- |\n| Hello,<br>I would like several offers.<br>Thank you,<br>Best regards |\n\n### Pasted image\n\n![](data:image/png;base64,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)\n',
        );
      }
    case final path
        when path.startsWith('/dav/spaces/personal/') &&
            path.split('/').last.contains('.'):
      final file = _server.resolve(path);
      response.statusCode = 207;
      response.headers.contentType = ContentType('application', 'xml');
      response.write('''
        <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
        ${_entry(Uri.decodeComponent(path.split('/').last), false, self: file)}
        </d:multistatus>''');
    case final path when path.startsWith('/dav/spaces/personal/'):
      final folder = _server.resolve(path);
      response.statusCode = 207;
      response.headers.contentType = ContentType('application', 'xml');
      response.write('''
        <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
        ${_entry(path.split('/').last, true, self: folder)}
        ${_children(path)}
        </d:multistatus>''');
    case '/dav/spaces/personal':
      response.statusCode = 207;
      response.headers.contentType = ContentType('application', 'xml');
      response.write('''
        <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
        ${_entry('My files', true, root: true)}
        ${_names.where((e) => _trashed != childUri(_root, [e.$1]).path).map((e) => _entry(e.$1, e.$2)).join()}
        </d:multistatus>''');
    case '/dav/spaces' when request.method == 'REPORT':
      // The server's own search: one file the index does not know.
      response.statusCode = 207;
      response.headers.contentType = ContentType('application', 'xml');
      response.write('''
        <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
        ${body.contains('Documents') ? _entry('Documents', true, parent: _root) : _entry('Only on the server.txt', false, parent: _root)}
        </d:multistatus>''');
    case '/api/v0/settings/permissions-list':
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'permissions': _permissionList}));
    case '/ocs/v1.php/cloud/capabilities':
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'ocs': {
            'data': {'capabilities': _capabilityData},
          },
        }),
      );
    default:
      response.statusCode = HttpStatus.notFound;
  }
  await response.close();
}

// Must run inside runAsync: real time passes so the fixture server can answer.
Future<void> _pumpReal(WidgetTester tester, int milliseconds) async {
  for (var i = 0; i < milliseconds ~/ 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _settle(WidgetTester tester, [int milliseconds = 300]) =>
    tester.runAsync(() => _pumpReal(tester, milliseconds));

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
    await _pumpReal(tester, 20);
  }
  expect(finder, findsWidgets);
}

// The system back gesture, as the phone sends it to the app.
Future<void> _systemBack(WidgetTester tester) =>
    // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
    tester.binding.handlePopRoute();

Future<void> _capture(String name) => expectLater(
  find.byType(MaterialApp),
  matchesGoldenFile('../artifacts/review/$name.png'),
);

Future<void> _pickMenuAction(WidgetTester tester, String label) async {
  final action = find.widgetWithText(ActionRow, label);
  if (action.hitTestable().evaluate().isEmpty) {
    final scroll = find.descendant(
      of: find.byType(BottomSheet),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(action, 80, scrollable: scroll);
    await tester.pumpAndSettle();
  }
  expect(action.hitTestable(), findsOneWidget);
  await tester.tap(action.hitTestable());
}

// An update checker that finds a newer release and downloads it forever, so the
// download state can be looked at.
class _FakeUpdater extends Updater {
  final finish = Completer<File>();
  @override
  Future<AppRelease?> latest() async => AppRelease(
    version: '2026.50.1',
    notes: '### Added\n\n- Update check at launch, with a download and install screen in Settings.\n\n### Changed\n\n- The logo colors are now used across the app.\n- Smaller space under the wordmark.',
    apkName: 'eu.arche.arche_2026500001.apk',
    apkUrl: Uri.parse('https://example.org/a.apk'),
    size: 96125830,
    sha256: 'ab',
  );
  @override
  Future<File> download(
    AppRelease release, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancel,
  }) {
    onProgress?.call(41, 100);
    return finish.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dispatcher = TestWidgetsFlutterBinding.instance.platformDispatcher;
  setUp(() => dispatcher.platformBrightnessTestValue = Brightness.light);
  tearDown(dispatcher.clearPlatformBrightnessTestValue);

  setUpAll(() async {
    // With --enable-impeller, the surfaces refract as on the phone.
    await loadLiquidGlass();
    for (final (family, asset) in [
      ('Inter', 'assets/fonts/Inter.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
      (
        'packages/lucide_icons_flutter/Lucide',
        'packages/lucide_icons_flutter/assets/lucide.ttf',
      ),
    ]) {
      final loader = FontLoader(family)..addFont(rootBundle.load(asset));
      await loader.load();
    }
    // The phone's own typeface on Android is Roboto, which the Flutter SDK ships.
    final sdk = Platform.environment['FLUTTER_ROOT'];
    if (sdk != null) {
      final fonts = '$sdk/bin/cache/artifacts/material_fonts';
      final roboto = FontLoader('Roboto');
      for (final weight in ['Light', 'Regular', 'Medium', 'Bold']) {
        final file = File('$fonts/Roboto-$weight.ttf');
        if (file.existsSync()) {
          roboto.addFont(
            Future.value(ByteData.sublistView(file.readAsBytesSync())),
          );
        }
      }
      await roboto.load();
      appFont = 'Roboto';
    }
    // Android's monospace font stands in as Noto Sans Mono, when installed.
    final mono = File('/usr/share/fonts/google-noto-vf/NotoSansMono[wght].ttf');
    if (mono.existsSync()) {
      final loader = FontLoader('monospace')
        ..addFont(Future.value(ByteData.sublistView(mono.readAsBytesSync())));
      await loader.load();
    }
  });

  Future<(Preferences, Sessions, HttpServer)> setup(
    WidgetTester tester,
    Size logical, {
    bool pausedDownload = false,
    List<(String, int)> uploads = const [],
  }) async {
    tester.view.devicePixelRatio = 2.625;
    tester.view.physicalSize = logical * 2.625;
    // A status bar and a gesture bar, as on the phone.
    tester.view.padding = const FakeViewPadding(top: 63, bottom: 63);
    tester.view.viewPadding = const FakeViewPadding(top: 63, bottom: 63);
    addTearDown(tester.view.reset);
    // This opt-in widget test lives outside the default test directory.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({'language': 'en'});
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    final directory = Directory.systemTemp.createTempSync('arche-review-');
    addTearDown(() => directory.deleteSync(recursive: true));
    if (pausedDownload) {
      final accountDir = Directory('${directory.path}/accounts/${_account.id}')
        ..createSync(recursive: true);
      File('${accountDir.path}/state.json').writeAsStringSync(
        jsonEncode({
          'transfers': [
            {
              'id': 'test-download',
              'kind': 'download',
              'uri': _root.resolve('Notes.txt').toString(),
              'name': 'Notes.txt',
              'path': '${accountDir.path}/Notes.txt',
              'status': 'paused',
            },
          ],
        }),
      );
    }
    if (uploads.isNotEmpty) {
      final accountDir = Directory('${directory.path}/accounts/${_account.id}')
        ..createSync(recursive: true);
      File('${accountDir.path}/state.json').writeAsStringSync(
        jsonEncode({
          'transfers': [
            for (final (index, (name, size)) in uploads.indexed)
              {
                'id': 'upload-$index',
                'kind': 'upload',
                'uri': childUri(_root, [name]).toString(),
                'name': name,
                'path': '',
                'source':
                    (File('${accountDir.path}/uploads/$index/$name')
                          ..createSync(recursive: true)
                          ..writeAsBytesSync(List.filled(size, 7)))
                        .path,
                'status': 'waiting',
                'total': size,
              },
          ],
        }),
      );
    }
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final (channel, result) in <(MethodChannel, Object?)>[
      (const MethodChannel('plugins.flutter.io/path_provider'), directory.path),
      (
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        null,
      ),
      (
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        'network',
      ),
    ]) {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => result == 'network' ? _network : result,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final sessions = Sessions()
      ..accounts.add(_account)
      ..active = _account.id;
    final server = (await tester.runAsync(() async {
      final fixture = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      fixture.listen(_serve);
      return fixture;
    }))!;
    return (preferences, sessions, server);
  }

  Future<void> launch(
    WidgetTester tester,
    Preferences preferences,
    Sessions sessions,
    HttpServer server, {
    int? port,
    Finder? ready,
  }) async {
    final target = port ?? server.port;
    await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        await tester.pumpWidget(Arche(preferences, sessions));
        await _waitFor(tester, ready ?? find.text('Garden plan.pdf'));
      }, _Overrides(target)),
    );
    await _settle(tester);
  }

  testWidgets('file actions open in a scrollable bottom sheet', (tester) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(411, 891),
    );
    try {
      await launch(tester, preferences, sessions, server);
      final trigger = find.byTooltip('Actions for Garden plan.pdf');
      final sheet = find.byType(BottomSheet);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      await _capture('drawer-fits');
      await _systemBack(tester);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);

      await tester.tap(trigger);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(411, 420) * 2.625;
      await tester.pumpAndSettle();
      await _capture('drawer-full');
      await tester.scrollUntilVisible(
        find.text('Move to trash'),
        90,
        scrollable: find.descendant(
          of: sheet,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Move to trash').hitTestable(), findsOneWidget);
      await _capture('drawer-full-scrolled');
      await _systemBack(tester);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('file menu on the phone from the screenshots (~377x769 dp)', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      tester.view.devicePixelRatio = 2.6;
      tester.view.physicalSize = const Size(981, 2000);
      tester.view.padding = const FakeViewPadding(top: 73, bottom: 40);
      tester.view.viewPadding = const FakeViewPadding(top: 73, bottom: 40);
      await launch(tester, preferences, sessions, server);
      await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
      await tester.pumpAndSettle();
      await _settle(tester);
      await _capture('drawer-phone');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('start with a slow server: content comes from the cache', (
    tester,
  ) async {
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(411, 891),
    );
    try {
      // First launch: fast server, fills the cache.
      _delay = Duration.zero;
      await launch(tester, preferences, sessions, server);
      await _capture('start-1-first-launch');
      await _settle(tester, 500);
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 200);

      // Second launch: the server takes 4 s to answer.
      _delay = const Duration(seconds: 4);
      await tester.runAsync(
        () => HttpOverrides.runWithHttpOverrides(() async {
          await tester.pumpWidget(Arche(preferences, sessions));
        }, _Overrides(server.port)),
      );
      await _settle(tester, 700);
      await _capture('start-2-slow-server-after-0.7s');
    } finally {
      _delay = Duration.zero;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('navigation: reopened folders show instantly on a slow server', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      // Visit Documents once with a fast server.
      await tester.tap(find.text('Documents'));
      await _settle(tester, 600);
      await _systemBack(tester);
      await _settle(tester, 600);
      // From now on every answer takes 3 s.
      _delay = const Duration(seconds: 3);
      await tester.tap(find.text('Documents'));
      await _settle(tester, 200);
      await _capture('nav-1-reopen-visited-after-0.2s');
      await _systemBack(tester);
      await _settle(tester, 200);
      await _capture('nav-2-back-after-0.2s');
      // Let the slow answers land, then open a folder never visited before.
      await _settle(tester, 3500);
      await tester.tap(find.text('Documents'));
      await _settle(tester, 100);
      await _settle(tester, 3500);
      await tester.tap(find.text('Taxes'));
      await _settle(tester, 200);
      await _capture('nav-3-never-visited-after-0.2s');
      _delay = Duration.zero;
      await _settle(tester, 3500);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      _delay = Duration.zero;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('folder navigation keeps the rows and controls aligned', (
    tester,
  ) async {
    final archives = Completer<void>();
    _holdArchives = archives;
    _favoriteArchive = true;
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      final archive = find.text('Archives');
      final receipts = find.text('Receipts');
      final search = find.byTooltip('Search');
      final add = find.byTooltip('Add');
      final addButton = find.widgetWithIcon(OverlayButton, LucideIcons.plus);
      final sort = find.byTooltip('Sort');
      final firstRowOrigin = tester.getTopLeft(archive);
      final searchRect = tester.getRect(search);
      final addRect = tester.getRect(add);
      final headerRect = tester.getRect(sort);

      void expectControlsInPlace() {
        expect(tester.getRect(search), searchRect);
        expect(tester.getRect(add), addRect);
        expect(tester.getRect(sort), headerRect);
      }

      void expectFavoriteStar() {
        final badge = find.byTooltip('Favorite');
        final tile = find.ancestor(of: badge, matching: find.byType(TypeIcon));
        expect(tile, findsOneWidget);
        final folder = find.descendant(
          of: tile,
          matching: find.byType(FolderGlyph),
        );
        final icon = tester.getRect(folder);
        final star = tester.getRect(badge);
        expect(star.overlaps(icon), isTrue);
        expect(star.center.dx, greaterThan(icon.center.dx));
        expect(star.center.dy, lessThan(icon.center.dy));
      }

      expectFavoriteStar();
      expect(tester.widget<OverlayButton>(addButton).onPressed, isNotNull);

      await tester.tap(archive);
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expectControlsInPlace();
      expect(tester.widget<OverlayButton>(addButton).onPressed, isNull);

      archives.complete();
      await tester.runAsync(() => _waitFor(tester, receipts));
      // Let the folder finish sliding in.
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(receipts), firstRowOrigin);
      expectControlsInPlace();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(receipts), firstRowOrigin);
      await _capture('folder-stable-enter');

      await _systemBack(tester);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(archive), firstRowOrigin);
      expectControlsInPlace();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(archive), firstRowOrigin);
      await _capture('folder-stable-back');

      await tester.tap(find.byTooltip('Switch to grid'));
      await tester.pumpAndSettle();
      expectFavoriteStar();
      await _settle(tester, 400);
      await _capture('folder-favorite-grid');
    } finally {
      if (!archives.isCompleted) archives.complete();
      _holdArchives = null;
      _favoriteArchive = false;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('offline: browse the whole tree, files not downloaded say so', (
    tester,
  ) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      // Online once: the background index lists every folder.
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 2000);
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 200);
      // Then the server is unreachable and the phone has no network.
      final port = server.port;
      await tester.runAsync(() => server.close(force: true));
      _network = ['none'];
      await launch(tester, preferences, sessions, server, port: port);
      await tester.tap(find.text('Documents'));
      await _settle(tester, 300);
      await tester.tap(find.text('Taxes'));
      await _settle(tester, 300);
      await _capture('offline-1-never-opened-folder');
      await tester.tap(find.text('Invoice.pdf'));
      await _settle(tester, 300);
      expect(find.text('This file is not available offline.'), findsOneWidget);
      await _capture('offline-2-file-not-downloaded');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      _network = ['wifi'];
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('offline: a README of a never opened folder is still shown', (
    tester,
  ) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      // Online once: the index also keeps the READMEs it meets.
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 2500);
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 200);
      final port = server.port;
      await tester.runAsync(() => server.close(force: true));
      _network = ['none'];
      await launch(tester, preferences, sessions, server, port: port);
      await tester.tap(find.text('Documents'));
      await _settle(tester, 300);
      await tester.tap(find.text('Taxes'));
      await _settle(tester, 600);
      expect(find.textContaining('Project notes'), findsWidgets);
      await _capture('offline-3-readme');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      _network = ['wifi'];
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  for (final (label, size) in [
    ('phone', const Size(377, 769)),
    ('tablet-portrait', const Size(800, 1280)),
    ('tablet-landscape', const Size(1280, 800)),
  ]) {
    testWidgets('tile view adapts to the width ($label)', (tester) async {
      _delay = Duration.zero;
      _network = ['wifi'];
      final (preferences, sessions, server) = await setup(tester, size);
      try {
        _names = [
          ..._defaultNames,
          for (final name in ['Drone', 'Notes', 'Recipes', 'Trips', 'Taxes'])
            (name, true),
          ('Garden plan.pdf', false),
          ('Project notes.md', false),
          ('Winter photos.zip', false),
        ];
        await preferences.put('layout', 'grid');
        await launch(
          tester,
          preferences,
          sessions,
          server,
          ready: find.text('Drone'),
        );
        await _settle(tester, 800);
        await _capture('grid-$label');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
      } finally {
        _names = _defaultNames;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  testWidgets('long file names wrap on two lines and dates count up', (
    tester,
  ) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    const long = [
      '2024-02-07_solor_rapport-percolation-parcelle-12-neufchateau.pdf',
      '2024-03-11_permis-urbanisation_plan-de-situation.pdf',
      '2024-03-11_permis-urbanisation_presentation-du-projet.pdf',
      '2024-11-18_dony_permis-urbanisation-demande-complementaire-v2.pdf',
      'Garden plan.pdf',
      '2026-12-10_cadgis_extrait-cadastral-lotissement-des-vignes-nord.pdf',
      'Old scan.pdf',
    ];
    _names = [for (final name in long) (name, false)];
    _ages = {
      long[0]: const Duration(seconds: 20),
      long[1]: const Duration(minutes: 27),
      long[2]: const Duration(hours: 3, minutes: 10),
      long[3]: const Duration(hours: 30),
      long[4]: const Duration(days: 4),
      long[5]: const Duration(days: 20),
      long[6]: const Duration(days: 500),
    };
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 800);
      await _capture('long-names-list');
      expect(find.textContaining('Modified:'), findsWidgets);
      await preferences.put('layout', 'grid');
      await _settle(tester, 400);
      await _capture('long-names-grid');
      await preferences.put('layout', 'list');
      await preferences.put('language', 'fr');
      await _settle(tester, 400);
      await _capture('long-names-list-fr');
    } finally {
      _names = _defaultNames;
      _ages = {};
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('scrolling does not leave a file row highlighted', (
    tester,
  ) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    _names = [
      ..._defaultNames,
      for (var index = 1; index <= 18; index++) ('Report $index.pdf', false),
    ];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(840, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      final file = find.text('Garden plan.pdf');
      final start = tester.getCenter(file);
      final finger = await tester.startGesture(start);
      await tester.pump(const Duration(milliseconds: 150));
      await finger.moveBy(const Offset(0, -25));
      await finger.moveBy(const Offset(0, -85));
      await tester.pump(const Duration(milliseconds: 100));
      await finger.up();
      await tester.pumpAndSettle();
      expect(tester.getCenter(file).dy, lessThan(start.dy));
      await _capture('file-scroll-touch');
      final pen = await tester.createGesture(kind: PointerDeviceKind.stylus);
      final row = find.text('Report 3.pdf');
      final penStart = tester.getCenter(row);
      await pen.addPointer(location: penStart);
      await pen.down(penStart);
      await tester.pump(const Duration(milliseconds: 150));
      await pen.moveBy(const Offset(0, -25));
      await pen.moveBy(const Offset(0, -75));
      await tester.pump(const Duration(milliseconds: 100));
      await pen.up();
      await tester.pumpAndSettle();
      await _capture('file-scroll-stylus');

      final sample = Offset(500, penStart.dy - 100);
      Future<Color> rowColor() async {
        final entry = find.byElementPredicate((element) {
          if (element.widget is! InkWell) return false;
          final box = element.renderObject! as RenderBox;
          return (box.localToGlobal(Offset.zero) & box.size).contains(sample);
        });
        RenderObject render = tester.renderObject(entry);
        while (!render.isRepaintBoundary) {
          render = render.parent!;
        }
        final origin = (render as RenderBox).globalToLocal(sample);
        return (await tester.runAsync(() async {
          final image = await (render.debugLayer! as OffsetLayer).toImage(
            origin & const Size(1, 1),
          );
          try {
            final rgba = (await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            return Color.fromARGB(
              rgba.getUint8(3),
              rgba.getUint8(0),
              rgba.getUint8(1),
              rgba.getUint8(2),
            );
          } finally {
            image.dispose();
          }
        }))!;
      }

      const palette = Palette(false);
      // A resting row paints nothing: the background shows through.
      expect((await rowColor()).a, 0);
      await pen.removePointer();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: sample);
      await tester.pumpAndSettle();
      expect(await rowColor(), palette.soft);
      await mouse.removePointer();
    } finally {
      _names = _defaultNames;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  for (final layout in ['list', 'grid']) {
    testWidgets('selection preserves the scrolled README folder in $layout', (
      tester,
    ) async {
      _delay = Duration.zero;
      _network = ['wifi'];
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 430),
      );
      try {
        await preferences.put('layout', layout);
        await launch(
          tester,
          preferences,
          sessions,
          server,
          ready: find.text('Documents'),
        );
        await tester.tap(find.text('Documents'));
        await tester.runAsync(() => _waitFor(tester, find.text('Taxes')));
        await _settle(tester);
        await tester.tap(find.text('Taxes'));
        await tester.runAsync(
          () => _waitFor(tester, find.textContaining('Project notes')),
        );
        await _settle(tester, 400);

        final list = tester.widget<CustomScrollView>(
          find.byType(CustomScrollView),
        );
        final position = list.controller!.position;
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(position.maxScrollExtent);
        await tester.pumpAndSettle();
        final row = find.text(layout == 'list' ? 'Notes.txt' : 'README.md');
        final rect = tester.getRect(row);
        final pixels = position.pixels;
        final extent = position.maxScrollExtent;
        expect(find.byTooltip('Select'), findsNothing);
        await tester.longPress(row);
        await tester.pumpAndSettle();
        expect(find.text('1 selected'), findsOneWidget);
        expect(find.byTooltip('Actions on selection'), findsOneWidget);
        expect(tester.getRect(row), rect);
        expect(position.pixels, pixels);
        expect(position.maxScrollExtent, extent);

        await tester.tap(find.byTooltip('Close'));
        await tester.pumpAndSettle();
        expect(tester.getRect(row), rect);
        expect(position.pixels, pixels);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  testWidgets('a long press starts the multiple selection', (tester) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 600);
      final rowBefore = tester.getTopLeft(find.text('Winter photos.zip')).dy;
      await tester.longPress(find.text('Documents'));
      await _settle(tester, 400);
      // The rows must not move when the selection starts.
      expect(tester.getTopLeft(find.text('Winter photos.zip')).dy, rowBefore);
      await _capture('selection-1-long-press');
      await tester.tap(find.text('Photos'));
      await _settle(tester, 300);
      await _capture('selection-2-second-item');
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Select all'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Select none'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Select all'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('messages stack at the top, three at most', (tester) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 600);
      showToast('Import added to transfers');
      await _settle(tester, 300);
      await _capture('toast-1-one');
      showToast('Downloading…', busy: true);
      showToast('This file is not available offline.');
      showToast('A fourth message pushes the first one out');
      await _settle(tester, 400);
      expect(find.text('Import added to transfers'), findsNothing);
      await _capture('toast-2-stack');
      // The list stays usable under the messages.
      await tester.tap(find.text('Documents'));
      await _settle(tester, 400);
      await _capture('toast-3-navigating');
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 125));
      expect(find.text('Downloading…'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      Toasts.instance.clear();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('search: the index answers first, the server is the fallback', (
    tester,
  ) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    Future<void> type(String text) async {
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), text);
      await _settle(tester, 700);
    }

    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 2000);
      // Online: a name that is in the index, then one that is only on the server.
      await type('INVOICE');
      expect(find.text('Only on the server.txt'), findsNothing);
      await _capture('search-1-index-online');
      await tester.enterText(find.byType(TextField), 'server');
      await _settle(tester, 700);
      expect(find.text('Only on the server.txt'), findsOneWidget);
      await _capture('search-2-server-fallback');
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester, 200);
      // Offline: the index still answers; what it does not know is just empty.
      final port = server.port;
      await tester.runAsync(() => server.close(force: true));
      _network = ['none'];
      await launch(tester, preferences, sessions, server, port: port);
      await type('notes');
      await _capture('search-3-index-offline');
      await tester.enterText(find.byType(TextField), 'server');
      await _settle(tester, 700);
      await _capture('search-4-offline-nothing');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      _network = ['wifi'];
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  for (final dark in [false, true]) {
    testWidgets(
      'fixed navigation stays visible while scrolling (${dark ? 'dark' : 'light'})',
      (tester) async {
        _delay = Duration.zero;
        dispatcher.platformBrightnessTestValue = dark
            ? Brightness.dark
            : Brightness.light;
        final (preferences, sessions, server) = await setup(
          tester,
          const Size(377, 769),
        );
        try {
          // A long list makes the navigation bar visible throughout scrolling.
          _names = [
            ('Garden plan.pdf', false),
            for (var i = 1; i <= 14; i++) ('Report $i.pdf', false),
          ];
          await launch(tester, preferences, sessions, server);
          await _capture('fixed-nav-long-${dark ? 'dark' : 'light'}');
          // The navigation bar stays fixed while the file list scrolls.
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -75),
          );
          await _settle(tester);
          await _capture('fixed-nav-scrolled-${dark ? 'dark' : 'light'}');
        } finally {
          _names = _defaultNames;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => server.close(force: true));
        }
      },
    );
  }

  for (final (name, quota) in [
    ('unlimited', <String, dynamic>{'used': 22340000000}),
    ('quota', <String, dynamic>{'used': 4864000000, 'total': 16106127360}),
    ('full', <String, dynamic>{'used': 15400000000, 'total': 16106127360}),
  ]) {
    for (final dark in [false, true]) {
      testWidgets(
        'storage card in the drawer: $name (${dark ? 'dark' : 'light'})',
        (tester) async {
          _delay = Duration.zero;
          _quota = quota;
          dispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          final (preferences, sessions, server) = await setup(
            tester,
            const Size(377, 769),
          );
          try {
            await launch(tester, preferences, sessions, server);
            await tester.tap(find.byTooltip('Menu'));
            await tester.pumpAndSettle();
            await _settle(tester);
            await _capture('storage-$name-${dark ? 'dark' : 'light'}');
          } finally {
            _quota = {'used': 4864000000, 'total': 16106127360};
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.runAsync(() => server.close(force: true));
          }
        },
      );
    }
  }

  for (final dark in [false, true]) {
    testWidgets(
      'brand colors: default navigation and drawer (${dark ? 'dark' : 'light'})',
      (tester) async {
        _delay = Duration.zero;
        dispatcher.platformBrightnessTestValue = dark
            ? Brightness.dark
            : Brightness.light;
        final (preferences, sessions, server) = await setup(
          tester,
          const Size(377, 769),
        );
        try {
          await launch(tester, preferences, sessions, server);
          await _capture('colors-default-nav-${dark ? 'dark' : 'light'}');
          await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
          await tester.pumpAndSettle();
          await _settle(tester);
          await _capture('colors-drawer-${dark ? 'dark' : 'light'}');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => server.close(force: true));
        }
      },
    );
  }

  for (final dark in [false, true]) {
    testWidgets(
      'updates: launch prompt, screen and Settings (${dark ? 'dark' : 'light'})',
      (tester) async {
        _delay = Duration.zero;
        dispatcher.platformBrightnessTestValue = dark
            ? Brightness.dark
            : Brightness.light;
        final (preferences, sessions, server) = await setup(
          tester,
          const Size(377, 769),
        );
        final updates = UpdateController(
          updater: _FakeUpdater(),
          current: '2026.49.22',
          supported: true,
        );
        final name = dark ? 'dark' : 'light';
        try {
          await tester.runAsync(
            () => HttpOverrides.runWithHttpOverrides(() async {
              await tester.pumpWidget(
                Arche(preferences, sessions, updates: updates),
              );
              await _waitFor(tester, find.text('Update available'));
            }, _Overrides(server.port)),
          );
          await _settle(tester);
          await _capture('update-1-prompt-$name');
          // Shown once: the version is remembered.
          expect(preferences.value('updatePrompted', ''), '2026.50.1');

          await tester.tap(find.text('Update'));
          await tester.pumpAndSettle();
          await _settle(tester, 300);
          await tester.pumpAndSettle();
          await _capture('update-2-screen-$name');

          await tester.tap(find.text('Download and install'));
          await tester.pump(const Duration(milliseconds: 100));
          await _capture('update-3-downloading-$name');
          // Closing the window leaves the download running.
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          expect(updates.stage, UpdateStage.downloading);
          await _capture('update-3b-closed-$name');
          unawaited(
            showUpdateDialog(
              tester.element(find.byType(Scaffold).first),
              updates,
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          // Close the window, then open Settings from the accounts drawer.
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Menu'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Settings'));
          await tester.pumpAndSettle();
          await tester.dragUntilVisible(
            find.text('Check at launch'),
            find.byType(ListView).last,
            const Offset(0, -200),
          );
          await tester.pumpAndSettle();
          await _capture('update-4-settings-$name');
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => server.close(force: true));
        }
      },
    );
  }

  Future<void> access(
    WidgetTester tester,
    HttpServer server,
    Future<void> Function() body,
  ) => tester.runAsync(
    () => HttpOverrides.runWithHttpOverrides(() async {
      await body();
      await _pumpReal(tester, 400);
    }, _Overrides(server.port)),
  );

  testWidgets('a paused transfer offers resume and cancel in its popup', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
      pausedDownload: true,
    );
    try {
      await launch(tester, preferences, sessions, server);
      await access(tester, server, () => tester.tap(find.byTooltip('Menu')));
      await access(tester, server, () => tester.tap(find.text('Tasks')));
      await access(tester, server, () => tester.tap(find.text('Notes.txt')));
      expect(
        find.widgetWithText(PopupMenuItem<String>, 'Resume'),
        findsOneWidget,
      );
      expect(find.text('Pause'), findsNothing);
      await _capture('transfer-paused-popup');
      await access(
        tester,
        server,
        () => tester.tap(find.text('Cancel transfer')),
      );
      expect(find.textContaining('Canceled'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  for (final dark in [false, true]) {
    testWidgets(
      'manage access: list, invite, link, revoke (${dark ? 'dark' : 'light'})',
      (tester) async {
        _delay = Duration.zero;
        dispatcher.platformBrightnessTestValue = dark
            ? Brightness.dark
            : Brightness.light;
        final name = dark ? 'dark' : 'light';
        final (preferences, sessions, server) = await setup(
          tester,
          const Size(377, 769),
        );
        try {
          _shares = [
            {
              'id': 'a',
              'roles': ['editor'],
              'grantedToV2': {
                'user': {'id': 'u1', 'displayName': 'Alice Martin'},
              },
            },
            {
              'id': 'b',
              'roles': ['viewer'],
              'grantedToV2': {
                'group': {'id': 'g1', 'displayName': 'Family'},
              },
            },
            {
              'id': 'c',
              'hasPassword': true,
              'expirationDateTime': '2027-01-31T23:59:59Z',
              'link': {
                'type': 'view',
                'webUrl': 'https://example.org/s/abc',
                '@libre.graph.displayName': 'Holiday photos',
              },
            },
          ];
          await launch(tester, preferences, sessions, server);
          await tester.tap(find.byTooltip('Actions for Documents'));
          await tester.pumpAndSettle();
          await access(tester, server, () async {
            await tester.tap(find.text('Manage access'));
          });
          await _capture('access-1-list-$name');

          // Row menu, then revoke.
          await access(tester, server, () => tester.tap(find.text('Family')));
          expect(
            find.widgetWithText(PopupMenuItem<String>, 'Revoke access'),
            findsOneWidget,
          );
          await _capture('access-2-row-menu-$name');
          await access(
            tester,
            server,
            () => tester.tap(find.text('Revoke access')),
          );
          expect(_shares.length, 3);
          await _capture('access-3-confirm-$name');
          await access(tester, server, () => tester.tap(find.text('Confirm')));
          expect(_shares.length, 2);
          expect(find.text('Family'), findsNothing);
          await _capture('access-4-after-revoke-$name');

          // Invite: search, pick, choose a role.
          await access(tester, server, () => tester.tap(find.text('Invite')));
          await access(
            tester,
            server,
            () => tester.enterText(find.byType(TextField), 'ali'),
          );
          await access(tester, server, () => _pumpReal(tester, 800));
          await _capture('access-5-search-$name');
          await access(
            tester,
            server,
            () => tester.tap(find.text('Alicia Keys')),
          );
          await _capture('access-6-role-$name');
          await access(tester, server, () => tester.tap(find.text('Can view')));
          expect(_shares.length, 3);
          await _capture('access-7-after-invite-$name');

          // Create a link.
          await access(
            tester,
            server,
            () => tester.tap(find.text('Create link')),
          );
          await _capture('access-8-link-form-$name');
          await access(tester, server, () => tester.tap(find.text('Save')));
          expect(_shares.length, 4);
          await _capture('access-9-link-sheet-$name');
        } finally {
          _shares = [];
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => server.close(force: true));
        }
      },
    );
  }

  testWidgets('manage access: nothing shared yet', (tester) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      _shares = [];
      await launch(tester, preferences, sessions, server);
      await tester.tap(find.byTooltip('Actions for Documents'));
      await tester.pumpAndSettle();
      await access(tester, server, () async {
        await tester.tap(find.text('Manage access'));
      });
      await _capture('access-empty');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('move: no press overlay left on a row after entering a folder', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
      await tester.pumpAndSettle();
      await access(tester, server, () => _pickMenuAction(tester, 'Move'));
      await tester.pumpAndSettle();
      // Documents is the 2nd row; the folder it opens also has a 2nd row.
      _delay = const Duration(milliseconds: 150);
      await tester.tap(find.text('Documents'));
      await _settle(tester, 350);
      await _capture('move-overlay-after-entering-a-folder');
      _delay = Duration.zero;
      await _settle(tester, 700);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      _delay = Duration.zero;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('trash: immediate, with an undo that puts the file back', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
      await tester.pumpAndSettle();
      await access(
        tester,
        server,
        () => _pickMenuAction(tester, 'Move to trash'),
      );
      await tester.pumpAndSettle();
      // No question first: the trash keeps the file.
      expect(find.text('Garden plan.pdf'), findsNothing);
      expect(find.text('1 item moved to trash.'), findsOneWidget);
      await _capture('trash-1-undo');
      await access(tester, server, () => tester.tap(find.text('Undo')));
      await tester.pumpAndSettle();
      expect(_trashed, isNull);
      expect(find.text('Garden plan.pdf'), findsOneWidget);
      await _capture('trash-2-restored');
    } finally {
      _trashed = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  for (final dark in [false, true]) {
    testWidgets('sort: menu with the direction on the active criterion '
        '(${dark ? 'dark' : 'light'})', (tester) async {
      _delay = Duration.zero;
      dispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      final name = dark ? 'dark' : 'light';
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        await tester.tap(find.byTooltip('Sort'));
        await tester.pumpAndSettle();
        await _capture('sort-1-menu-$name');
        await tester.tap(find.text('Size').last);
        await tester.pumpAndSettle();
        expect(preferences.value('sort', 'name'), 'size');
        expect(preferences.enabled('descending'), isTrue);
        await tester.tap(find.byTooltip('Sort'));
        await tester.pumpAndSettle();
        await _capture('sort-2-size-$name');
        // The same criterion again reverses the order.
        await tester.tap(find.text('Size').last);
        await tester.pumpAndSettle();
        expect(preferences.enabled('descending'), isFalse);
        await tester.tap(find.byTooltip('Sort'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Name').last);
        await tester.pumpAndSettle();
        expect(preferences.value('sort', 'name'), 'name');
        expect(preferences.enabled('descending'), isFalse);
        await _capture('sort-3-name-$name');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  for (final dark in [true, false]) {
    final theme = dark ? 'dark' : 'light';
    testWidgets('liquid glass: bars over a scrolled list ($theme)', (
      tester,
    ) async {
      _delay = Duration.zero;
      dispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      _holdUploads = Completer<void>();
      final saved = _names;
      _names = [
        for (var i = 1; i <= 4; i++) ('Folder $i', true),
        for (var i = 1; i <= 14; i++) ('Holiday picture $i.png', false),
      ];
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(393, 851),
        uploads: const [('Birthday video.mp4', 30 * 1024 * 1024)],
      );
      try {
        await launch(
          tester,
          preferences,
          sessions,
          server,
          ready: find.text('Folder 1'),
        );
        await access(tester, server, () => _pumpReal(tester, 1500));
        await _capture('glass-1-upload-$theme');
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -330));
        await _settle(tester, 1200);
        await _capture('glass-2-scrolled-$theme');
        // The button half way to its menu, then the menu.
        await tester.tap(find.byTooltip('Add'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        await _capture('glass-3-morph-$theme');
        await _settle(tester, 600);
        await _capture('glass-4-add-$theme');
        await tester.tap(find.byTooltip('Close'));
        await _settle(tester, 600);
        // Back up, the tab bar returns: hold its drop between two tabs.
        await tester.drag(find.byType(CustomScrollView), const Offset(0, 90));
        await _settle(tester, 900);
        final from = tester.getCenter(find.text('Files').last);
        final finger = await tester.startGesture(from);
        await tester.pump(const Duration(milliseconds: 300));
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(const Offset(9, 0));
          await tester.pump(const Duration(milliseconds: 40));
        }
        await tester.pump(const Duration(milliseconds: 500));
        await _capture('glass-5-drop-$theme');
        await finger.up();
        await _settle(tester, 900);
        // The drop left the pill on "Shares": start again from the files.
        await tester.tap(find.text('Files').last);
        await _settle(tester, 1200);
        // Another tab: the page slides in with the pill, then its own tabs.
        await tester.tap(find.text('Shares').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        await _capture('glass-6-slide-$theme');
        await _settle(tester, 1200);
        await _capture('glass-7-shares-$theme');
        await tester.tap(find.text('Shared by me'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await _capture('glass-8-shares-pill-$theme');
        await _settle(tester, 900);
      } finally {
        _holdUploads?.complete();
        _holdUploads = null;
        _names = saved;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  testWidgets('uploads in progress show in their folder', (tester) async {
    _delay = Duration.zero;
    _holdUploads = Completer<void>();
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
      uploads: const [
        ('Screenshot_20261220_201659.jpg', 30 * 1024 * 1024),
        ('Screenshot_20261220_162516_T3 Code.jpg', 30 * 1024 * 1024),
        ('Scan.pdf', 30 * 1024 * 1024),
      ],
    );
    try {
      await launch(tester, preferences, sessions, server);
      await access(tester, server, () => _pumpReal(tester, 1500));
      expect(find.text('Uploads in progress'), findsOneWidget);
      await _capture('uploads-1-in-progress');
    } finally {
      _holdUploads?.complete();
      _holdUploads = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('move: starts in a nested folder and offers the destination', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await access(tester, server, () => tester.tap(find.text('Documents')));
      await access(tester, server, () => tester.tap(find.text('Taxes')));
      await tester.tap(find.byTooltip('Actions for Invoice.pdf'));
      await tester.pumpAndSettle();
      await access(tester, server, () => _pickMenuAction(tester, 'Move'));
      await tester.pumpAndSettle();
      expect(find.text('Move to Taxes'), findsOneWidget);
      expect(find.text('Invoice.pdf'), findsWidgets);
      expect(find.text('Taxes'), findsOneWidget);
      expect(find.text('Notes.txt'), findsOneWidget);
      final moveHere = find.widgetWithText(FilledButton, 'Move');
      expect(tester.widget<FilledButton>(moveHere).onPressed, isNull);

      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      final resultName = find.descendant(
        of: find.byType(ListView),
        matching: find.text('Documents'),
      );
      await access(tester, server, () async {
        await tester.enterText(find.byType(TextField), 'Documents');
        await _waitFor(tester, resultName.hitTestable());
      });
      final result = find.ancestor(
        of: resultName.hitTestable(),
        matching: find.byType(InkWell),
      );
      expect(result, findsOneWidget);
      await access(tester, server, () => tester.tap(result));
      await tester.pumpAndSettle();
      expect(moveHere, findsOneWidget);
      await access(tester, server, () => tester.tap(moveHere));
      // The name can appear twice now that the folder is also the page title.
      expect(find.text('Taxes'), findsWidgets);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Invoice.pdf'), findsNothing);
      expect(_relocated?.$2, childUri(_root, ['Documents', 'Invoice.pdf']));
      expect(find.text('The file was moved.'), findsOneWidget);
      await _capture('move-6-moved-undo');

      // The message offers to move the file back.
      await access(tester, server, () => tester.tap(find.text('Undo')));
      expect(_relocated?.$1, startsWith('/dav/spaces/personal/Documents/'));
      expect(find.text('Undo'), findsNothing);
    } finally {
      _relocated = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  for (final dark in [false, true]) {
    testWidgets('move: destination page (${dark ? 'dark' : 'light'})', (
      tester,
    ) async {
      _delay = Duration.zero;
      dispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      final name = dark ? 'dark' : 'light';
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
        await tester.pumpAndSettle();
        await access(tester, server, () => _pickMenuAction(tester, 'Move'));
        await tester.pumpAndSettle();
        await _capture('move-2-folders-$name');
        await access(tester, server, () => tester.tap(find.text('Documents')));
        await _capture('move-3-subfolders-$name');
        await access(
          tester,
          server,
          () => tester.tap(find.byTooltip('New folder')),
        );
        await _capture('move-4-new-folder-$name');
        // The keyboard of the dialog still up (or sliding away): the page must
        // keep its size.
        tester.view.viewInsets = const FakeViewPadding(bottom: 1000);
        await tester.pump();
        await _capture('move-5-keyboard-$name');
        tester.view.resetViewInsets();
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  for (final dark in [false, true]) {
    testWidgets('settings: choices (${dark ? 'dark' : 'light'})', (
      tester,
    ) async {
      _delay = Duration.zero;
      dispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      final name = dark ? 'dark' : 'light';
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        await tester.tap(find.byTooltip('Menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();
        await _capture('settings-1-top-$name');
        await tester.tap(find.text('Theme'));
        await tester.pumpAndSettle();
        await _capture('settings-2-theme-dialog-$name');
        await tester.tap(
          find.descendant(of: find.byType(Dialog), matching: find.text('Dark')),
        );
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView).last, const Offset(0, -150));
        await tester.pumpAndSettle();
        await _capture('settings-3-after-theme-$name');
        await tester.tap(find.text('Default home tab'));
        await tester.pumpAndSettle();
        await _capture('settings-4-home-tab-$name');
        await tester.tap(find.text('Favorites'));
        await tester.pumpAndSettle();
        await _capture('settings-5-home-tab-chosen-$name');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  testWidgets('settings: the app opens on the chosen home tab', (tester) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await preferences.put('homeTab', 'favorites');
      await launch(
        tester,
        preferences,
        sessions,
        server,
        ready: find.byTooltip('Menu'),
      );
      await access(tester, server, () => _pumpReal(tester, 1500));
      await _capture('settings-6-opens-on-favorites');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets(
    'pdf reader: a landscape page does not shrink the portrait ones',
    (tester) async {
      _names = [..._defaultNames, ('Mixed pages.pdf', false)];
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        final reader = find.byKey(const Key('readingDocument'));
        await access(tester, server, () async {
          await tester.tap(find.text('Mixed pages.pdf'));
          await _waitFor(tester, reader);
          await _pumpReal(tester, 1500);
        });
        await _capture('pdf-mixed-1-portrait');
        final controller = tester
            .widget<PdfViewer>(find.byType(PdfViewer))
            .controller!;
        unawaited(controller.goToPage(pageNumber: 2));
        await _settle(tester, 1200);
        await _capture('pdf-mixed-2-landscape');
        // Pages are as wide as the screen: nothing sticks out sideways.
        final layout = controller.layout;
        for (final rect in layout.pageLayouts) {
          expect(rect.width, closeTo(layout.pageLayouts.first.width, 0.01));
        }
        expect(controller.currentZoom, closeTo(controller.minScale, 0.01));
      } finally {
        _names = _defaultNames;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    },
  );

  testWidgets(
    'pdf reader: the reading position is forgotten when the file changes',
    (tester) async {
      _names = [..._defaultNames, ('Long report.pdf', false)];
      _etags.clear();
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        final reader = find.byKey(const Key('readingDocument'));
        Future<PdfViewerController> open() async {
          await access(tester, server, () async {
            await tester.tap(find.text('Long report.pdf'));
            await _waitFor(tester, reader);
            await _pumpReal(tester, 2500);
          });
          return tester.widget<PdfViewer>(find.byType(PdfViewer)).controller!;
        }

        Future<void> leave() async {
          await tester.tap(find.byIcon(LucideIcons.arrowLeft));
          await _settle(tester, 1500);
        }

        var controller = await open();
        expect(controller.pageNumber, 1);
        await _capture('pdf-long-1-first-open');
        unawaited(controller.goToPage(pageNumber: 20));
        await _settle(tester, 1500);
        expect(controller.pageNumber, 20);
        await leave();

        // Same version of the file: the reading resumes where it stopped.
        controller = await open();
        expect(controller.pageNumber, 20);
        expect(find.text('Resumed on page 20'), findsOneWidget);
        await _capture('pdf-long-2-same-version');
        await tester.tap(find.text('Start over'));
        await _settle(tester, 1200);
        expect(controller.pageNumber, 1);
        await _capture('pdf-long-2b-start-over');
        unawaited(controller.goToPage(pageNumber: 20));
        await _settle(tester, 1500);
        await leave();

        // The file was replaced on the server: start from the top again.
        _etags['Long report.pdf'] = 2;
        await tester.drag(find.byType(Scrollable).first, const Offset(0, 300));
        await _settle(tester, 2000);
        controller = await open();
        expect(controller.pageNumber, 1);
        expect(find.textContaining('Resumed'), findsNothing);
        await _capture('pdf-long-3-file-changed');
      } finally {
        _names = _defaultNames;
        _etags.clear();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    },
  );

  testWidgets('text reader: resumes where it stopped and can start over', (
    tester,
  ) async {
    _names = [..._defaultNames, ('Long notes.md', false)];
    _etags.clear();
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      final reader = find.byKey(const Key('readingDocument'));
      Future<ScrollPosition> open() async {
        await access(tester, server, () async {
          await tester.tap(find.text('Long notes.md'));
          await _waitFor(tester, reader);
          await _pumpReal(tester, 1200);
        });
        return tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position;
      }

      var position = await open();
      expect(position.pixels, 0);
      await _capture('text-long-1-first-open');
      position.jumpTo(position.maxScrollExtent * 0.4);
      await _settle(tester, 300);
      final stopped = position.pixels / position.maxScrollExtent;
      expect(stopped, greaterThan(0.05));
      await _settle(tester, 1200);
      await tester.tap(find.byIcon(LucideIcons.arrowLeft));
      await _settle(tester, 1500);

      position = await open();
      expect(
        position.pixels / position.maxScrollExtent,
        closeTo(stopped, 0.02),
      );
      expect(find.text('Resumed where you left off'), findsOneWidget);
      await _capture('text-long-2-resumed');

      await tester.tap(find.text('Start over'));
      await _settle(tester, 1200);
      expect(position.pixels, 0);
      await _capture('text-long-3-start-over');
    } finally {
      _names = _defaultNames;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  for (final (document, name) in [
    ('Sunset.png', 'photo'),
    ('Office preview.docx', 'office'),
  ]) {
    testWidgets('double tap zooms the $name reader in and out', (tester) async {
      _names = [..._defaultNames, (document, false)];
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        final reader = find.byKey(const Key('readingDocument'));
        await access(tester, server, () async {
          await tester.tap(find.text(document));
          await _waitFor(tester, reader);
          await _pumpReal(tester, 400);
        });
        final viewer = find.byType(pdfrx_viewer.InteractiveViewer);
        double scale() => tester
            .widget<pdfrx_viewer.InteractiveViewer>(viewer)
            .transformationController!
            .value
            .getMaxScaleOnAxis();
        await _capture('doubletap-$name-fit');
        // A single tap hides the bar at once, with no wait for a double tap.
        expect(find.byType(AppBar), findsOneWidget);
        await tester.tapAt(const Offset(250, 350));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(AppBar), findsNothing);
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tapAt(const Offset(250, 350));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(AppBar), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 500));
        Future<void> doubleTap(Offset at) async {
          await tester.tapAt(at);
          await tester.pump(const Duration(milliseconds: 80));
          await tester.tapAt(at);
          // The animation starts on a frame of its own, then runs.
          await tester.pump(const Duration(milliseconds: 16));
          await tester.pump(const Duration(milliseconds: 500));
        }

        await doubleTap(const Offset(250, 350));
        expect(scale(), closeTo(2.5, 0.01));
        await _capture('doubletap-$name-in');
        await doubleTap(const Offset(250, 350));
        expect(scale(), closeTo(1, 0.01));
        await _capture('doubletap-$name-out');
      } finally {
        _names = _defaultNames;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  for (final (document, name) in [
    ('Sunset.png', 'photo'),
    ('Office preview.docx', 'office'),
  ]) {
    testWidgets('pinch in the $name reader', (tester) async {
      _names = [..._defaultNames, (document, false)];
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        final reader = find.byKey(const Key('readingDocument'));
        await access(tester, server, () async {
          await tester.tap(find.text(document));
          await _waitFor(tester, reader);
          await _pumpReal(tester, 400);
        });
        await _capture('pinch-$name-fit');
        final center = tester.getCenter(reader);
        final left = await tester.startGesture(center - const Offset(45, 0));
        final right = await tester.startGesture(center + const Offset(45, 0));
        for (var step = 0; step < 5; step++) {
          await left.moveBy(const Offset(-15, 0));
          await right.moveBy(const Offset(15, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
        await _capture('pinch-$name-zoomed');
        expect(find.byTooltip('Back'), findsOneWidget);
      } finally {
        _names = _defaultNames;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  for (final dark in [false, true]) {
    testWidgets('readers and editor (${dark ? 'dark' : 'light'})', (
      tester,
    ) async {
      _delay = Duration.zero;
      dispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      final name = dark ? 'dark' : 'light';
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 940),
      );
      Future<void> step(Future<void> Function() body) =>
          access(tester, server, body);
      try {
        _names = [
          ..._defaultNames,
          ('Shopping list.txt', false),
          ('Sunset.png', false),
        ];
        await launch(tester, preferences, sessions, server);

        await step(() => tester.tap(find.byTooltip('Sort')));
        await tester.pumpAndSettle();
        await step(() => tester.tap(find.text('Size')));
        await tester.pumpAndSettle();
        expect(preferences.value('sort', 'name'), 'size');
        await step(() => tester.tap(find.byTooltip('Sort')));
        await tester.pumpAndSettle();
        await step(() => tester.tap(find.text('Name')));
        await tester.pumpAndSettle();
        await step(() => tester.tap(find.byTooltip('Add')));
        expect(find.text('Import files'), findsOneWidget);
        await _capture('home-add-sheet-$name');
        await step(() => tester.tap(find.text('Create a folder')));
        await step(() => tester.tap(find.text('Cancel')));

        // Markdown reader.
        await step(() => tester.tap(find.text('Project notes.md')));
        await step(() => _pumpReal(tester, 600));
        await _capture('readers-1-markdown-$name');
        // The button turns into the menu: a frame on the way, then the end.
        await tester.tap(find.byTooltip('Actions'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        await _capture('readers-2a-menu-opening-$name');
        await tester.pump(const Duration(milliseconds: 400));
        await _capture('readers-2-markdown-menu-$name');
        // A tap anywhere else (here on the bar) folds it back.
        await _systemBack(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await _capture('readers-2b-menu-closing-$name');
        await tester.pump(const Duration(milliseconds: 400));
        await _capture('readers-2c-menu-closed-$name');
        await step(() => tester.tap(find.byTooltip('Back')));

        await step(() => tester.tap(find.text('Sunset.png')));
        expect(find.byTooltip('Open in…'), findsOneWidget);
        await _capture('readers-image-$name');
        await step(() => tester.tap(find.byTooltip('Actions')));
        expect(find.text('Rename'), findsOneWidget);
        expect(find.text('Send'), findsOneWidget);
        await _capture('readers-image-menu-$name');
        await step(() => _systemBack(tester));
        await step(() => tester.tap(find.byTooltip('Back')));

        // PDF reader: a tap hides the bar and the button, another brings them back.
        await step(() => tester.tap(find.text('Garden plan.pdf')));
        await step(() => _pumpReal(tester, 1500));
        expect(find.byTooltip('Open in…'), findsOneWidget);
        expect(find.text('1 / 1'), findsOneWidget);
        await _capture('readers-pdf-1-$name');
        await step(() => tester.tap(find.byTooltip('Actions')));
        expect(find.text('Rename'), findsOneWidget);
        expect(find.text('Share').hitTestable(), findsOneWidget);
        await _capture('readers-pdf-menu-$name');
        await step(() => tester.ensureVisible(find.text('Reader tools')));
        await step(() => tester.tap(find.text('Reader tools')));
        expect(find.text('Find in file'), findsOneWidget);
        expect(find.textContaining('Go to page'), findsOneWidget);
        await step(() => tester.tap(find.text('Find in file')));
        expect(find.byType(TextField), findsOneWidget);
        await step(() => _systemBack(tester));

        // Back left the reader: open the file again.
        if (find.byType(PdfViewer).evaluate().isEmpty) {
          await step(() => tester.tap(find.text('Garden plan.pdf')));
        } else {
          await step(() => tester.tapAt(const Offset(188, 400)));
        }
        await step(() => _pumpReal(tester, 400));
        await _capture('readers-pdf-2-fullscreen-$name');
        if (!dark) {
          final controller = tester
              .widget<PdfViewer>(find.byType(PdfViewer))
              .controller!;
          final initialZoom = controller.currentZoom;
          Future<double> pinch(Offset a, Offset b, Offset c, Offset d) async {
            late double releaseZoom;
            await step(() async {
              final one = await tester.startGesture(a);
              final two = await tester.startGesture(b);
              for (var i = 1; i <= 10; i++) {
                await one.moveTo(Offset.lerp(a, c, i / 10)!);
                await two.moveTo(Offset.lerp(b, d, i / 10)!);
                await tester.pump(const Duration(milliseconds: 16));
              }
              releaseZoom = controller.currentZoom;
              await one.up();
              await two.up();
            });
            return releaseZoom;
          }

          final releaseZoom = await pinch(
            const Offset(75, 280),
            const Offset(155, 280),
            const Offset(15, 280),
            const Offset(215, 280),
          );
          await step(() => _pumpReal(tester, 600));
          expect(releaseZoom, greaterThan(initialZoom));
          expect(controller.currentZoom / releaseZoom, closeTo(1, 0.051));
          await _capture('readers-pdf-3-zoomed-in');
          await pinch(
            const Offset(15, 280),
            const Offset(215, 280),
            const Offset(95, 280),
            const Offset(135, 280),
          );
          await step(() => _pumpReal(tester, 800));
          expect(controller.currentZoom, closeTo(initialZoom, 0.01));
          await _capture('readers-pdf-4-zoomed-out');
          // A double tap zooms in on the finger, the next one fits the page.
          Future<void> doubleTap(Offset at) async {
            await tester.tapAt(at);
            await tester.pump(const Duration(milliseconds: 80));
            await tester.tapAt(at);
            await tester.pump(const Duration(milliseconds: 16));
          }

          await doubleTap(const Offset(95, 280));
          await step(() => _pumpReal(tester, 600));
          expect(controller.currentZoom, closeTo(initialZoom * 2.5, 0.05));
          await _capture('readers-pdf-5-double-tap-in');
          await doubleTap(const Offset(95, 280));
          await step(() => _pumpReal(tester, 600));
          expect(controller.currentZoom, closeTo(initialZoom, 0.01));
          await _capture('readers-pdf-6-double-tap-out');
          await step(() => tester.tap(find.byTooltip('Actions')));
          await step(() => tester.ensureVisible(find.text('Rename')));
          await step(() => tester.tap(find.text('Rename')));
          final rename = find.byType(EditableText);
          final field = tester.widget<EditableText>(rename);
          expect(
            field.controller.selection.textInside(field.controller.text),
            'Garden plan',
          );
          await _capture('readers-pdf-rename');
          await step(() => tester.enterText(rename, 'Renamed plan.pdf'));
          await step(() => tester.tap(find.text('Save')));
          expect(_relocated?.$2.pathSegments.last, 'Renamed plan.pdf');
          expect(find.text('Renamed plan.pdf'), findsOneWidget);
          expect(
            tester.widget<PdfViewer>(find.byType(PdfViewer)).controller,
            same(controller),
          );
          await _capture('readers-pdf-renamed');
        }
        await step(() => tester.tapAt(const Offset(188, 400)));
        await step(() => _pumpReal(tester, 400));
        await step(() => _systemBack(tester));

        // Text reader, then the editor.
        await step(() => tester.tap(find.text('Shopping list.txt')));
        await step(() => _pumpReal(tester, 600));
        await _capture('readers-3-text-$name');
        await step(() => tester.tap(find.byTooltip('Actions')));
        await _capture('readers-4-text-menu-$name');
        await step(() => tester.tap(find.text('Edit text')));
        await step(() => _pumpReal(tester, 600));
        await _capture('readers-5-editor-$name');
        await step(
          () => tester.enterText(
            find.byType(TextField),
            'Shopping list\n\n- Bread\n- Olive oil\n- Cheese\n',
          ),
        );
        await _capture('readers-6-editor-edited-$name');
        await step(() => tester.tap(find.byTooltip('Back')));
        await _capture('readers-7-editor-discard-$name');
      } finally {
        _relocated = null;
        _names = _defaultNames;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    });
  }

  testWidgets('reader: a keyboard opened over it does not resize it', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await access(
        tester,
        server,
        () => tester.tap(find.text('Project notes.md')),
      );
      await access(tester, server, () => _pumpReal(tester, 600));
      await _capture('reader-1');
      tester.view.viewInsets = const FakeViewPadding(bottom: 1000);
      await tester.pump();
      await _capture('reader-2-keyboard');
      tester.view.resetViewInsets();
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });
  testWidgets(
    'README: <br> breaks lines, pasted images show, source stays short',
    (tester) async {
      _delay = Duration.zero;
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        await access(
          tester,
          server,
          () => tester.tap(find.text('Project notes.md')),
        );
        await access(tester, server, () => _pumpReal(tester, 600));
        await tester.drag(find.byType(ListView).first, const Offset(0, -600));
        await tester.pumpAndSettle();
        await _capture('readme-1a-html');
        await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
        await tester.pumpAndSettle();
        await _capture('readme-1-rendered');
        await tester.tap(find.byTooltip('Actions'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        await tester.pump(const Duration(milliseconds: 400));
        await _capture('readme-1b-menu');
        await tester.tap(find.text('Source').hitTestable());
        await access(tester, server, () => _pumpReal(tester, 800));
        await tester.drag(find.byType(ListView).first, const Offset(0, -1200));
        await tester.pump(const Duration(milliseconds: 400));
        await _capture('readme-2-source');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    },
  );
  testWidgets('editor: embed a gallery image in a Markdown file', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    final original = pickEmbeddedImage;
    try {
      // A 2000 x 1200 picture, bigger than what gets embedded.
      final picture = img.Image(width: 2000, height: 1200);
      for (final pixel in picture) {
        pixel
          ..r = pixel.x * 255 ~/ 2000
          ..g = pixel.y * 255 ~/ 1200
          ..b = (pixel.x ^ pixel.y) & 255
          ..a = 255;
      }
      final png = Uint8List.fromList(img.encodePng(picture));
      pickEmbeddedImage = () async => XFile.fromData(png, name: 'Holiday.png');
      await launch(tester, preferences, sessions, server);
      await access(
        tester,
        server,
        () => tester.tap(find.text('Project notes.md')),
      );
      await access(tester, server, () => _pumpReal(tester, 600));
      await tester.tap(find.byTooltip('Actions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Edit text').hitTestable());
      await access(tester, server, () => _pumpReal(tester, 800));
      await _capture('embed-1-editor');
      await tester.tap(find.byTooltip('Insert an image'));
      await access(tester, server, () => _pumpReal(tester, 2500));
      final text = tester
          .widget<TextField>(find.byType(TextField))
          .controller!
          .text;
      await tester.drag(find.byType(TextField), const Offset(0, -2500));
      await tester.pump(const Duration(milliseconds: 400));
      await _capture('embed-2-inserted');
      await tester.tap(find.byTooltip('Save'));
      await access(tester, server, () => _pumpReal(tester, 1500));
      await _capture('embed-3-saved');
      expect(text.split('](data:image/').length, 3);
      expect(text.length, lessThan(embeddedImageLimit + 2000));
    } finally {
      pickEmbeddedImage = original;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });
  testWidgets('the title follows the folder and search shows where files are', (
    tester,
  ) async {
    _delay = Duration.zero;
    _network = ['wifi'];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 1500);
      expect(find.text('My files'), findsOneWidget);
      await tester.tap(find.text('Documents'));
      await _settle(tester, 800);
      expect(find.text('Documents'), findsOneWidget);
      expect(find.text('My files'), findsNothing);
      await tester.tap(find.text('Taxes'));
      await _settle(tester, 800);
      await _capture('title-1-subfolder');
      expect(find.text('Taxes'), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      // The arrow before the title goes up one folder at a time.
      await tester.tap(find.byTooltip('Back'));
      await _settle(tester, 800);
      expect(find.text('Documents'), findsOneWidget);
      await _capture('title-1b-after-arrow');
      await tester.tap(find.byTooltip('Back'));
      await _settle(tester, 800);
      expect(find.text('My files'), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);
      await _capture('title-1c-root');
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'invoice');
      await _settle(tester, 700);
      expect(find.text('Documents / Taxes'), findsOneWidget);
      await _capture('title-2-search-location');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  // Same screens as the reference video (Proton Drive, dark, French), on the
  // same 1080x2340 surface, to compare frame by frame.

  void resetCollab() {
    _tagged = {};
    _locked = {};
    _activities = [];
    _summaries = {};
    _notifications = [];
    _officeTypes = [];
    _sharedWithMe = [];
    _capabilityData = {};
    _permissionList = [];
    _spaceList = [];
    _calls.clear();
    _shares = [];
    _liveEnabled = false;
    _liveEvents.clear();
  }

  testWidgets(
    'collab: tags and locks on the list, search filters and matches',
    (tester) async {
      _delay = Duration.zero;
      resetCollab();
      _tagged = {
        'Garden plan.pdf': ['garden', '2026'],
        'Project notes.md': ['work'],
        'Only on the server.txt': ['server', 'archive'],
      };
      _locked = {'Project notes.md': 'Alice Martin'};
      _summaries = {
        '${'Only on the server.txt'.hashCode.abs()}':
            'The <mark>server</mark> room is booked until Friday.',
      };
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        await _settle(tester, 1500);
        await _capture('collab-1-list-tags-lock');
        await tester.tap(find.byTooltip('Search'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, 'Type'));
        await tester.pumpAndSettle();
        await _capture('collab-2-search-type-dialog');
        await tester.tap(find.text('Documents'));
        await tester.pumpAndSettle();
        await _settle(tester, 1200);
        await _capture('collab-3-search-type-only');
        await tester.enterText(find.byType(TextField), 'server');
        await _settle(tester, 1200);
        await _capture('collab-4-search-note-tag');
        await tester.tap(find.widgetWithText(ChoiceChip, 'Tag'));
        // The tags come from the server.
        await _settle(tester, 800);
        await tester.pumpAndSettle();
        await _capture('collab-5-search-tag-dialog');
        await tester.tap(find.text('garden'));
        await tester.pumpAndSettle();
        await _settle(tester, 1200);
        await tester.tap(find.byTooltip('Sort'));
        await tester.pumpAndSettle();
        await _capture('collab-6-search-sort-dialog');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    },
  );

  testWidgets('collab: tag editor, activity feed and lock details', (
    tester,
  ) async {
    _delay = Duration.zero;
    resetCollab();
    _tagged = {
      'Garden plan.pdf': ['garden', '2026'],
      'Project notes.md': ['work'],
    };
    _locked = {'Project notes.md': 'Alice Martin'};
    final now = DateTime.now().toUtc();
    _activities = [
      {
        'id': 'a1',
        'times': {
          'recordedTime': now
              .subtract(const Duration(hours: 2))
              .toIso8601String(),
        },
        'template': {
          'message': '{user} updated {resource}',
          'variables': {
            'user': {'id': 'u1', 'displayName': 'Alice Martin'},
            'resource': {'id': 'r1', 'name': 'Garden plan.pdf'},
          },
        },
      },
      {
        'id': 'a2',
        'times': {
          'recordedTime': now
              .subtract(const Duration(days: 3))
              .toIso8601String(),
        },
        'template': {
          'message': '{user} shared {resource} with {sharee}',
          'variables': {
            'user': {'id': 'u2', 'displayName': 'Simon Verbois'},
            'resource': {'id': 'r1', 'name': 'Garden plan.pdf'},
            'sharee': {'id': 'u3', 'displayName': 'Bob Stone'},
          },
        },
      },
      {
        // The server could not look the user up: no name in the variables.
        'id': 'a3',
        'times': {
          'recordedTime': now
              .subtract(const Duration(days: 40))
              .toIso8601String(),
        },
        'template': {
          'message': '{user} added {resource} to {folder}',
          'variables': {
            'user': {'id': 'gone'},
            'resource': {'id': 'r1', 'name': 'Garden plan.pdf'},
            'folder': {'id': 'f1', 'name': 'Documents'},
          },
        },
      },
    ];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 1500);
      await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
      await tester.pumpAndSettle();
      await _pickMenuAction(tester, 'More actions');
      await tester.pumpAndSettle();
      await _capture('collab-7-more-actions-tags-activity');
      await tester.tap(find.widgetWithText(ActionRow, 'Tags · 2'));
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-8-tag-editor');
      await tester.enterText(find.byType(TextField), 'invoice');
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-9-tag-editor-added');
      await _systemBack(tester);
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
      await tester.pumpAndSettle();
      await _pickMenuAction(tester, 'More actions');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionRow, 'Activity'));
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-10-activity');
      // The tag typed in the editor reached the server.
      expect(
        _calls.where((c) => c.startsWith('PUT tags') && c.contains('invoice')),
        isNotEmpty,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('collab: notifications, with a badge in the menu', (
    tester,
  ) async {
    _delay = Duration.zero;
    resetCollab();
    final now = DateTime.now().toUtc();
    _notifications = [
      {
        'notification_id': 'n1',
        'subject': 'Alice Martin shared Garden plan.pdf with you',
        'message': '',
        'object_type': 'share',
        'datetime': now.subtract(const Duration(minutes: 12)).toIso8601String(),
        'actions': [],
      },
      {
        'notification_id': 'n2',
        'subject': 'Bob Stone wants to share Holiday photos with you',
        'message': 'Federated share from cloud.friends.example',
        'object_type': 'ocm_share',
        'datetime': now.subtract(const Duration(hours: 5)).toIso8601String(),
        'actions': [
          {
            'label': 'Accept',
            'link': '/ocs/v2.php/apps/notifications/api/v1/accept/n2',
            'type': 'POST',
            'primary': true,
          },
          {
            'label': 'Decline',
            'link': '/ocs/v2.php/apps/notifications/api/v1/decline/n2',
            'type': 'DELETE',
            'primary': false,
          },
        ],
      },
      {
        'notification_id': 'n3',
        'subject': 'Your access to the space Marketing changed',
        'message': 'You are now a viewer.',
        'object_type': 'space',
        'datetime': now.subtract(const Duration(days: 2)).toIso8601String(),
        'actions': [],
      },
    ];
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 1500);
      await _capture('collab-11-menu-badge');
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await _capture('collab-12-drawer-notifications');
      await tester.tap(find.text('Notifications'));
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-13-notifications');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets(
    'collab: invite a guest by e-mail, link creator, received shares',
    (tester) async {
      _delay = Duration.zero;
      resetCollab();
      _capabilityData = {
        'files_sharing': {
          'api_enabled': true,
          'guest_links': {'enabled': true},
        },
      };
      _permissionList = ['Shares.GuestMailWrite.all'];
      final created = DateTime.now().toUtc().subtract(const Duration(days: 4));
      _shares = [
        {
          'id': 'l0',
          'createdDateTime': created.toIso8601String(),
          'invitation': {
            'invitedBy': {
              'user': {'id': 'me', 'displayName': 'Simon Verbois'},
            },
          },
          'link': {'type': 'view', 'webUrl': 'https://example.org/s/abc0'},
        },
      ];
      _sharedWithMe = [
        {
          'id': 'mount-1',
          'name': 'Holiday photos',
          'parentReference': {'driveId': 'jail'},
          'remoteItem': {
            'id': 'remote-1',
            'name': 'Holiday photos',
            'folder': {},
            'webDavUrl': 'https://example.org/dav/spaces/remote-1',
          },
          '@client.synchronize': false,
        },
        {
          'id': 'mount-2',
          'name': 'Budget 2026.xlsx',
          'parentReference': {'driveId': 'jail'},
          'remoteItem': {
            'id': 'remote-2',
            'name': 'Budget 2026.xlsx',
            'file': {'mimeType': 'application/vnd.ms-excel'},
            'webDavUrl': 'https://example.org/dav/spaces/remote-2',
          },
          '@client.synchronize': true,
        },
      ];
      final (preferences, sessions, server) = await setup(
        tester,
        const Size(377, 769),
      );
      try {
        await launch(tester, preferences, sessions, server);
        await _settle(tester, 1500);
        await tester.tap(find.byTooltip('Actions for Documents'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Manage access'));
        await _settle(tester, 800);
        await tester.pumpAndSettle();
        await _capture('collab-14-link-creator');
        await tester.tap(find.widgetWithText(FilledButton, 'Invite'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'dana@example.org');
        await _settle(tester, 800);
        await tester.pumpAndSettle();
        await _capture('collab-15-guest-row');
        await tester.tap(find.text('Invite by e-mail'));
        await tester.pumpAndSettle();
        await _capture('collab-16-guest-role');
        await tester.tap(find.text('Can view'));
        await _settle(tester, 800);
        await tester.pumpAndSettle();
        await _capture('collab-17-guest-invited');
        expect(
          _shares.any(
            (share) =>
                (share['grantedToV2'] as Map?)?.values.any(
                  (v) => (v as Map)['displayName'] == 'dana@example.org',
                ) ??
                false,
          ),
          isTrue,
        );
        await _systemBack(tester);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Shares'));
        await _settle(tester, 1000);
        await tester.pumpAndSettle();
        await _capture('collab-18-received-shares');
        await tester.tap(find.byTooltip('Share actions').first);
        await tester.pumpAndSettle();
        await _capture('collab-19-received-share-actions');
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => server.close(force: true));
      }
    },
  );

  testWidgets('collab: quick create, space picture and favorite', (
    tester,
  ) async {
    _delay = Duration.zero;
    resetCollab();
    _officeTypes = [
      {'ext': 'docx', 'name': 'Document', 'allow_creation': true},
      {'ext': 'xlsx', 'name': 'Spreadsheet', 'allow_creation': true},
      {'ext': 'pptx', 'name': 'Presentation', 'allow_creation': true},
    ];
    _permissionList = ['Drives.ReadWriteEnabled.all'];
    _spaceList = [
      {
        'id': 'proj1',
        'driveType': 'project',
        'name': 'Marketing',
        'description': 'Campaigns and brand assets',
        'root': {
          'id': 'projroot',
          'webDavUrl': 'https://example.org/dav/spaces/proj1',
        },
      },
      {
        'id': 'proj2',
        'driveType': 'project',
        'name': 'Design',
        'description': 'Mockups and icons',
        'root': {
          'id': 'projroot2',
          'webDavUrl': 'https://example.org/dav/spaces/proj2',
        },
      },
    ];
    final directory = Directory.systemTemp.createTempSync('arche-space-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final picture = File('${directory.path}/cover.png')
      ..writeAsBytesSync(File('assets/brand/app-icon.png').readAsBytesSync());
    final previous = pickEmbeddedImage;
    pickEmbeddedImage = () async => XFile(picture.path);
    addTearDown(() => pickEmbeddedImage = previous);
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 1500);
      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create a document'));
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-20-quick-create');
      await tester.tap(find.text('Spreadsheet'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Budget');
      await tester.pumpAndSettle();
      await _capture('collab-21-quick-create-name');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await _settle(tester, 1200);
      await tester.pumpAndSettle();
      expect(_calls.where((c) => c.startsWith('POST app/new')), isNotEmpty);
      expect(
        _calls.firstWhere((c) => c.startsWith('POST app/new')),
        contains('Budget.xlsx'),
      );
      await tester.tap(find.text('Spaces'));
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-22a-spaces');
      await tester.tap(find.byTooltip('Actions').first);
      // The menu first asks the server what the user may do in the space.
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-22-space-menu');
      await tester.tap(find.text('Add to favorites'));
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await _capture('collab-23-space-favorite');
      await tester.tap(find.byTooltip('Actions').first);
      // The menu first asks the server what the user may do in the space.
      await _settle(tester, 800);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change picture'));
      await _settle(tester, 1500);
      await tester.pumpAndSettle();
      expect(
        _calls.where((c) => c.startsWith('PATCH /graph/v1.0/drives/proj1')),
        isNotEmpty,
      );
      expect(
        _calls.where(
          (c) => c.startsWith('PUT /dav/spaces/proj1/.space/image-'),
        ),
        isNotEmpty,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('collab: live updates, a new share and a notification arrive', (
    tester,
  ) async {
    _delay = Duration.zero;
    resetCollab();
    _liveEnabled = true;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(377, 769),
    );
    Future<void> emit(String type, Map<String, dynamic> data) async {
      await tester.runAsync(() async {
        for (final connection in _liveEvents) {
          connection.write('event: $type\ndata: ${jsonEncode(data)}\n\n');
          await connection.flush();
        }
      });
    }

    try {
      await launch(tester, preferences, sessions, server);
      await _settle(tester, 1500);
      expect(_liveEvents, isNotEmpty);
      await tester.tap(find.text('Shares'));
      await _settle(tester, 1000);
      await tester.pumpAndSettle();
      await _capture('collab-24-live-before');
      // Somebody shares a folder: the server tells the app, no reload needed.
      _sharedWithMe = [
        {
          'id': 'mount-9',
          'name': 'Team budget',
          'parentReference': {'driveId': 'jail'},
          'remoteItem': {
            'id': 'remote-9',
            'name': 'Team budget',
            'folder': {},
            'webDavUrl': 'https://example.org/dav/spaces/remote-9',
          },
        },
      ];
      _notifications = [
        {
          'notification_id': 'n9',
          'subject': 'Alice Martin shared Team budget with you',
          'message': '',
          'object_type': 'share',
          'datetime': DateTime.now().toUtc().toIso8601String(),
          'actions': [],
        },
      ];
      await emit('share-created', {'itemid': 'remote-9'});
      await emit('userlog-notification', {'notificationid': 'n9'});
      await _settle(tester, 1500);
      await tester.pump(const Duration(milliseconds: 300));
      await _capture('collab-25-live-after');
      // Somebody opens a file for editing: its lock shows up by itself.
      await tester.tap(find.text('Files'));
      await _settle(tester, 1000);
      await tester.pumpAndSettle();
      expect(find.byIcon(LucideIcons.lock), findsNothing);
      _locked = {'Garden plan.pdf': 'Alice Martin'};
      await emit('file-locked', {'itemid': 'x'});
      // The app waits two seconds for a burst of events to end.
      await _settle(tester, 3200);
      await _capture('collab-26-live-lock');
      expect(find.byIcon(LucideIcons.lock), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('video parity: reference screens', (tester) async {
    _delay = Duration.zero;
    dispatcher.platformBrightnessTestValue = Brightness.dark;
    final saved = _names;
    _names = const [('Dossier 3', true), ('Testu', true), ('Test', true)];
    _ages = {
      for (final name in ['Dossier 3', 'Testu', 'Test'])
        name: const Duration(days: 1),
    };
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(393, 851),
    );
    try {
      tester.view.devicePixelRatio = 2.75;
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.padding = const FakeViewPadding(top: 100, bottom: 64);
      tester.view.viewPadding = const FakeViewPadding(top: 100, bottom: 64);
      await preferences.put('language', 'fr');
      await launch(
        tester,
        preferences,
        sessions,
        server,
        ready: find.text('Dossier 3'),
      );
      await _capture('video-01-home');
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await _capture('video-02-drawer');
      await tester.tapAt(const Offset(1000 / 2.75, 600));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ajouter'));
      await tester.pumpAndSettle();
      await _capture('video-03-add');
      await _systemBack(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions pour Dossier 3'));
      await tester.pumpAndSettle();
      await _capture('video-04-item-menu');
      await _systemBack(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Trier'));
      await tester.pumpAndSettle();
      await _capture('video-05-sort');
      await _systemBack(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Passer en grille'));
      await tester.pumpAndSettle();
      await _capture('video-06-grid');
      await tester.tap(find.byTooltip('Passer en liste'));
      await tester.pumpAndSettle();
      // Trash, from the menu.
      _trashed = '/dav/spaces/personal/file_00000000b383792ad.png';
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await access(tester, server, () => tester.tap(find.text('Corbeille')));
      await tester.pumpAndSettle();
      await _capture('video-07-trash');
      await _systemBack(tester);
      await tester.pumpAndSettle();
      // Settings.
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paramètres'));
      await tester.pumpAndSettle();
      await _capture('video-08-settings');
      await _systemBack(tester);
      await tester.pumpAndSettle();
      // Available offline.
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Disponible hors ligne'));
      await _settle(tester, 600);
      await _capture('video-09-offline');
      await _systemBack(tester);
      await _settle(tester, 600);
      // Moving a folder to the trash shows the message with its undo.
      await tester.tap(find.byTooltip('Actions pour Dossier 3'));
      await tester.pumpAndSettle();
      await access(
        tester,
        server,
        () => _pickMenuAction(tester, 'Déplacer vers la corbeille'),
      );
      await tester.pumpAndSettle();
      await _capture('video-10-toast');
      await tester.pump(const Duration(seconds: 5));
      // Shared.
      await tester.tap(find.text('Partagé'));
      await _settle(tester, 800);
      await _capture('video-11-shared-with-me');
      await tester.tap(find.text('Partagé par moi'));
      await _settle(tester, 800);
      await _capture('video-12-shared-by-me');
    } finally {
      _names = saved;
      _ages = {};
      _trashed = null;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('video parity: light theme', (tester) async {
    _delay = Duration.zero;
    dispatcher.platformBrightnessTestValue = Brightness.light;
    final saved = _names;
    _names = const [
      ('Dossier 3', true),
      ('Testu', true),
      ('Report.pdf', false),
    ];
    _ages = {
      for (final n in ['Dossier 3', 'Testu', 'Report.pdf'])
        n: const Duration(days: 1),
    };
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(393, 851),
    );
    try {
      tester.view.devicePixelRatio = 2.75;
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.padding = const FakeViewPadding(top: 100, bottom: 64);
      tester.view.viewPadding = const FakeViewPadding(top: 100, bottom: 64);
      await preferences.put('language', 'fr');
      await launch(
        tester,
        preferences,
        sessions,
        server,
        ready: find.text('Dossier 3'),
      );
      await _capture('light-1-home');
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await _capture('light-2-drawer');
      await tester.tapAt(const Offset(1000 / 2.75, 600));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions pour Report.pdf'));
      await tester.pumpAndSettle();
      await _capture('light-3-item-menu');
    } finally {
      _names = saved;
      _ages = {};
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
      await tester.runAsync(() => server.close(force: true));
    }
  });
}

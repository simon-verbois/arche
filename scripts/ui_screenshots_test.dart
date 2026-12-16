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

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/updates.dart';
import 'package:arche/main.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/style.dart';
import 'package:arche/ui/toast.dart';
import 'package:arche/ui/updates.dart';
import 'package:pdfrx/pdfrx.dart';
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

// What the connectivity plugin reports.
var _network = ['wifi'];

// Delay applied to every response, to look at what shows before the server
// answers.
var _delay = Duration.zero;
Completer<void>? _holdArchives;
bool _favoriteArchive = false;
(String, Uri)? _relocated;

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
    <d:getetag>"1"</d:getetag>
    <oc:fileid>${name.hashCode.abs()}</oc:fileid>
    ${_favoriteArchive && name == 'Archives' ? '<oc:favorite>1</oc:favorite>' : ''}
    ${name == 'Office preview.docx' ? '<oc:has-preview>1</oc:has-preview>' : ''}
    <oc:permissions>${folder ? 'RDNVCK' : 'RDNVW'}</oc:permissions>
    ${folder ? '' : '<d:getcontentlength>17280</d:getcontentlength>'}
    </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>''';
}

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
          recipient['@libre.graph.recipient.type']: {
            'id': recipient['objectId'],
            'displayName': recipient['objectId'] == 'g1'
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
      if (relocated?.$1 != childUri(folder, [name]).path)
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

Future<void> _serve(HttpRequest request) async {
  final body = await utf8.decodeStream(request);
  if (_delay > Duration.zero) await Future<void>.delayed(_delay);
  if (request.method == 'PROPFIND' &&
      OpenCloud.pathKey(request.uri) == '${_root.path}/Archives') {
    await _holdArchives?.future;
  }
  if (await _servePermissions(request, body)) return;
  final response = request.response;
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
      response.write('{"value":[{"id":"personal","driveType":"personal"}]}');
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
        response.add(_pdf);
      } else if (path.endsWith('.txt')) {
        response.headers.contentType = ContentType('text', 'plain');
        response.write(
          'Shopping list\n\n- Bread\n- Olive oil\n- Tomatoes\n- Coffee\n- Lemons\n\nRemember to check the opening hours before leaving.\n',
        );
      } else {
        response.headers.contentType = ContentType('text', 'markdown');
        response.write(
          '# Project notes\n\nA short **summary** of the project, with a [link](https://example.org) and a list:\n\n- First point\n- Second point\n- Third point\n\n## Details\n\n```dart\nvoid main() => print("hello");\n```\n\n> A quote to finish.\n',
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
        ${_names.map((e) => _entry(e.$1, e.$2)).join()}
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
    case '/ocs/v1.php/cloud/capabilities':
      response.headers.contentType = ContentType.json;
      response.write('{}');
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

Finder _menuScroll() => find.descendant(
  of: find.byType(SizeTransition),
  matching: find.byType(Scrollable),
);

Future<void> _pickMenuAction(WidgetTester tester, String label) async {
  final action = find.widgetWithText(PopupMenuItem<String>, label);
  if (action.hitTestable().evaluate().isEmpty) {
    await tester.scrollUntilVisible(action, 80, scrollable: _menuScroll());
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
  }) async {
    final target = port ?? server.port;
    await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        await tester.pumpWidget(Arche(preferences, sessions));
        await _waitFor(tester, find.text('Garden plan.pdf'));
      }, _Overrides(target)),
    );
    await _settle(tester);
  }

  testWidgets('file menu stays anchored and scrolls on a short screen', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(411, 891),
    );
    try {
      await launch(tester, preferences, sessions, server);
      final trigger = find.byTooltip('Actions for Garden plan.pdf');
      final close = find.byTooltip('Close');
      final triggerRect = tester.getRect(trigger);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      expect(tester.getRect(close), triggerRect);
      await _capture('drawer-fits');
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(find.text('Make available offline'), findsNothing);

      tester.view.physicalSize = const Size(411, 560) * 2.625;
      await tester.pumpAndSettle();
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await _capture('drawer-full');
      await tester.drag(_menuScroll(), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('Delete').hitTestable(), findsOneWidget);
      await _capture('drawer-full-scrolled');
      await tester.tapAt(const Offset(15, 50));
      await tester.pumpAndSettle();
      expect(close, findsNothing);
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
      final addInk = find.descendant(of: add, matching: find.byType(InkWell));
      final header = find.byType(PageHead);
      final firstRowOrigin = tester.getTopLeft(archive);
      final searchRect = tester.getRect(search);
      final addRect = tester.getRect(add);
      final headerRect = tester.getRect(header);

      void expectControlsInPlace() {
        expect(tester.getRect(search), searchRect);
        expect(tester.getRect(add), addRect);
        expect(tester.getRect(header), headerRect);
      }

      void expectFavoriteBadge() {
        final badge = find.byTooltip('Favorite');
        final tile = find.ancestor(of: badge, matching: find.byType(TypeIcon));
        expect(tile, findsOneWidget);
        expect(
          tester.getRect(badge).center.dx,
          greaterThan(tester.getCenter(tile).dx),
        );
        expect(
          tester.getRect(badge).center.dy,
          lessThan(tester.getCenter(tile).dy),
        );
      }

      expectFavoriteBadge();
      expect(tester.widget<InkWell>(addInk).onTap, isNotNull);

      await tester.tap(archive);
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expectControlsInPlace();
      expect(tester.widget<InkWell>(addInk).onTap, isNull);

      archives.complete();
      await tester.runAsync(() => _waitFor(tester, receipts));
      expect(tester.getTopLeft(receipts), firstRowOrigin);
      expectControlsInPlace();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(receipts), firstRowOrigin);
      await _capture('folder-stable-enter');

      await _systemBack(tester);
      await tester.pump();
      expect(tester.getTopLeft(archive), firstRowOrigin);
      expectControlsInPlace();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(archive), firstRowOrigin);
      await _capture('folder-stable-back');

      await tester.tap(find.byTooltip('Switch to grid'));
      await tester.pumpAndSettle();
      expectFavoriteBadge();
      await _settle(tester, 400);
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
        await launch(tester, preferences, sessions, server);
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
      expect(await rowColor(), palette.surface);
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
        await preferences.put('navigationActions', 'floating');
        await launch(tester, preferences, sessions, server);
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
        final select = find.byTooltip('Select');
        final selectRect = tester.getRect(select);

        await tester.tap(select);
        await tester.pumpAndSettle();
        expect(tester.getRect(row), rect);
        expect(tester.getRect(select), selectRect);
        expect(position.pixels, pixels);
        expect(position.maxScrollExtent, extent);

        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Actions on selection'), findsOneWidget);
        expect(tester.getRect(row), rect);
        expect(position.pixels, pixels);
        expect(position.maxScrollExtent, extent);

        await tester.tap(select);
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
      'floating bar uses the top bar color (${dark ? 'dark' : 'light'})',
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
          // Long list: rows scroll under the floating bar.
          _names = [
            ('Garden plan.pdf', false),
            for (var i = 1; i <= 14; i++) ('Report $i.pdf', false),
          ];
          await preferences.put('navigation', 'oneui');
          await launch(tester, preferences, sessions, server);
          await _capture('floating-bar-long-${dark ? 'dark' : 'light'}');
          // Text and icons scroll under the bar: that is where the blur shows.
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -75),
          );
          await _settle(tester);
          await _capture('floating-bar-scrolled-${dark ? 'dark' : 'light'}');
        } finally {
          _names = _defaultNames;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => server.close(force: true));
        }
      },
    );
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
          await showUpdateDialog(
            tester.element(find.byType(Scaffold).first),
            updates,
          ).timeout(Duration.zero, onTimeout: () {});
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          // Close the window, then open Settings from the accounts drawer.
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Accounts'));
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
      await access(tester, server, () => tester.tap(find.byTooltip('Tasks')));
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
      expect(find.text('Select a folder'), findsOneWidget);
      expect(find.text('Taxes'), findsOneWidget);
      expect(find.text('Notes.txt'), findsOneWidget);
      final moveHere = find.widgetWithText(FilledButton, 'Move here');
      expect(tester.widget<FilledButton>(moveHere).onPressed, isNull);

      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      await access(tester, server, () async {
        await tester.enterText(find.byType(TextField), 'Documents');
        await _waitFor(tester, find.text('Documents').hitTestable().last);
      });
      await access(
        tester,
        server,
        () => tester.tap(find.text('Documents').hitTestable().last),
      );
      await access(tester, server, () => tester.tap(moveHere));
      // The name can appear twice now that the folder is also the page title.
      expect(find.text('Taxes'), findsWidgets);
      expect(find.text('Invoice.pdf'), findsNothing);
      expect(_relocated?.$2, childUri(_root, ['Documents', 'Invoice.pdf']));
      expect(find.text('Move complete.'), findsOneWidget);

      await access(
        tester,
        server,
        () => tester.tap(find.text('Show in folder')),
      );
      expect(find.text('Receipts'), findsOneWidget);
      expect(find.text('Invoice.pdf'), findsOneWidget);
      expect(find.text('Show in folder'), findsNothing);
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
        const Size(377, 769),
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

        if (dark) {
          await step(() => preferences.put('navigationActions', 'floating'));
        }
        await step(() => tester.tap(find.byTooltip('Sort')));
        await step(() => tester.tap(find.text('Size')));
        expect(preferences.value('sort', 'name'), 'size');
        await step(() => tester.tap(find.byTooltip('Sort')));
        await step(() => tester.tap(find.text('Name')));
        await step(() => tester.tap(find.byTooltip('Select')));
        await step(() => tester.tap(find.text('Garden plan.pdf')));
        await step(() => tester.tap(find.byTooltip('Actions on selection')));
        expect(
          find.widgetWithText(PopupMenuItem<String>, 'Export'),
          findsOneWidget,
        );
        await step(() => tester.tapAt(const Offset(20, 40)));
        await step(() => tester.tap(find.byTooltip('Select')));
        await step(() => tester.tap(find.byTooltip('Add')));
        expect(find.byType(PopupMenuItem<String>), findsNWidgets(3));
        await _capture('home-add-popup-$name');
        await step(() => tester.tap(find.text('New folder')));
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
        await tester.tapAt(const Offset(188, 40));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await _capture('readers-2b-menu-closing-$name');
        await tester.pump(const Duration(milliseconds: 400));
        await _capture('readers-2c-menu-closed-$name');
        await step(() => tester.tap(find.byTooltip('Back')));

        // PDF reader: a tap hides the bar and the button, another brings them back.
        await step(() => tester.tap(find.text('Garden plan.pdf')));
        await step(() => _pumpReal(tester, 1500));
        await _capture('readers-pdf-1-$name');
        await step(() => tester.tap(find.byTooltip('Actions')));
        expect(find.text('Delete'), findsNothing);
        expect(find.text('Find in file'), findsOneWidget);
        expect(find.textContaining('Go to page'), findsOneWidget);
        expect(find.text('Share').hitTestable(), findsOneWidget);
        await _capture('readers-pdf-menu-$name');
        await step(() => tester.tap(find.text('Find in file')));
        expect(find.byType(TextField), findsOneWidget);
        await step(() => tester.tap(find.byTooltip('Close')));

        await step(() => tester.tapAt(const Offset(188, 400)));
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
        }
        await step(() => tester.tapAt(const Offset(188, 400)));
        await step(() => _pumpReal(tester, 400));
        await step(() => tester.tap(find.byTooltip('Back')));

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
      expect(find.text('Files'), findsOneWidget);
      await tester.tap(find.text('Documents'));
      await _settle(tester, 800);
      expect(find.text('Documents'), findsOneWidget);
      expect(find.text('Files'), findsNothing);
      await tester.tap(find.text('Taxes'));
      await _settle(tester, 800);
      await _capture('title-1-subfolder');
      expect(find.text('Taxes'), findsOneWidget);
      expect(find.byTooltip('Parent folder'), findsOneWidget);
      // The arrow before the title goes up one folder at a time.
      await tester.tap(find.byTooltip('Parent folder'));
      await _settle(tester, 800);
      expect(find.text('Documents'), findsOneWidget);
      await _capture('title-1b-after-arrow');
      await tester.tap(find.byTooltip('Parent folder'));
      await _settle(tester, 800);
      expect(find.text('Files'), findsOneWidget);
      expect(find.byTooltip('Parent folder'), findsNothing);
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
}

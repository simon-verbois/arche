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

import 'package:dio/dio.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/updates.dart';
import 'package:arche/main.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/updates.dart';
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

// Delay applied to every response, to look at what shows before the server
// answers.
var _delay = Duration.zero;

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

Future<void> _serve(HttpRequest request) async {
  final body = await utf8.decodeStream(request);
  if (_delay > Duration.zero) await Future<void>.delayed(_delay);
  if (await _servePermissions(request, body)) return;
  final response = request.response;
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
      if (path.endsWith('.png')) {
        response.headers.contentType = ContentType('image', 'png');
        response.add(File('assets/brand/app-icon.png').readAsBytesSync());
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
        ${['Taxes', 'Receipts'].map((e) => _entry(e, true, parent: folder)).join()}
        </d:multistatus>''');
    case '/dav/spaces/personal':
      response.statusCode = 207;
      response.headers.contentType = ContentType('application', 'xml');
      response.write('''
        <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
        ${_entry('My files', true, root: true)}
        ${_names.map((e) => _entry(e.$1, e.$2)).join()}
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

Future<void> _capture(String name) => expectLater(
  find.byType(MaterialApp),
  matchesGoldenFile('../artifacts/review/$name.png'),
);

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
    Size logical,
  ) async {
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
    final messenger = tester.binding.defaultBinaryMessenger;
    for (final (channel, result) in <(MethodChannel, Object?)>[
      (const MethodChannel('plugins.flutter.io/path_provider'), directory.path),
      (
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        null,
      ),
      (const MethodChannel('dev.fluttercommunity.plus/connectivity'), ['wifi']),
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => result);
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
    HttpServer server,
  ) async {
    await tester.runAsync(
      () => HttpOverrides.runWithHttpOverrides(() async {
        await tester.pumpWidget(Arche(preferences, sessions));
        await _waitFor(tester, find.text('Garden plan.pdf'));
      }, _Overrides(server.port)),
    );
    await _settle(tester);
  }

  testWidgets('file drawer: fits, then goes full screen and scrolls', (
    tester,
  ) async {
    _delay = Duration.zero;
    final (preferences, sessions, server) = await setup(
      tester,
      const Size(411, 891),
    );
    try {
      await launch(tester, preferences, sessions, server);
      await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
      await tester.pumpAndSettle();
      await _settle(tester);
      await _capture('drawer-fits');
      final top = tester.getTopLeft(find.byType(BottomSheet)).dy;
      // Drag down from the handle closes it.
      await tester.dragFrom(Offset(205, top + 12), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.text('Make available offline'), findsNothing);

      // A short screen: the drawer must stretch to the top before scrolling.
      tester.view.physicalSize = const Size(411, 560) * 2.625;
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions for Garden plan.pdf'));
      await tester.pumpAndSettle();
      await _settle(tester);
      await _capture('drawer-full');
      final scroll = find.byType(SingleChildScrollView).last;
      await tester.drag(scroll, const Offset(0, -400));
      await tester.pumpAndSettle();
      await _capture('drawer-full-scrolled');
      // The handle is outside the scrolling part: dragging it closes the drawer.
      await tester.dragFrom(const Offset(205, 40), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.text('Make available offline'), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('file drawer on the phone from the screenshots (~377x769 dp)', (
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
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          // Close the screen, then open Settings from the accounts drawer.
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
          await _capture('access-2-row-menu-$name');
          await access(
            tester,
            server,
            () => tester.tap(find.text('Revoke access')),
          );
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
        await access(tester, server, () => tester.tap(find.text('Move')));
        await _capture('move-1-spaces-$name');
        await access(tester, server, () => tester.tap(find.text('My files')));
        await _capture('move-2-folders-$name');
        await access(tester, server, () => tester.tap(find.text('Documents')));
        await _capture('move-3-subfolders-$name');
        await access(
          tester,
          server,
          () => tester.tap(
            find.text('New').evaluate().isEmpty
                ? find.text('New folder')
                : find.text('New'),
          ),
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

        // Markdown reader.
        await step(() => tester.tap(find.text('Project notes.md')));
        await step(() => _pumpReal(tester, 600));
        await _capture('readers-1-markdown-$name');
        await step(() => tester.tap(find.byTooltip('Actions')));
        await _capture('readers-2-markdown-menu-$name');
        await step(() => tester.tapAt(const Offset(188, 60)));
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
}

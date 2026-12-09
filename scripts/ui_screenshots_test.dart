// Real-app screenshots for reviewing UI changes (not part of the default test
// run). The app runs against a local fixture server; images are written to
// artifacts/review/ (git-ignored) with:
//
//   flutter test scripts/ui_screenshots_test.dart --update-goldens
//
// Add a scenario here for every UI change and look at the PNGs afterwards.
import 'dart:async';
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

String _entry(String name, bool folder, {bool root = false}) {
  final uri = root ? _root : childUri(_root, [name]);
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

Future<void> _serve(HttpRequest request) async {
  await request.drain<void>();
  if (_delay > Duration.zero) await Future<void>.delayed(_delay);
  final response = request.response;
  switch (request.uri.path) {
    case '/graph/v1.0/me/drives':
      response.headers.contentType = ContentType.json;
      response.write('{"value":[{"id":"personal","driveType":"personal"}]}');
    case '/graph/v1.0/me/photo/\$value':
      response.headers.contentType = ContentType('image', 'png');
      response.add(File('assets/brand/app-icon.png').readAsBytesSync());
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
}
